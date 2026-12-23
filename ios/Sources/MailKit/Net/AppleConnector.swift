// Apple only: Network.framework carries the bytes, with the system's own TLS and its own idea of whom to trust.
#if canImport(Network)
import Foundation
import Network
import Security

public final class AppleConnector: Connector {
    /// How long a server may take to answer the door, and then to say each thing.
    private let connectSeconds: Double
    private let answerSeconds: Double

    public init(connectSeconds: Double = 20, answerSeconds: Double = 45) {
        self.connectSeconds = connectSeconds
        self.answerSeconds = answerSeconds
    }

    public func open(_ to: Endpoint, _ proto: MailProtocol) async throws -> Opened {
        let host = to.host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, let port = NWEndpoint.Port(rawValue: UInt16(clamping: to.port)), to.port > 0 else { throw MailError.input("\"\(to.host)\" isn't a server name.") }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = Int(connectSeconds)
        let parameters: NWParameters
        let talk = StartTlsOutcome()
        if to.security == .sslTls {
            parameters = NWParameters(tls: tls, tcp: tcp)
        } else {
            // The framer has the conversation in the clear and only then puts TLS on top of itself. Nothing above
            // it, this app included, sees the connection before it is encrypted.
            parameters = NWParameters(tls: nil, tcp: tcp)
            let framer = NWProtocolFramer.Options(definition: StartTlsFramer.definition)
            framer[StartTlsFramer.key] = StartTlsRequest(host: host, proto: proto, tls: tls, outcome: talk)
            parameters.defaultProtocolStack.applicationProtocols.insert(framer, at: 0)
        }
        let stream = AppleStream(NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters), endpoint: to, talk: talk, answerSeconds: answerSeconds)
        try await stream.start(seconds: connectSeconds)
        return Opened(stream: stream, greeted: to.security != .sslTls)
    }
}

/// Why the talk before STARTTLS ended, for the error a person reads.
private final class StartTlsOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var error: MailError?
    func set(_ e: MailError) { lock.withLock { error = error ?? e } }
    func get() -> MailError? { lock.withLock { error } }
}

private struct StartTlsRequest {
    let host: String
    let proto: MailProtocol
    let tls: NWProtocolTLS.Options
    let outcome: StartTlsOutcome
}

private final class StartTlsFramer: NWProtocolFramerImplementation {
    static let label = "STARTTLS"
    static let definition = NWProtocolFramer.Definition(implementation: StartTlsFramer.self)
    static let key = "request"

    private var talk: StartTlsTalk?
    private var request: StartTlsRequest?
    private var secured = false

    required init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        guard let r = framer.options[Self.key] as? StartTlsRequest else { return .willMarkReady }
        request = r
        talk = StartTlsTalk(host: r.host, proto: r.proto)
        return .willMarkReady
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while !secured {
            var line: [UInt8]?
            _ = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 8192) { buffer, _ in
                guard let buffer, let end = buffer.firstIndex(of: 10) else { return 0 }
                line = Array(buffer[buffer.startIndex..<end])
                return end - buffer.startIndex + 1
            }
            guard let line, let request else { return 0 }
            let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            switch talk?.heard(text) ?? .wait {
            case .wait: continue
            case .say(let s): framer.writeOutput(data: Data(s.utf8))
            case .refuse(let e):
                request.outcome.set(e)
                framer.markFailed(error: nil)
                return 0
            case .go:
                do { try framer.prependApplicationProtocol(options: request.tls) } catch {
                    request.outcome.set(.tls(host: request.host, why: "it could not be started"))
                    framer.markFailed(error: nil)
                    return 0
                }
                secured = true
                framer.passThroughInput()
                framer.passThroughOutput()
                framer.markReady()
            }
        }
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength: Int, isComplete: Bool) {}
    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}

private final class AppleStream: MailStream, @unchecked Sendable {
    private let connection: NWConnection
    private let endpoint: Endpoint
    private let talk: StartTlsOutcome
    private let answerSeconds: Double
    private let queue = DispatchQueue(label: "com.asoc.youvegotmail.net")

    init(_ connection: NWConnection, endpoint: Endpoint, talk: StartTlsOutcome, answerSeconds: Double) {
        self.connection = connection
        self.endpoint = endpoint
        self.talk = talk
        self.answerSeconds = answerSeconds
    }

    deinit { connection.cancel() }

    func start(seconds: Double) async throws {
        try await once(seconds: seconds, late: .unreachable(host: endpoint.host, port: endpoint.port, why: "it didn't answer in time")) { (done: @escaping (Result<Void, Error>) -> Void) in
            self.connection.stateUpdateHandler = { state in
                switch state {
                case .ready: done(.success(()))
                case .failed(let e): done(.failure(self.explain(e)))
                case .waiting(let e):
                    // Waiting for a better network can take for ever. A name that doesn't exist or a door that is
                    // shut won't change while a person looks at the screen, and nor will a bad certificate.
                    done(.failure(self.explain(e)))
                case .cancelled: done(.failure(MailError.closed))
                default: break
                }
            }
            self.connection.start(queue: self.queue)
        }
        connection.stateUpdateHandler = nil
    }

    func read() async throws -> [UInt8] {
        try await once(seconds: answerSeconds, late: .closed) { (done: @escaping (Result<[UInt8], Error>) -> Void) in
            self.connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, _ in
                if let data, !data.isEmpty { done(.success([UInt8](data))) } else { done(.failure(MailError.closed)) }
            }
        }
    }

    func write(_ bytes: [UInt8]) async throws {
        try await once(seconds: answerSeconds, late: .closed) { (done: @escaping (Result<Void, Error>) -> Void) in
            self.connection.send(content: Data(bytes), completion: .contentProcessed { e in
                if e == nil { done(.success(())) } else { done(.failure(MailError.closed)) }
            })
        }
    }

    func close() { connection.cancel() }

    private func explain(_ e: NWError) -> MailError {
        if let said = talk.get() { return said }
        switch e {
        case .tls(let status):
            let why: String
            switch status {
            case errSSLHostNameMismatch: why = "its certificate is for another name"
            case errSSLCertExpired: why = "its certificate has expired"
            case errSSLXCertChainInvalid, errSSLUnknownRootCert, errSSLNoRootCert, errSSLBadCert, errSSLPeerBadCert, errSSLPeerUnknownCA: why = "nobody this device trusts vouches for its certificate"
            default: why = "it did not agree to an encrypted connection (\(status))"
            }
            return .tls(host: endpoint.host, why: why)
        case .dns: return .unreachable(host: endpoint.host, port: endpoint.port, why: "no server has that name, or this device is offline")
        case .posix(.ECONNREFUSED): return .unreachable(host: endpoint.host, port: endpoint.port, why: "it isn't accepting connections")
        case .posix(.ETIMEDOUT): return .unreachable(host: endpoint.host, port: endpoint.port, why: "it didn't answer in time")
        default: return .unreachable(host: endpoint.host, port: endpoint.port, why: "the network can't get there")
        }
    }

    /// One answer or `late`, whichever is first; the connection is of no use after the latter.
    private func once<T>(seconds: Double, late: MailError, _ go: @escaping (@escaping (Result<T, Error>) -> Void) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            queue.async {
                var finished = false
                let timer = DispatchWorkItem { [weak self] in
                    guard !finished else { return }
                    finished = true
                    c.resume(throwing: late)
                    self?.connection.cancel()
                }
                self.queue.asyncAfter(deadline: .now() + seconds, execute: timer)
                go { result in
                    guard !finished else { return }
                    finished = true
                    timer.cancel()
                    c.resume(with: result)
                }
            }
        }
    }
}
#endif

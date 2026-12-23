import Foundation
import XCTest
@testable import MailKit

/// Replays canned server bytes; records what the client wrote.
final class Script: MailStream, @unchecked Sendable {
    private var input: [UInt8]
    private(set) var wrote: [UInt8] = []
    init(_ server: String) { input = Array(server.utf8) }
    var said: String { String(decoding: wrote, as: UTF8.self) }
    var opened: Opened { Opened(stream: self, greeted: false) }
    func read() async throws -> [UInt8] {
        guard !input.isEmpty else { throw MailError.closed }
        // Dribble 7 bytes at a time to exercise the incomplete-response path.
        defer { input.removeFirst(min(7, input.count)) }
        return Array(input.prefix(7))
    }
    func write(_ bytes: [UInt8]) async throws { wrote += bytes }
    func close() {}
}

final class MemorySecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String: String] = [:]
    func get(_ account: String) throws -> String? { lock.withLock { all[account] } }
    func put(_ account: String, _ password: String) throws { lock.withLock { all[account] = password } }
    func remove(_ account: String) throws { lock.withLock { all[account] = nil } }
}

/// For the tests on Linux only, which has no Network.framework: the test server's unencrypted doors, on this
/// machine. Lives in the test target, so the app has no such thing. The encrypted ones are tested on macOS.
final class PlainConnector: Connector {
    func open(_ to: Endpoint, _ proto: MailProtocol) async throws -> Opened {
        Opened(stream: try PlainStream(port: proto == .imap ? 10143 : 10025), greeted: false)
    }
}

// `PlainStream` has methods of the same names.
private let systemClose: (Int32) -> Int32 = close
private let systemSend: (Int32, UnsafeRawPointer?, Int, Int32) -> Int = send

final class PlainStream: MailStream, @unchecked Sendable {
    private let fd: Int32
    private let queue = DispatchQueue(label: "plain")
    init(port: UInt16) throws {
        #if canImport(Glibc)
        fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard rc == 0 else { throw MailError.unreachable(host: "127.0.0.1", port: Int(port), why: "refused") }
    }
    deinit { _ = systemClose(fd) }
    private func off<T>(_ f: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in queue.async { c.resume(with: Result(catching: f)) } }
    }
    func read() async throws -> [UInt8] {
        try await off { [fd] in
            var b = [UInt8](repeating: 0, count: 64 * 1024)
            let n = recv(fd, &b, b.count, 0)
            guard n > 0 else { throw MailError.closed }
            return Array(b.prefix(n))
        }
    }
    func write(_ bytes: [UInt8]) async throws {
        try await off { [fd] in
            var at = 0
            while at < bytes.count {
                let n = bytes[at...].withUnsafeBytes { systemSend(fd, $0.baseAddress!, $0.count, 0) }
                guard n > 0 else { throw MailError.closed }
                at += n
            }
        }
    }
    func close() { _ = shutdown(fd, 2) }
}

func XCTAssertThrows<T>(_ f: @autoclosure () async throws -> T, _ check: (MailError?) -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await f()
        XCTFail("nothing was thrown", file: file, line: line)
    } catch { XCTAssertTrue(check(error as? MailError), "\(error)", file: file, line: line) }
}

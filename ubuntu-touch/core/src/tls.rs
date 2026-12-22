//! The real connector: TCP, then rustls with Mozilla's roots. Certificate and host name are always checked.

use crate::error::{MailError, Result};
use crate::net::{ask_for_tls, Connector, Endpoint, Opened, Proto};
use crate::providers::Security;
use std::io::{ErrorKind, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::sync::Arc;
use std::time::Duration;

pub struct TlsConnector {
    config: Arc<rustls::ClientConfig>,
}

impl TlsConnector {
    pub fn new() -> Result<Self> {
        Self::trusting(&[])
    }

    /// Mozilla's roots and the certificates (DER) given. The app gives none; the tests give their own server's.
    pub fn trusting(extra: &[Vec<u8>]) -> Result<Self> {
        let fail = |e: rustls::Error| MailError::Tls { host: "this app".into(), why: e.to_string() };
        let mut roots = rustls::RootCertStore { roots: webpki_roots::TLS_SERVER_ROOTS.to_vec() };
        for der in extra {
            roots.add(rustls::pki_types::CertificateDer::from(der.clone())).map_err(fail)?;
        }
        let config = rustls::ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
            .with_safe_default_protocol_versions()
            .map_err(fail)?
            .with_root_certificates(roots)
            .with_no_client_auth();
        Ok(TlsConnector { config: Arc::new(config) })
    }
}

fn dial(to: &Endpoint) -> Result<TcpStream> {
    let unreachable = |why: &str| MailError::Unreachable { host: to.host.clone(), port: to.port, why: why.into() };
    let addrs = (to.host.as_str(), to.port).to_socket_addrs().map_err(|_| unreachable("no server has that name, or this phone is offline"))?;
    let mut last = unreachable("no server has that name, or this phone is offline");
    for addr in addrs {
        match TcpStream::connect_timeout(&addr, Duration::from_secs(12)) {
            Ok(s) => {
                s.set_read_timeout(Some(Duration::from_secs(45))).ok();
                s.set_write_timeout(Some(Duration::from_secs(45))).ok();
                s.set_nodelay(true).ok();
                return Ok(s);
            }
            Err(e) => {
                last = unreachable(match e.kind() {
                    ErrorKind::TimedOut | ErrorKind::WouldBlock => "it didn't answer in time",
                    ErrorKind::ConnectionRefused => "it isn't accepting connections",
                    _ => "the network can't get there",
                })
            }
        }
    }
    Err(last)
}

impl Connector for TlsConnector {
    fn open(&self, to: &Endpoint, proto: Proto) -> Result<Opened> {
        let name = rustls::pki_types::ServerName::try_from(to.host.clone()).map_err(|_| MailError::Input(format!("\"{}\" isn't a server name.", to.host)))?;
        let mut tcp = dial(to)?;
        let greeted = to.security == Security::StartTls;
        if greeted {
            ask_for_tls(&mut tcp, &to.host, proto)?;
        }
        let tls = |why: String| MailError::Tls { host: to.host.clone(), why };
        let conn = rustls::ClientConnection::new(self.config.clone(), name).map_err(|e| tls(e.to_string()))?;
        let mut stream = rustls::StreamOwned::new(conn, tcp);
        // Finish the handshake now, so a bad certificate is reported as one and before a password exists on this side.
        while stream.conn.is_handshaking() {
            stream.conn.complete_io(&mut stream.sock).map_err(|e| match e.kind() {
                ErrorKind::InvalidData => tls(e.to_string()),
                ErrorKind::TimedOut | ErrorKind::WouldBlock => MailError::Unreachable { host: to.host.clone(), port: to.port, why: "it didn't answer in time".into() },
                _ => tls("the server hung up".into()),
            })?;
        }
        stream.flush().ok();
        Ok(Opened { stream: Box::new(stream), greeted })
    }
}

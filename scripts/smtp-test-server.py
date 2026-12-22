"""The sending half of the throwaway test mail server (see dovecot-test-server.sh).

Submission on 10587 (STARTTLS), 10465 (TLS from the first byte) and 10025 (plaintext, for the
emulator check on its private network). Every accepted message is written into the test mailbox's
Maildir, so what is sent can be read back over IMAP.
"""
import os
import ssl
import sys
import threading
import time
from pathlib import Path

from aiosmtpd.controller import Controller
from aiosmtpd.smtp import AuthResult, LoginPassword

root = Path(sys.argv[1])
listen = os.environ.get("MAIL_DOVECOT_LISTEN", "127.0.0.1")
USER, PASSWORD = b"ada@example.test", b"correct horse"


class IntoMaildir:
    count = 0

    async def handle_DATA(self, server, session, envelope):
        IntoMaildir.count += 1
        box = root / "mail/ada/Maildir"
        name = f"{int(time.time())}.M{IntoMaildir.count}P{os.getpid()}.test"
        for sub in ("tmp", "new", "cur"):
            (box / sub).mkdir(parents=True, exist_ok=True)
        tmp = box / "tmp" / name
        tmp.write_bytes(envelope.original_content.replace(b"\r\n", b"\n"))
        tmp.rename(box / "new" / name)
        nobody = int(os.popen("id -u nobody").read() or 65534)
        for p in [box, *box.rglob("*")]:
            os.chown(p, nobody, -1)
        return "250 2.0.0 queued"


def check(server, session, envelope, mechanism, data):
    ok = isinstance(data, LoginPassword) and data.login == USER and data.password == PASSWORD
    return AuthResult(success=ok, handled=ok)


tls = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
tls.load_cert_chain(root / "tls/cert.pem", root / "tls/key.pem")
common = dict(hostname=listen, authenticator=check, auth_required=True)
for c in (
    Controller(IntoMaildir(), port=10587, tls_context=tls, require_starttls=True, **common),
    Controller(IntoMaildir(), port=10465, ssl_context=tls, auth_require_tls=False, **common),
    Controller(IntoMaildir(), port=10025, auth_require_tls=False, **common),
):
    c.start()
threading.Event().wait()

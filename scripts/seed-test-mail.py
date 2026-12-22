#!/usr/bin/env python3
"""Put a few invented messages into the throwaway mailbox of dovecot-test-server.sh, for the on-screen checks.

  scripts/seed-test-mail.py /tmp/ygm-mail
"""
import smtplib
import ssl
import sys
from email.message import EmailMessage
from pathlib import Path

root = Path(sys.argv[1])
ME = "Ada <ada@example.test>"
PNG = (Path(__file__).resolve().parent.parent / "ubuntu-touch/assets/logo.png").read_bytes()


def message(who, subject, text, html=None):
    m = EmailMessage()
    m["From"], m["To"], m["Subject"] = who, ME, subject
    m.set_content(text)
    if html:
        m.add_alternative(html, subtype="html")
    return m


shop = message("The Hat Shop <news@hats.example>", "Winter hats are here", "Wool, felt and two kinds of silly.")
code = message("Example Bank <no-reply@bank.example>", "Your verification code", "Your verification code is 482913. It is valid for 10 minutes.")
files = message("Tomas Lind <tomas@example.test>", "Notes from Tuesday", "They are attached.\n\nTomas\n")
files.add_attachment("Things we said\n", filename="notes from tuesday.txt")
hello = message(
    "Priya Raman <priya@example.test>", "Hello from the test server",
    "Shall we meet on Thursday?\n\nPriya",
    """<html><body style="font-family:Georgia,serif"><p>Hello Ada,</p><p>Shall we meet on <b>Thursday</b>? The plan is on
    <a href="https://example.test/plan">this page</a>.</p><p><img src="cid:sketch" width="120" alt="A sketch"></p>
    <p><img src="https://pictures.example/map.jpg" width="300" alt="The map"></p>
    <img src="https://t.example/open.gif?u=1" width="1" height="1"><script>document.body.innerHTML = 'scripts ran'</script><p>Priya</p></body></html>""",
)
hello.get_payload()[1].add_related(PNG, "image", "png", cid="<sketch>")

context = ssl.create_default_context(cafile=str(root / "tls/ca.pem"))
with smtplib.SMTP_SSL("localhost", 10465, context=context) as s:
    s.login("ada@example.test", "correct horse")
    for m in (shop, code, files, hello):
        s.send_message(m, "ada@example.test", ["ada@example.test"])

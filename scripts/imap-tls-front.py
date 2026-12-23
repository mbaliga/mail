"""TLS in front of the throwaway test mail server on macOS (see dovecot-test-server.sh).

There Dovecot's mailbox process finds an encrypted connection already closed when its sign-in process hands it over.
So Dovecot listens in the clear, to this machine only (10144), and this does the encrypting: 10993 from the first
byte, 10143 after STARTTLS. Everything said once encrypted is Dovecot's own.
"""
import asyncio
import ssl
import sys
from pathlib import Path

root = Path(sys.argv[1])
tls = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
tls.load_cert_chain(root / "tls/cert.pem", root / "tls/key.pem")
CAN = b"IMAP4rev1 STARTTLS LOGINDISABLED"


async def pump(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except (OSError, ssl.SSLError):
        pass
    finally:
        writer.close()


async def encrypted(reader, writer, greet=True):
    try:
        from_dovecot, to_dovecot = await asyncio.open_connection("127.0.0.1", 10144)
        if not greet:
            await from_dovecot.readline()
    except OSError:
        return writer.close()
    await asyncio.gather(pump(reader, to_dovecot), pump(from_dovecot, writer))


async def starttls(reader, writer):
    try:
        writer.write(b"* OK [CAPABILITY " + CAN + b"] ready\r\n")
        while line := await reader.readline():
            tag, _, command = line.strip().partition(b" ")
            command = command.upper()
            if command == b"STARTTLS":
                writer.write(tag + b" OK Begin TLS\r\n")
                await writer.start_tls(tls)
                return await encrypted(reader, writer, greet=False)
            if command == b"CAPABILITY":
                writer.write(b"* CAPABILITY " + CAN + b"\r\n" + tag + b" OK\r\n")
            else:
                writer.write(tag + b" NO Encrypt first\r\n")
        writer.close()
    except (OSError, ssl.SSLError):
        writer.close()


async def main():
    await asyncio.start_server(encrypted, "127.0.0.1", 10993, ssl=tls)
    await asyncio.start_server(starttls, "127.0.0.1", 10143)
    await asyncio.Event().wait()


asyncio.run(main())

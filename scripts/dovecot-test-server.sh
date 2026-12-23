#!/usr/bin/env bash
# Start a throwaway mail server for the tests in mail-core/src/test/kotlin/dev/aarso/mail/it: a real
# Dovecot (IMAP, POP3, ManageSieve) and scripts/smtp-test-server.py, which puts what it accepts into
# the same mailbox. Everything lives under the directory given; nothing outside it is touched.
# Needs: dovecot-core dovecot-imapd dovecot-pop3d dovecot-sieve dovecot-managesieved openssl, and
# python3 with aiosmtpd. Run as root (Dovecot drops its own privileges).
#
#   scripts/dovecot-test-server.sh start /tmp/ygm-dovecot   then  MAIL_DOVECOT=/tmp/ygm-dovecot ./gradlew :mail-core:test
#   scripts/dovecot-test-server.sh stop  /tmp/ygm-dovecot
#
# Invented credentials for an invented mailbox: ada@example.test / correct horse
set -euo pipefail
cmd="${1:?start|stop}"; dir="${2:?directory}"
if [ "$cmd" = stop ]; then
  doveadm -c "$dir/dovecot.conf" stop || true
  for p in smtp front; do [ -f "$dir/$p.pid" ] && kill "$(cat "$dir/$p.pid")" || true; done
  exit 0
fi
here="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$dir/run" "$dir/mail/ada" "$dir/tls"
# A root of its own (tls/ca.pem) and a server certificate it signed (tls/cert.pem), as a provider's would be:
# strict clients refuse a server that shows its root itself, and Apple's also want the extended key usage.
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=ygm test root" -addext "basicConstraints=critical,CA:TRUE" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$dir/tls/ca-key.pem" -out "$dir/tls/ca.pem" 2>/dev/null
openssl req -newkey rsa:2048 -nodes -subj "/CN=ygm test" -keyout "$dir/tls/key.pem" -out "$dir/tls/server.csr" 2>/dev/null
printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid\n' > "$dir/tls/server.ext"
openssl x509 -req -in "$dir/tls/server.csr" -CA "$dir/tls/ca.pem" -CAkey "$dir/tls/ca-key.pem" -CAcreateserial -days 2 \
  -extfile "$dir/tls/server.ext" -out "$dir/tls/cert.pem" 2>/dev/null
rm -f "$dir/tls/ca-key.pem"
echo 'ada@example.test:{PLAIN}correct horse' > "$dir/users"
owner=nobody group=nogroup
# macOS has neither a usable "nobody" nor a "nogroup".
if [ "$(uname)" = Darwin ]; then owner="${SUDO_USER:?run it with sudo}"; group="$(id -gn "$owner")"; fi
chown -R "$owner" "$dir/mail"
chmod 755 "$dir" "$dir/tls"; chmod 644 "$dir/users" "$dir/tls/cert.pem" "$dir/tls/ca.pem"

if [[ "$(dovecot --version)" == 2.4* ]]; then
# Dovecot 2.4, as Homebrew has it, for the Apple checks: the same mailbox over IMAP alone, in its newer language,
# with imap-tls-front.py doing the encrypting.
cat > "$dir/dovecot.conf" <<EOF
dovecot_config_version = 2.4.0
dovecot_storage_version = 2.4.0
protocols = imap
base_dir = $dir/run
log_path = $dir/dovecot.log
listen = 127.0.0.1
default_login_user = $owner
default_internal_user = $owner
default_internal_group = $group
# macOS refuses a limit below what a process has already mapped, and that is more than Dovecot's usual one.
default_vsz_limit = unlimited
ssl = no
auth_allow_cleartext = yes
auth_mechanisms = plain login
first_valid_uid = 1
mail_driver = maildir
mail_path = $dir/mail/ada/Maildir
passdb passwd-file {
  passwd_file_path = $dir/users
}
userdb static {
  fields {
    uid = $owner
    gid = $group
    home = $dir/mail/ada
  }
}
service imap-login {
  inet_listener imap {
    port = 10144
  }
  inet_listener imaps {
    port = 0
  }
}
namespace inbox {
  inbox = yes
  mailbox Sent {
    special_use = \\Sent
    auto = subscribe
  }
  mailbox Drafts {
    special_use = \\Drafts
    auto = subscribe
  }
  mailbox Trash {
    special_use = \\Trash
    auto = subscribe
  }
  mailbox Junk {
    special_use = \\Junk
    auto = subscribe
  }
  mailbox Archive {
    special_use = \\Archive
    auto = subscribe
  }
}
EOF
nohup python3 "$here/imap-tls-front.py" "$dir" > "$dir/front.log" 2>&1 &
echo $! > "$dir/front.pid"
else
cat > "$dir/dovecot.conf" <<EOF
protocols = imap pop3 sieve
base_dir = $dir/run
log_path = $dir/dovecot.log
listen = ${MAIL_DOVECOT_LISTEN:-127.0.0.1}
default_login_user = nobody
default_internal_user = nobody
default_internal_group = nogroup
ssl = yes
ssl_cert = <$dir/tls/cert.pem
ssl_key = <$dir/tls/key.pem
# Plaintext sign-in is allowed only so the emulator check can use it on its own private network.
disable_plaintext_auth = no
auth_mechanisms = plain login
first_valid_uid = 1
mail_location = maildir:$dir/mail/%n/Maildir
passdb {
  driver = passwd-file
  args = $dir/users
}
userdb {
  driver = static
  args = uid=nobody gid=nogroup home=$dir/mail/%n
}
service imap-login {
  inet_listener imap {
    port = 10143
  }
  inet_listener imaps {
    port = 10993
  }
}
service pop3-login {
  inet_listener pop3 {
    port = 10110
  }
  inet_listener pop3s {
    port = 10995
  }
}
service managesieve-login {
  inet_listener sieve {
    port = 14190
  }
}
plugin {
  sieve = file:~/sieve;active=~/.dovecot.sieve
}
namespace inbox {
  inbox = yes
  mailbox Sent {
    special_use = \\Sent
    auto = subscribe
  }
  mailbox Drafts {
    special_use = \\Drafts
    auto = subscribe
  }
  mailbox Trash {
    special_use = \\Trash
    auto = subscribe
  }
  mailbox Junk {
    special_use = \\Junk
    auto = subscribe
  }
  mailbox Archive {
    special_use = \\Archive
    auto = subscribe
  }
}
EOF
fi
dovecot -c "$dir/dovecot.conf"
MAIL_DOVECOT_LISTEN="${MAIL_DOVECOT_LISTEN:-127.0.0.1}" nohup python3 "$here/smtp-test-server.py" "$dir" > "$dir/smtp.log" 2>&1 &
echo $! > "$dir/smtp.pid"
up() { (echo > "/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
for _ in $(seq 1 100); do up 10143 && up 10993 && up 10587 && up 10465 && exit 0; sleep 0.1; done
echo "The test mail server did not start:" >&2; cat "$dir"/*.log >&2; exit 1

"""Drive the shrunk release build on an emulator against the throwaway test server.

First run, a refused password, a working sign-in, reading a message, sending one, and a restart:
the path a stranger takes, on the build Play would get. Also reads the system log afterwards and
fails if the password or any message text is in it.

    scripts/dovecot-test-server.sh start DIR      (on this machine; the emulator sees it as 10.0.2.2)
    python3 scripts/emulator-check.py DIR OUT     (with one emulator running and the app installed)
"""
import re
import smtplib
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from email.message import EmailMessage
from email.utils import formatdate, make_msgid
from pathlib import Path

APP = "com.asoc.youvegotmail"
SERVER, OUT = Path(sys.argv[1]), Path(sys.argv[2])
OUT.mkdir(parents=True, exist_ok=True)
SECRET_BODY = "The signed copy is with the porter, ask for the green folder."
SENT_BODY = "Sent by the release build"
PASSWORD = "correct horse"
shots = 0


def adb(*args, check=True, binary=False):
    r = subprocess.run(["adb", *args], capture_output=True, timeout=120)
    if check and r.returncode:
        raise SystemExit(f"adb {' '.join(args)}: {r.stderr.decode(errors='replace')}")
    return r.stdout if binary else r.stdout.decode(errors="replace")


def sh(cmd, check=True):
    return adb("shell", cmd, check=check)


def shot(name):
    global shots
    shots += 1
    (OUT / f"{shots:02d}-{name}.png").write_bytes(adb("exec-out", "screencap", "-p", binary=True))
    print(f"   [{name}]", " | ".join(label(n).strip().replace("\n", " ") for n in nodes() if label(n).strip())[:900], flush=True)


def nodes():
    for _ in range(8):
        out = sh("uiautomator dump /sdcard/ui.xml", check=False)
        if "dumped" in out:
            xml = sh("cat /sdcard/ui.xml")
            (OUT / "last-ui.xml").write_text(xml)
            try:
                nodes.last = list(ET.fromstring(xml).iter("node"))
                return nodes.last
            except ET.ParseError:
                pass
        time.sleep(1)
    raise SystemExit("the screen could not be read")


def label(n):
    return (n.get("text") or "") + "\n" + (n.get("content-desc") or "")


def layout():
    """Every labelled node with its place: what the log needs when a step goes wrong."""
    for n in nodes():
        if label(n).strip() or n.get("scrollable") == "true":
            marks = "".join(k[0] for k in ("scrollable", "focused", "clickable", "enabled") if n.get(k) == "true")
            print(f"      {n.get('bounds'):<24} {marks:<4} {n.get('class', '').split('.')[-1]:<12} {label(n).strip()[:80]!r}", flush=True)


def fail(why):
    shot("FAILED")
    layout()
    print(sh("dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'", check=False))
    (OUT / "logcat.txt").write_text(sh("logcat -d", check=False))
    raise SystemExit(f"FAILED: {why}")


def wait(text, seconds=60, gone=False):
    end = time.time() + seconds
    while time.time() < end:
        hit = [n for n in nodes() if text.lower() in label(n).lower()]
        if bool(hit) != gone:
            return hit[0] if hit else None
        time.sleep(1)
    fail(f"{'still there' if gone else 'never appeared'}: {text!r}")


def centre(n):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", n.get("bounds")))
    return (x1 + x2) // 2, (y1 + y2) // 2, y2 - y1


def tap(n):
    x, y, _ = centre(n)
    sh(f"input tap {x} {y}")
    time.sleep(0.6)


def box(n):
    return tuple(map(int, re.findall(r"\d+", n.get("bounds"))))


def viewport(ns):
    """The page's scrolling area: what a keyboard or a footer leaves of it, not the whole screen."""
    areas = [box(n) for n in ns if n.get("scrollable") == "true"]
    return max(areas, key=lambda b: b[3] - b[1], default=(0, 0, 1080, 2400))


def scroll(ns, share):
    """Move the page by a share of its height; positive goes on, negative goes back."""
    x1, y1, x2, y2 = viewport(ns)
    mid, half = (y1 + y2) // 2, int((y2 - y1) * abs(share) / 2)
    a, b = (mid + half, mid - half) if share > 0 else (mid - half, mid + half)
    sh(f"input swipe {x1 + 40} {a} {x1 + 40} {b} 400")
    time.sleep(0.8)


def find(match, what, tries=12, share=0.4):
    """The nodes that match and are wholly inside the scrolling area, scrolling on until there is one."""
    for _ in range(tries):
        ns = nodes()
        _, top, _, bottom = viewport(ns)
        hit = [n for n in ns if match(n) and box(n)[1] >= top and box(n)[3] <= bottom and box(n)[3] - box(n)[1] > 20]
        if hit:
            return hit
        scroll(ns, share)
    fail(f"not found: {what}")


def is_field(desc):
    def match(n):
        if not n.get("class", "").endswith("EditText"):
            return False
        x1, y1, x2, y2 = box(n)
        # A short field's name can be a node of its own, lying on top of it.
        named = [box(m) for m in nodes.last if desc in (m.get("content-desc") or "") and not m.get("class", "").endswith("EditText")]
        return desc in label(n) or any(x1 <= a and y1 <= b and c <= x2 and d <= y2 for a, b, c, d in named)
    return match


def field(desc, text, index=0, clear=False):
    tap(find(is_field(desc), f"field {desc}")[index])
    if clear:
        sh("input keyevent KEYCODE_MOVE_END" + " KEYCODE_DEL" * 40)
    sh("input text '" + text.replace(" ", "%s") + "'")
    time.sleep(0.4)


def button(text, index=0):
    tap(find(lambda n: n.get("text", "").strip() == text, f"button {text}")[index])


def press(text):
    """A footer button: pinned at the bottom, so the last thing on the page with exactly this text."""
    end = time.time() + 20
    while time.time() < end:
        hit = [n for n in nodes() if n.get("text", "").strip() == text]
        if hit:
            return tap(hit[-1])
        time.sleep(1)
    fail(f"no button {text!r}")


def tap_label(text, seconds=60):
    tap(wait(text, seconds))


def deliver():
    m = EmailMessage()
    m["From"], m["To"], m["Subject"] = "Priya Raman <priya@example.test>", "ada@example.test", "Lease for the flat"
    m["Date"], m["Message-ID"] = formatdate(), make_msgid(domain="example.test")
    m.set_content(f"Hi Ada,\n\nCould you bring your passport on Thursday at three?\n\n{SECRET_BODY}\n\nPriya\n")
    with smtplib.SMTP("127.0.0.1", 10025) as s:
        s.login("ada@example.test", PASSWORD)
        s.send_message(m, "priya@example.test", ["ada@example.test"])


# Still screens (the provider strip drifts otherwise) and no on-screen keyboard over the fields.
for s in ("window_animation_scale", "transition_animation_scale", "animator_duration_scale"):
    sh(f"settings put global {s} 0")
sh("settings put secure show_ime_with_hard_keyboard 0")
print("Screen:", " ".join(sh("wm size").split()), " ".join(sh("wm density").split()))
sh(f"pm grant {APP} android.permission.POST_NOTIFICATIONS")
sh("logcat -c", check=False)
deliver()

print("1. first run", flush=True)
sh(f"am start -W -n {APP}/dev.aarso.mail.app.MainActivity")
wait("set up yet")
time.sleep(2)
shot("first-run")

print("2. a mail link with no account leads to setup, and a provider that can't work says so")
sh(f"am start -W -a android.intent.action.SENDTO -d mailto:x@example.test -p {APP}")
wait("Works with")
shot("add-account")
field("you@", "ada@outlook.com")
press("Continue")
wait("registered with Microsoft yet")
shot("outlook")
press("Go back")

print("3. a refused password is explained")
wait("Works with")
press("Enter servers myself")
wait("Incoming")
field("you@example.com", "ada@example.test", clear=True)
field("Password", "wrong")
field("imap.example.com", "10.0.2.2")
field("Port", "10143", clear=True)
button("None")
shot("servers")
for _ in range(4):  # to the end of the page, where the last Port and None are the sending server's
    scroll(nodes(), 0.7)
field("smtp.example.com", "10.0.2.2")
field("Port", "10025", index=-1, clear=True)
button("None", index=-1)
press("Sign in")
wait("didn't accept that sign-in", 90)
shot("refused")

print("4. the right one signs in and mail arrives")
for _ in range(5):
    scroll(nodes(), -0.7)
field("Password", PASSWORD, clear=True)
press("Sign in")
wait("new mail", 120)
line = wait("Priya", 120)
time.sleep(3)
shot("home")

print("5. the message opens with its text")
tap(line)
wait("green folder", 60)
shot("message")

print("6. a message goes out")
sh(f"am start -W -a android.intent.action.SENDTO -d 'mailto:ada@example.test?subject=From%20the%20phone&body={SENT_BODY.replace(' ', '%20')}' -p {APP}")
wait("From the phone")
shot("compose")
press("Send")
end = time.time() + 150
maildir = SERVER / "mail/ada/Maildir"
while not any(SENT_BODY in p.read_text(errors="replace") for d in ("new", "cur") for p in (maildir / d).glob("*") if p.is_file()):
    if time.time() > end:
        fail("the message never reached the server")
    time.sleep(2)

print("7. after a restart the account is still there, and settings and the policy open")
sh(f"am force-stop {APP}")
sh(f"am start -W -n {APP}/dev.aarso.mail.app.MainActivity")
wait("new mail", 90)
tap_label("Settings")
wait("ada@example.test")
shot("settings")
tap(find(lambda n: n.get("text", "") == "Privacy policy", "Privacy policy", tries=60, share=0.7)[0])
wait("The short version")
shot("privacy")

log = sh("logcat -d")
(OUT / "logcat.txt").write_text(log)
if "FATAL EXCEPTION" in log and APP in log.split("FATAL EXCEPTION", 1)[1][:600]:
    raise SystemExit("FAILED: the app crashed, see logcat.txt")
leaks = [s for s in (PASSWORD, "wrong password", SECRET_BODY[:30], SENT_BODY, "Lease for the flat", "green folder") if s in log]
# Android itself logs the text of an intent it is asked to start; that is this script's doing, not the app's.
pid_lines = "\n".join(l for l in log.splitlines() if "ActivityTaskManager" not in l and "ActivityManager" not in l and "am start" not in l)
leaks = [s for s in leaks if s in pid_lines]
if leaks:
    raise SystemExit(f"FAILED: in the system log: {leaks}")
print("All seven steps passed; nothing private in the system log.")

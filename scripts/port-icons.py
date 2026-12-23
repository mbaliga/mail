#!/usr/bin/env python3
"""Take the interface icons, provider marks, typeface and app icon of the Android app to the two ports.

HyIcons in Icons.kt and res/drawable/provider_*.xml stay the only place they are drawn. Run after changing
them; CI runs it with --check. The app icons need Pillow and are left alone by --check and without it.
"""
import json
import re
import shutil
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "app/src/main/res"
KOTLIN = (ROOT / "app/src/main/java/dev/aarso/mail/app/ui/components/Icons.kt").read_text(encoding="utf-8")
UT = ROOT / "ubuntu-touch/assets"
XC = ROOT / "ios/App/Resources/Assets.xcassets"
USED = """arrowLeft archive trash star starFilled mail reply replyAll forward send pencil plus search settings folder menu check
close chevronRight chevronDown paperclip download image inbox sent drafts all outbox person more info alert undo copy refresh lock external""".split()

out = {}


def strings(s):
    return re.findall(r'"([^"]*)"', s)


def icon(name):
    m = re.search(rf'val {name} = (glyph|stream)\("{name}",(.*)\)\n', KOTLIN)
    kind, args = m.groups()
    if kind == "stream":
        paths = "".join(f'<path d="{d}"/>' for d in strings(args))
        flip = ' transform="matrix(-1 0 0 1 48 0)"' if "mirrored = true" in args else ""
        return f'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 48 48"><g fill="none" stroke="#000000" stroke-width="3" stroke-miterlimit="10"{flip}>{paths}</g></svg>\n'
    lines = strings(re.search(r"lines = listOf\((.*?)\)(?:,|$)", args).group(1)) if "lines" in args else []
    fills = strings(args[args.index("fills"):]) if "fills" in args else []
    body = "".join(f'<path d="{d}" fill="none" stroke="#000000" stroke-width="1.5" stroke-miterlimit="10"/>' for d in lines)
    body += "".join(f'<path d="{d}" fill="#000000"/>' for d in fills)
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">{body}</svg>\n'


def provider(path):
    a = "{http://schemas.android.com/apk/res/android}"
    v = ET.parse(path).getroot()
    paths = "".join(f'<path fill="{p.get(a + "fillColor")}" d="{p.get(a + "pathData")}"/>' for p in v.iter("path"))
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 {v.get(a + "viewportWidth")} {v.get(a + "viewportHeight")}">{paths}</svg>\n'


def asset(name, svg, template):
    info = {"images": [{"filename": f"{name}.svg", "idiom": "universal"}], "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template" if template else "original"}}
    out[XC / f"{name}.imageset/{name}.svg"] = svg
    out[XC / f"{name}.imageset/Contents.json"] = json.dumps(info, indent=2) + "\n"


out[XC / "Contents.json"] = json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
for n in USED:
    out[UT / f"icons/{n}.svg"] = icon(n)
    asset(n, icon(n), True)
for p in sorted((RES / "drawable").glob("provider_*.xml")):
    out[UT / f"icons/{p.stem}.svg"] = provider(p)
    asset(p.stem, provider(p), False)
fonts = {UT / f"fonts/{f.name}": f for f in sorted((RES / "font").glob("*.ttf")) if "light" not in f.name}

if "--check" in sys.argv:
    stale = [p for p, t in out.items() if not p.exists() or p.read_text() != t] + [p for p, f in fonts.items() if not p.exists() or p.read_bytes() != f.read_bytes()]
    if stale:
        sys.exit("Out of step with the Android app, run scripts/port-icons.py: " + ", ".join(str(p.relative_to(ROOT)) for p in stale))
else:
    for p, t in out.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(t)
    for p, f in fonts.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(f, p)
    try:
        from PIL import Image
    except ImportError:
        print("Pillow is not here: app icons left as they are")
    else:
        art = Image.open(ROOT / "fastlane/metadata/android/en-US/images/icon.png").convert("RGB")
        # The supplied artwork is 512 px. Apple wants 1024: this is that, enlarged, until the original comes at that size.
        d = XC / "AppIcon.appiconset"
        d.mkdir(parents=True, exist_ok=True)
        art.resize((1024, 1024), Image.LANCZOS).save(d / "icon.png", optimize=True)
        (d / "Contents.json").write_text(json.dumps({"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}], "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
        art.resize((256, 256), Image.LANCZOS).save(UT / "logo.png", optimize=True)
print(f"{len(USED)} icons, {len(out)} files")

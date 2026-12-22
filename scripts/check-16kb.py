"""Fail if a 64-bit native library in an AAB or APK is not laid out for 16 KB memory pages.

Google Play refuses such uploads for apps that target Android 15 or later. Reads the ELF program
headers directly: every loadable segment must be aligned to at least 16384.
"""
import struct
import sys
import zipfile

bad = checked = 0
for path in sys.argv[1:]:
    with zipfile.ZipFile(path) as z:
        for name in z.namelist():
            if not name.endswith(".so") or not ("arm64-v8a" in name or "x86_64" in name):
                continue
            data = z.read(name)
            if data[:4] != b"\x7fELF" or data[4] != 2:
                continue
            phoff, = struct.unpack_from("<Q", data, 32)
            phentsize, phnum = struct.unpack_from("<HH", data, 54)
            aligns = []
            for i in range(phnum):
                off = phoff + i * phentsize
                if struct.unpack_from("<I", data, off)[0] == 1:  # PT_LOAD
                    aligns.append(struct.unpack_from("<Q", data, off + 48)[0])
            ok = min(aligns) >= 16384
            checked += 1
            bad += not ok
            print(f"{'ok ' if ok else 'BAD'} {min(aligns):>6}  {name}")
print(f"{checked} libraries checked, {bad} not ready for 16 KB pages")
sys.exit(1 if bad or not checked else 0)

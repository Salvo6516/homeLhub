#!/usr/bin/env python3
"""Genera l'icona di HomeLhub per tutti i sistemi: python3 icon/make_icon.py (serve rsvg-convert).

La faccina felice dell'app su una striscia da etichettatrice, attaccata un po' storta. Disegno su 100x100.
"""
import math
import struct
import subprocess
import zlib
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
RES = APP / "android/app/src/main/res"

ORANGE, DARK = "#fe8019", "#282828"   # Gruvbox, la palette predefinita
TILT = math.radians(-6)
TAPE = [(10, 23), (90, 23), (85, 36.5), (90, 50), (85, 63.5), (90, 77),
        (10, 77), (15, 63.5), (10, 50), (15, 36.5)]


def outline(points):
    return "M" + "L".join(f"{x:.2f},{y:.2f}" for x, y in points) + "Z"


def eye(x, y, a=9.5, h=12, t=7):
    """Un accento circonflesso centrato in x: due braccia larghe [a] e alte [h], spesse [t], con la punta smussata."""
    length = math.hypot(a, h)
    nx, ny, tip = h / length * t / 2, a / length * t / 2, t / 2 * length / a
    flat = tip * .45   # quanto si taglia della punta
    right = [(flat * a / h, y - tip + flat), (a + nx, y + h - ny), (a - nx, y + h + ny)]
    return ([(x - dx, dy) for dx, dy in reversed(right)] + [(x + dx, dy) for dx, dy in right]
            + [(x, y + tip)])


def mascot(scale=1.0):
    """(striscia, faccina), storte e rimpicciolite attorno al centro."""
    def place(points):
        c, k = math.cos(TILT) * scale, math.sin(TILT) * scale
        return outline([(50 + (x - 50) * c - (y - 50) * k, 50 + (x - 50) * k + (y - 50) * c) for x, y in points])
    mouth = [(38.5, 61), (61.5, 61), (61.5, 67.5), (38.5, 67.5)]
    return place(TAPE), "".join(place(x) for x in (eye(31, 37), eye(69, 37), mouth))


def svg(layers, clip):
    body = "".join(f'<path d="{d}" fill="{c}"/>' for d, c in layers)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><clipPath id="c">{clip}</clipPath>'
            f'<g clip-path="url(#c)">{body}</g></svg>\n')


def vector(layers, holes=False):
    """Vector drawable di Android (108 dp)."""
    rule = ' android:fillType="evenOdd"' if holes else ""
    paths = "".join(f'    <path android:pathData="{d}" android:fillColor="{c}"{rule} />\n' for d, c in layers)
    return ('<vector xmlns:android="http://schemas.android.com/apk/res/android"\n    android:width="108dp" '
            'android:height="108dp"\n    android:viewportWidth="100" android:viewportHeight="100">\n'
            + paths + "</vector>\n")


def png(source, size):
    return subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size)], input=source.encode(),
                          stdout=subprocess.PIPE, check=True).stdout


def bitmap(data):
    """PNG RGBA -> immagine per .ico (BGRA dal basso, piu' la maschera vuota)."""
    w, h, depth, kind = struct.unpack(">IIBB", data[16:26])
    assert (depth, kind) == (8, 6)
    pos, raw = 8, b""
    while pos < len(data):
        n = struct.unpack(">I", data[pos:pos + 4])[0]
        if data[pos + 4:pos + 8] == b"IDAT":
            raw += data[pos + 8:pos + 8 + n]
        pos += n + 12
    raw, rows, prev = zlib.decompress(raw), [], bytearray(w * 4)
    for y in range(h):
        f, row = raw[y * (w * 4 + 1)], bytearray(raw[y * (w * 4 + 1) + 1:(y + 1) * (w * 4 + 1)])
        for i in range(w * 4):
            a, b, c = row[i - 4] if i > 3 else 0, prev[i], prev[i - 4] if i > 3 else 0
            pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
            paeth = a if pa <= pb and pa <= pc else b if pb <= pc else c
            row[i] = (row[i] + (0, a, b, (a + b) // 2, paeth)[f]) & 255
        rows.append(row)
        prev = row
    out = bytearray(struct.pack("<IiiHHIIiiII", 40, w, h * 2, 1, 32, 0, 0, 0, 0, 0, 0))
    for row in reversed(rows):
        for i in range(0, w * 4, 4):
            out += bytes((row[i + 2], row[i + 1], row[i], row[i + 3]))
    return bytes(out) + bytes(((w + 31) // 32 * 4) * h)


def ico(source, sizes=(16, 20, 24, 32, 40, 48, 64, 256)):
    images = [png(source, s) if s == 256 else bitmap(png(source, s)) for s in sizes]
    offset, head = 6 + 16 * len(sizes), struct.pack("<HHH", 0, 1, len(sizes))
    for s, im in zip(sizes, images):
        head += struct.pack("<BBBBHHII", s % 256, s % 256, 0, 0, 1, 32, len(im), offset)
        offset += len(im)
    return head + b"".join(images)


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode())


back = [("M0,0H100V100H0Z", ORANGE)]
tape, face = mascot()
full = svg(back + [(tape, DARK), (face, ORANGE)], '<rect x="3" y="3" width="94" height="94" rx="21"/>')
write(APP / "icon/homelhub.svg", full)
write(APP / "windows/runner/resources/app_icon.ico", ico(full))
for name, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
    write(RES / f"mipmap-{name}/ic_launcher.png", png(full, size))
# Icona adattiva: Android ritaglia la forma, la striscia sta nel cerchio sempre visibile (raggio 30,5).
tape, face = mascot(.62)
write(RES / "drawable/ic_launcher_background.xml", vector(back))
write(RES / "drawable/ic_launcher_foreground.xml", vector([(tape, DARK), (face, ORANGE)]))
# Icona a tema: un colore solo, quindi la faccina e' un buco nella striscia.
write(RES / "drawable/ic_launcher_monochrome.xml", vector([(tape + face, "#ffffff")], holes=True))
write(RES / "mipmap-anydpi-v26/ic_launcher.xml", """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
</adaptive-icon>
""")

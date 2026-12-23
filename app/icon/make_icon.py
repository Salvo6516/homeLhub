#!/usr/bin/env python3
"""Genera l'icona di HomeLhub per tutti i sistemi: python3 icon/make_icon.py (serve rsvg-convert).

Una casa low poly le cui facce partono da un nodo centrale, l'hub. Disegno su 100x100.
"""
import random
import struct
import subprocess
import zlib
from pathlib import Path

APP = Path(__file__).resolve().parent.parent
RES = APP / "android/app/src/main/res"

A, L, R, M1, M2 = (50, 12), (10, 47), (90, 47), (29, 30.4), (69, 28.6)
H, P1, P2, P3, P4 = (50, 56), (35, 43), (63, 41), (37, 73), (65, 71)
WL, WR, BL, BR, BM = (21, 49.5), (79, 49.5), (21, 87), (79, 87), (52, 87)
HOUSE = [  # punti, colore: tetto caldo, muri freddi, luce da sinistra in alto
    ((A, M1, P1), "#ffb45e"), ((M1, L, P1), "#ff9a52"), ((L, H, P1), "#f27a4b"), ((A, P1, H), "#ff8a50"),
    ((A, H, P2), "#ee6550"), ((A, P2, M2), "#e2554f"), ((M2, R, P2), "#c9434f"), ((R, H, P2), "#b23a50"),
    ((WL, BL, P3), "#d5f3f0"), ((WL, P3, H), "#b5e6e4"), ((BL, BM, P3), "#97d5d8"), ((BM, H, P3), "#7cc3cc"),
    ((BM, H, P4), "#5fa9bb"), ((BM, BR, P4), "#4a90a8"), ((BR, WR, P4), "#3d7c98"), ((WR, H, P4), "#5299b0"),
]
HUB = [((50 + x, 56 + y), c) for x, y, c in
       ((0, -8, "#fffdf0"), (7, -4, "#fff3c4"), (7, 4, "#ffe08a"), (0, 8, "#ffd166"), (-7, 4, "#ffe9a8"), (-7, -4, "#fff8dc"))]
HUB = [((H, HUB[i][0], HUB[(i + 1) % 6][0]), HUB[i][1]) for i in range(6)]


def background():
    rnd, n = random.Random(9), 5
    pts = {(i, j): (i * 100 / n + (rnd.uniform(-6, 6) if 0 < i < n else 0),
                    j * 100 / n + (rnd.uniform(-6, 6) if 0 < j < n else 0))
           for i in range(n + 1) for j in range(n + 1)}
    top, bottom, out = (58, 63, 122), (20, 24, 56), []
    for i in range(n):
        for j in range(n):
            a, b, c, d = pts[i, j], pts[i + 1, j], pts[i + 1, j + 1], pts[i, j + 1]
            for t in (((a, b, c), (a, c, d)) if (i + j) % 2 else ((a, b, d), (b, c, d))):
                k = sum(x + y for x, y in t) / 600
                light = rnd.uniform(-9, 9)
                rgb = [max(0, min(255, round(p + (q - p) * k + light))) for p, q in zip(top, bottom)]
                out.append((t, "#%02x%02x%02x" % tuple(rgb)))
    return out


def place(shapes, scale, cx=50, cy=50):
    """Riduce attorno al centro della casa (50, 49.5)."""
    return [(tuple((cx + (x - 50) * scale, cy + (y - 49.5) * scale) for x, y in t), c) for t, c in shapes]


def svg(shapes, clip=None):
    # Il bordo dello stesso colore chiude le fessure tra una faccia e l'altra.
    body = "".join(f'<path d="M{" L".join(f"{x:.2f} {y:.2f}" for x, y in t)}Z" fill="{c}" stroke="{c}"/>' for t, c in shapes)
    head = f'<clipPath id="c">{clip}</clipPath><g clip-path="url(#c)"' if clip else "<g"
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{head} stroke-width=".35" '
            f'stroke-linejoin="round">{body}</g></svg>\n')


def vector(shapes, mono=False):
    """Vector drawable di Android (108 dp)."""
    paths = []
    for t, c in shapes:
        data = "M" + "L".join(f"{x:.2f},{y:.2f}" for x, y in t) + "Z"
        if mono:   # conta solo la trasparenza: le facce restano distinguibili
            r, g, b = (int(c[i:i + 2], 16) for i in (1, 3, 5))
            c = "#%02xffffff" % round(95 + 160 * (r * .3 + g * .59 + b * .11) / 255)
        edge = "" if mono else f' android:strokeColor="{c}" android:strokeWidth="0.35"'
        paths.append(f'    <path android:pathData="{data}" android:fillColor="{c}"{edge} />\n')
    return ('<vector xmlns:android="http://schemas.android.com/apk/res/android"\n    android:width="108dp" '
            'android:height="108dp"\n    android:viewportWidth="100" android:viewportHeight="100">\n'
            + "".join(paths) + "</vector>\n")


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


# Un fondo pieno sotto le facce: senza, alle misure piccole si vedrebbero righe chiare tra l'una e l'altra.
back = [(((0, 0), (100, 0), (100, 100), (0, 100)), "#272b59")] + background()
house = [((A, L, H, R), "#e2654f"), ((WL, BL, BR, WR, H), "#7cc3cc")] + HOUSE + HUB
full = svg(back + place(house, .88), '<rect x="3" y="3" width="94" height="94" rx="21"/>')
write(APP / "icon/homelhub.svg", full)
write(APP / "windows/runner/resources/app_icon.ico", ico(full))
for name, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
    write(RES / f"mipmap-{name}/ic_launcher.png", png(full, size))
# Icona adattiva: Android ritaglia la forma, la casa sta nel cerchio sempre visibile.
write(RES / "drawable/ic_launcher_background.xml", vector(back))
write(RES / "drawable/ic_launcher_foreground.xml", vector(place(house, .62)))
write(RES / "drawable/ic_launcher_monochrome.xml", vector(place(HOUSE, .62), mono=True))
write(RES / "mipmap-anydpi-v26/ic_launcher.xml", """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />
</adaptive-icon>
""")

#!/usr/bin/env python3
"""Render an animated GIF preview of the camel cycle using the same sprites."""
import math, sys
from PIL import Image
sys.path.insert(0, __import__('os').path.dirname(__file__))
import make_sprites as ms

SW, SH, SCALE = 110, 34, 6          # scene pixels (2 extra rows for ground)
SKY_DAY, SKY_NIGHT = (34, 40, 60), (14, 16, 32)
SAND, SAND2, PRINT = (228, 192, 132), (214, 175, 112), (170, 128, 78)
ZCOL = (140, 200, 255)
Z = ["zzz", "..z", ".z.", "z..", "zzz"]       # tiny pixel z (3x5)


def scene(cv, x, prints_to, night, zs=()):
    img = Image.new("RGB", (SW, SH), SKY_NIGHT if night else SKY_DAY)
    px = img.load()
    if night:
        for i in range(25):
            sx, sy = (i * 37) % SW, (i * 13) % 20
            px[sx, sy] = (200, 200, 230)
    for gx in range(SW):
        px[gx, SH - 6] = PRINT if (gx < prints_to and gx % 6 in (1, 2)) else SAND
        px[gx, SH - 5] = SAND2
        for gy in range(SH - 4, SH):
            px[gx, gy] = SAND2 if (gx + gy) % 7 else (196, 156, 96)
    oy = SH - 6 - ms.H
    for y in range(ms.H):
        for xx in range(ms.W):
            ch = cv[y][xx]
            if ch != '.' and 0 <= x + xx < SW:
                px[x + xx, oy + y] = ms.PAL[ch]
    for (zx, zy) in zs:
        for j, row in enumerate(Z):
            for i, c in enumerate(row):
                if c == 'z' and 0 <= zx + i < SW and 0 <= zy + j < SH:
                    px[zx + i, zy + j] = ZCOL
    return img.resize((SW * SCALE, SH * SCALE), Image.NEAREST)


walk = [ms.walk_frame(2 * math.pi * i / 8) for i in range(8)]
poses = [ms.pose(n) for n in range(5)]
frames, durs = [], []
def add(img, ms_):
    frames.append(img); durs.append(ms_)

x = -ms.W
while x < 40:                                   # walk in from the left
    add(scene(walk[(x + 64) % 8], x, x + 3, False), 70); x += 1
for n, d in ((0, 500), (1, 600), (2, 700), (3, 800)):   # settle down
    add(scene(poses[n], x, x + 3, n >= 3), d)
for t in range(36):                             # sleeping, z's drifting up
    zs = []
    for k in range(3):
        p = (t + k * 12) % 36
        zs.append((x + 38 + p // 3, x * 0 + 16 - p // 2))
    add(scene(poses[4], x, x + 3, True, zs), 110)
for n in (3, 2, 1, 0):                          # wake up quickly
    add(scene(poses[n], x, x + 3, n >= 3), 250)
while x < SW:                                   # walk off to the right
    add(scene(walk[(x + 64) % 8], x, x + 3, False), 70); x += 1

frames[0].save(sys.argv[1], save_all=True, append_images=frames[1:], duration=durs, loop=0, optimize=True)

# static sheet of the stand -> sleep flow
sheet = Image.new("RGB", ((ms.W + 4) * 5 * 5, (ms.H + 4) * 5), (24, 26, 40))
for n in range(5):
    im = Image.new("RGB", (ms.W, ms.H), (24, 26, 40)); p = im.load()
    for y in range(ms.H):
        for xx in range(ms.W):
            if poses[n][y][xx] != '.': p[xx, y] = ms.PAL[poses[n][y][xx]]
    sheet.paste(im.resize((ms.W * 5, ms.H * 5), Image.NEAREST), (n * (ms.W + 4) * 5 + 10, 10))
sheet.save(sys.argv[2])
print(len(frames), "frames")

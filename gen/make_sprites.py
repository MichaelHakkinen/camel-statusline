#!/usr/bin/env python3
"""Generate HD (half-block, truecolor) camel sprites as bash data files.

Each frame is a pixel canvas W x H; two pixel rows become one terminal row using
'▀' with fg = top pixel, bg = bottom pixel. Output: one file per frame in
sprites/<name>.sh defining arrays  S_<name>_<row>=( cell cell ... ).
Also writes sprites/ground.sh with sand cells (plain and with footprints).
"""
import math, os, sys

W, H = 40, 28                    # canvas in pixels (40 cols x 14 rows)
OUT = sys.argv[1] if len(sys.argv) > 1 else "sprites"

PAL = {
    'D': (92, 58, 33),    # outline
    'B': (205, 155, 95),  # body
    'L': (238, 200, 140), # highlight
    'H': (188, 138, 80),  # hump shade
    'S': (165, 117, 68),  # belly shade
    'E': (25, 18, 12),    # eye
    'W': (255, 250, 235), # eye glint
    'N': (115, 72, 42),   # nostril / mouth
    'T': (110, 72, 40),   # tail tuft
    'R': (196, 58, 48),   # blanket red
    'Y': (242, 196, 72),  # blanket yellow
    'C': (32, 118, 128),  # blanket trim
    'c': (22, 86, 94),    # trim shade
    'r': (142, 38, 34),   # blanket in shadow
    'y': (190, 142, 48),  # tassel tip
    'K': (140, 98, 56),   # far legs
    'M': (185, 135, 80),  # near legs
    'F': (60, 40, 26),    # hooves
    'G': (78, 158, 64),   # palm frond
    'g': (42, 104, 44),   # frond shade
    'O': (112, 72, 32),   # coconut
    'P': (146, 104, 62),  # palm trunk
    'p': (104, 72, 42),   # trunk ring
    'U': (150, 98, 48),   # saddle bag
    'u': (104, 64, 30),   # bag strap / shade
}

BODY_PLAIN = [  # humps + body, no blanket; drawn at (0, 5) when standing
    "....DDD......DDD........",
    "...DLLHD....DLLHD.......",
    "..DLLBHHD..DLLBHHD......",
    ".DLLBBBHHDDLLBBBHHD.....",
    ".DBBBBBBBBBBBBBBBBBD....",
    "DBBBBBBBBBBBBBBBBBBBD...",
    "TBBBBBBBBBBBBBBBBBBBBD..",
    "TBBBBBBBBBBBBBBBBBBBBBD.",
    "TBBBBBBBBBBBBBBBBBBBBBD.",
    ".DBBBBBBBBBBBBBBBBBBBSD.",
    "..DSBBBBBBBBBBBBBBBSSD..",
    "...DSSSSSSSSSSSSSSSSD...",
]


def drape_blanket(body):
    """Saddle blanket: sits in the dip between the humps and widens as it
    drapes down the flank; trimmed edges, hollow-diamond motif, shading on the
    lower/front side, tassels hanging off the hem."""
    g = [list(r) for r in body]
    spans = {2: (9, 10), 3: (8, 11), 4: (7, 12), 5: (6, 13), 6: (5, 14), 7: (5, 15), 8: (4, 15)}
    diamond = {(6, 9), (6, 10), (7, 8), (7, 11), (8, 9), (8, 10), (5, 9), (5, 10)}
    for r, (l, rt) in spans.items():
        for c in range(l, rt + 1):
            if c in (l, rt) or r == 2:
                ch = 'C'                                  # trim
            elif (r, c) in diamond:
                ch = 'Y'                                  # woven diamond
            elif r == 4:
                ch = 'Y' if c % 2 else 'R'                # stitched band
            elif c >= rt - 1 or r == 8:
                ch = 'r'                                  # shade on the curve
            else:
                ch = 'R'
            g[r][c] = ch
    for c in range(4, 16):                                # hem
        g[9][c] = 'C' if c % 2 == 0 else 'c'
    for c in range(4, 16, 2):                             # tassels
        g[10][c] = 'Y'
        if c % 4 == 0:
            g[11][c] = 'y'
    return ["".join(r) for r in g]


BODY = drape_blanket(BODY_PLAIN)
HEAD = [  # neck + head, drawn at (17, 0) when standing
    "............DD.....",
    "...........DDDDDD..",
    "..........DBBBBBBD.",
    ".........DBBBBEWBBD",
    ".........DBBBBEEBBBD",
    ".........DBBBBBBBNBD",
    "........DBBBDDDDDDD.",
    ".......DBBBD........",
    "......DBBBD.........",
    ".....DBBBD..........",
    "....DBBBBD..........",
    "...DBBBBD...........",
    "..DBBBBD............",
]
HEAD_SLEEP = [r.replace('EW', 'DD').replace('EE', 'BB') for r in HEAD]
HEADPART = [r[8:20].ljust(12, '.') for r in HEAD[:7]]          # the head alone (no neck), 12 x 7
HEADPART_SLEEP = [r[8:20].ljust(12, '.') for r in HEAD_SLEEP[:7]]


def draw_head(cv, base, top_left, sleep=False):
    """Whole head at top_left, joined to the body at base by a drawn neck
    (4 px thick, outlined where it meets the sky). Nothing is cropped."""
    (bx, by), (hx, hy) = base, top_left
    tx, ty = hx + 2, hy + 5                                    # where the neck enters the head
    neck = set()
    steps = max(abs(tx - bx), abs(ty - by)) * 2 + 1
    for i in range(steps + 1):
        t = i / steps
        cx, cy = bx + (tx - bx) * t, by + (ty - by) * t
        for dx in range(-2, 2):
            for dy in range(-2, 2):
                px, py = int(math.floor(cx + dx + 0.5)), int(math.floor(cy + dy + 0.5))
                if 0 <= px < W and 0 <= py < H and cv[py][px] == '.':
                    neck.add((px, py))
    for (px, py) in neck:
        cv[py][px] = 'B'
    for (px, py) in neck:                                      # outline only against the sky
        if any(not (0 <= px + ax < W and 0 <= py + ay < H) or cv[py + ay][px + ax] == '.'
               for ax, ay in ((1, 0), (-1, 0), (0, 1), (0, -1))):
            cv[py][px] = 'D'
    stamp(cv, HEADPART_SLEEP if sleep else HEADPART, hx, hy)


def blank():
    return [['.'] * W for _ in range(H)]


def stamp(cv, grid, ox, oy):
    for y, row in enumerate(grid):
        for x, ch in enumerate(row):
            px, py = ox + x, oy + y
            if ch != '.' and 0 <= px < W and 0 <= py < H:
                cv[py][px] = ch


def put(cv, x, y, ch):
    x, y = int(math.floor(x + 0.5)), int(math.floor(y + 0.5))
    if 0 <= x < W and 0 <= y < H:
        cv[y][x] = ch


def leg(cv, hip_x, hip_y, foot_x, foot_y, col, knee_fwd=1.5):
    """Two-segment leg (hip->knee->foot), 2px thick, with a hoof."""
    knee_y = (hip_y + foot_y) / 2
    knee_x = (hip_x + foot_x) / 2 + knee_fwd
    for (x0, y0, x1, y1) in ((hip_x, hip_y, knee_x, knee_y), (knee_x, knee_y, foot_x, foot_y)):
        steps = max(1, int(abs(y1 - y0) * 2))
        for i in range(steps + 1):
            t = i / steps
            x, y = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
            put(cv, x, y, col); put(cv, x + 1, y, col)
    for dx in (-0.5, 0.5, 1.5):
        put(cv, foot_x + dx, foot_y + 1, 'F')


# hips: (x) for back and front leg pairs; legs run from y=16 to feet y=26
BACK_HIP, FRONT_HIP, HIP_Y, FOOT_Y = 5, 17, 16, 26


def walk_frame(phase, body=None, head_low=False):
    body = body or BODY
    cv = blank()
    def foot(hip, ph):
        s = math.sin(ph)
        lift = max(0.0, math.cos(ph)) * 2.0        # lifted while swinging forward
        return hip + 3.0 * s, FOOT_Y - lift
    # camels pace: legs on the same side move together
    far, near = phase + math.pi, phase
    fx, fy = foot(BACK_HIP + 1, far);  leg(cv, BACK_HIP + 1, HIP_Y, fx, fy, 'K')
    fx, fy = foot(FRONT_HIP + 1, far); leg(cv, FRONT_HIP + 1, HIP_Y, fx, fy, 'K')
    bob = 1 if math.cos(2 * phase) > 0.3 else 0   # body dips mid-stride
    stamp(cv, body, 0, 5 + bob)
    if head_low:
        draw_head(cv, (20, 11 + bob), (28, 7 + bob))   # sniffing along, busy
    else:
        stamp(cv, HEAD, 17, 0 + bob)
    fx, fy = foot(BACK_HIP, near);  leg(cv, BACK_HIP, HIP_Y, fx, fy, 'M')
    fx, fy = foot(FRONT_HIP, near); leg(cv, FRONT_HIP, HIP_Y, fx, fy, 'M')
    return cv


def pose(n, body=None, blink=False, tap=False):
    body = body or BODY
    head = HEAD_SLEEP if blink else HEAD
    cv = blank()
    if n == 0:                       # standing still
        leg(cv, BACK_HIP + 1, HIP_Y, BACK_HIP + 1, FOOT_Y, 'K', 0.5)
        leg(cv, FRONT_HIP + 1, HIP_Y, FRONT_HIP + 1, FOOT_Y, 'K', 0.5)
        stamp(cv, body, 0, 5); stamp(cv, head, 17, 0)
        leg(cv, BACK_HIP, HIP_Y, BACK_HIP, FOOT_Y, 'M', 0.5)
        if tap:                      # impatient front hoof, lifted
            leg(cv, FRONT_HIP, HIP_Y, FRONT_HIP + 2, FOOT_Y - 3, 'M', 2.5)
        else:
            leg(cv, FRONT_HIP, HIP_Y, FRONT_HIP, FOOT_Y, 'M', 0.5)
    elif n == 1:                     # head lowers
        leg(cv, BACK_HIP + 1, HIP_Y, BACK_HIP + 1, FOOT_Y, 'K', 0.5)
        leg(cv, FRONT_HIP + 1, HIP_Y, FRONT_HIP + 1, FOOT_Y, 'K', 0.5)
        stamp(cv, body, 0, 5); draw_head(cv, (20, 11), (27, 3))
        leg(cv, BACK_HIP, HIP_Y, BACK_HIP, FOOT_Y, 'M', 0.5)
        leg(cv, FRONT_HIP, HIP_Y, FRONT_HIP, FOOT_Y, 'M', 0.5)
    elif n == 2:                     # front knees fold, front of body drops
        leg(cv, BACK_HIP + 1, HIP_Y + 3, BACK_HIP + 1, FOOT_Y, 'K', 2.5)
        stamp(cv, body, 0, 8); draw_head(cv, (20, 14), (28, 8))
        leg(cv, BACK_HIP, HIP_Y + 3, BACK_HIP, FOOT_Y, 'M', 2.5)
        # front legs kneeling: thigh down to the knee on the ground, shin folded back
        for (hx, col) in ((FRONT_HIP + 1, 'K'), (FRONT_HIP, 'M')):
            for y in range(HIP_Y + 3, FOOT_Y + 1):
                t = (y - HIP_Y - 3) / (FOOT_Y - HIP_Y - 3)
                put(cv, hx + 2 * t, y, col); put(cv, hx + 1 + 2 * t, y, col)
            for xx in range(hx - 5, hx + 3):
                put(cv, xx, FOOT_Y + 1, col)
            put(cv, hx - 6, FOOT_Y + 1, 'F')
    elif n in (3, 4):                # lying down (awake / asleep)
        stamp(cv, body, 0, 15)
        for x in range(3, 21):       # tucked legs peeking out
            put(cv, x, 27, 'K' if x % 7 else 'F')
        if n == 3: draw_head(cv, (19, 21), (27, 11))           # lying, head up
        else:      draw_head(cv, (19, 22), (28, 17), sleep=True)   # asleep, chin down
    return cv


BAG = ["uUUu", "UUUU", "UuuU", "uUUu"]   # saddle bag 4x4


def compact_frame(k):
    """Standing, head turned down to the back, a saddle bag bouncing onto the hump."""
    cv = pose(1)
    ys = [0, 2, 5, 6]                # high -> landing
    stamp(cv, BAG, 9, ys[k])
    return cv


PALM = [
    "......G....G....",
    "....GGgG..GgGG..",
    "..GGg..gGGg..gGG",
    ".Gg.....gGg....g",
    "G.....GGgOgGG...",
    "....GG.GOOG..GG.",
    "...G..G.PP.G...G",
    "..G....GPP......",
    "........PP......",
    "........Pp......",
    ".......PP.......",
    ".......Pp.......",
    ".......PP.......",
    "......PP........",
    "......Pp........",
    "......PP........",
    "......PP........",
    "......Pp........",
    "......PP........",
    ".......PP.......",
    ".......Pp.......",
    ".......PP.......",
    "......PPPP......",
    ".....PPPPPP.....",
]


def palm_frame(sway):
    cv = [['.'] * 16 for _ in range(28)]
    for y, row in enumerate(PALM):
        dx = sway if y < 7 else 0
        for x, ch in enumerate(row):
            if ch != '.' and 0 <= x + dx < 16:
                cv[y + 4][x + dx] = ch
    return cv


def downsample(cv):
    """2x2 -> 1 pixel for the baby camels (keeps eyes, thin legs and hooves)."""
    h, w = len(cv), len(cv[0])
    out = [['.'] * (w // 2) for _ in range(h // 2)]
    for y in range(h // 2):
        for x in range(w // 2):
            px = [cv[2*y+i][2*x+j] for i in (0, 1) for j in (0, 1)]
            solid = [p for p in px if p != '.']
            if 'E' in solid:
                out[y][x] = 'E'
            elif len(solid) >= 2:
                out[y][x] = max(set(solid), key=solid.count)
            elif solid and solid[0] in 'FKMD':
                out[y][x] = solid[0]
    return out


ESC = "\\e"


def cell(top, bot):
    """Transparent pixels become placeholders the renderer swaps for the sky:
    '!' = whole sky cell, '@' = sky bottom colour as bg, '+' = sky top colour as bg."""
    if top == '.' and bot == '.':
        return "!"
    if bot == '.':
        r, g, b = PAL[top]
        return f"{ESC}[38;2;{r};{g};{b}m@▀"
    if top == '.':
        r, g, b = PAL[bot]
        return f"{ESC}[38;2;{r};{g};{b}m+▄"
    (r, g, b), (r2, g2, b2) = PAL[top], PAL[bot]
    return f"{ESC}[38;2;{r};{g};{b};48;2;{r2};{g2};{b2}m▀"


def _rgb(c):
    return ";".join(map(str, PAL[c]))


def compressed_row(tops, bots):
    """Whole row with colour codes emitted only when they change.
    Placeholders ('!', '@', '+') leave the colour state unknown afterwards."""
    out, fg, bg = [], None, None
    for t, b in zip(tops, bots):
        if t == '.' and b == '.':
            if fg == 'SKY':
                out.append(':')          # still the sky colour: just another half block
            else:
                out.append('!'); fg = bg = 'SKY'
            continue
        elif b == '.':
            if fg != t: out.append(f"{ESC}[38;2;{_rgb(t)}m"); fg = t
            out.append('@▀'); bg = None
        elif t == '.':
            if fg != b: out.append(f"{ESC}[38;2;{_rgb(b)}m"); fg = b
            out.append('+▄'); bg = None
        else:
            codes = []
            if fg != t: codes.append(f"38;2;{_rgb(t)}")
            if bg != b: codes.append(f"48;2;{_rgb(b)}")
            if codes: out.append(f"{ESC}[" + ";".join(codes) + "m")
            fg, bg = t, b
            out.append('▀')
    return "".join(out)


def write_frame(name, cv):
    h, w = len(cv), len(cv[0])
    lines = [f"# frame {name}: {w} cols x {h // 2} rows", f"SW_{name}={w}; SH_{name}={h // 2}"]
    for r in range(h // 2):
        tops, bots = cv[2 * r], cv[2 * r + 1]
        cells = [cell(tops[x], bots[x]) for x in range(w)]
        lines.append(f"S_{name}_{r}=(" + " ".join(f"$'{c}'" for c in cells) + ")")
        lines.append(f"Z_{name}_{r}=$'{compressed_row(tops, bots)}'")
    with open(os.path.join(OUT, f"{name}.sh"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def write_ground(n=200):
    """Sand cells in 3 light levels: 0 day, 1 dawn/dusk, 2 night."""
    def rgb(c, k, tint):
        return ";".join(str(max(0, min(255, int(v * k + t)))) for v, t in zip(c, tint))
    sand, sand2, dark, prt = (228, 192, 132), (214, 175, 112), (196, 156, 96), (170, 128, 78)
    levels = [(1.0, (0, 0, 0)), (0.78, (10, -5, -10)), (0.42, (0, 4, 22))]
    out = []
    for lv, (k, tint) in enumerate(levels):
        plain, prints = [], []
        for x in range(n):
            h = (x * 2654435761) % 97
            top = sand2 if h < 18 else sand
            bot = dark if h % 5 == 0 else sand2
            plain.append(f"{ESC}[38;2;{rgb(top,k,tint)};48;2;{rgb(bot,k,tint)}m▀")
            ptop = prt if x % 6 in (1, 2) else top
            prints.append(f"{ESC}[38;2;{rgb(ptop,k,tint)};48;2;{rgb(bot,k,tint)}m▀")
        out.append(f"G_PLAIN_{lv}=(" + " ".join(f"$'{c}'" for c in plain) + ")")
        out.append(f"G_PRINT_{lv}=(" + " ".join(f"$'{c}'" for c in prints) + ")")
    with open(os.path.join(OUT, "ground.sh"), "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")


def preview(cv):
    return "\n".join("".join(r) for r in cv)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for i in range(8):
        ph = 2 * math.pi * i / 8
        write_frame(f"W{i}", walk_frame(ph))                  # walking
        write_frame(f"H{i}", walk_frame(ph, head_low=True))   # walking, busy with a tool
    for n in range(5):
        write_frame(f"P{n}", pose(n))                         # stand -> sleep sequence
    write_frame("PB", pose(0, blink=True))                    # standing blink
    write_frame("PT", pose(0, tap=True))                      # hoof tap
    for k in range(4):
        write_frame(f"K{k}", compact_frame(k))                # packing saddle bags
    for i in range(4):                                        # baby camels (no blanket)
        write_frame(f"B{i}", downsample(walk_frame(2 * math.pi * i / 4, body=BODY_PLAIN)))
    write_frame("BS", downsample(pose(0, body=BODY_PLAIN)))
    write_frame("BL", downsample(pose(4, body=BODY_PLAIN)))
    for i in range(24):                                       # 30 fps: 3 steps per column
        ph = 2 * math.pi * i / 24
        write_frame(f"WW{i}", walk_frame(ph))
        write_frame(f"HH{i}", walk_frame(ph, head_low=True))
    for i in range(12):
        write_frame(f"BB{i}", downsample(walk_frame(2 * math.pi * i / 12, body=BODY_PLAIN)))
    write_frame("PALM0", palm_frame(0))
    write_frame("PALM1", palm_frame(1))
    if "--preview" in sys.argv:
        for nm, cv in (("baby walk", downsample(walk_frame(0, body=BODY_PLAIN))), ("baby lie", downsample(pose(4, body=BODY_PLAIN))), ("K1", compact_frame(1)), ("PT", pose(0, tap=True))):
            print("---", nm); print(preview(cv))

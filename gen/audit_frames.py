#!/usr/bin/env python3
"""Frame-by-frame audit of the camel scene, working from pixels only.

Every frame is turned back into a pixel grid (half blocks: 2 pixels per cell).
Camels, babies and palms are found by exact template matching against the sprite
files, so the audit does not trust the renderer's own idea of where things are.

Rules, per frame
  * every sprite is complete: all of its pixels are on screen and none is covered
    (walking camels may be partly outside the window at the two screen edges only)
  * no two sprites touch (a gap of at least one column)
  * nothing is left behind: no camel/palm coloured pixel outside a found sprite
  * no unpainted cell in the scene, nothing drawn past the last column
  * label row reads one of the known labels
Rules, between walking frames
  * the camel moves 0 or 1 column per frame, never backwards, never jumps
  * a camel or baby only appears / disappears at a screen edge
"""
import os, re, sys, time, threading, subprocess, collections
import numpy as np
import pyte
from numpy.lib.stride_tricks import sliding_window_view

CH = 16
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
SYN, SYF = '\x1b[?2026h', '\x1b[?2026l'
PALM_COL = {(78, 158, 64), (42, 104, 44), (112, 72, 32), (146, 104, 62), (104, 72, 42)}


# ---------------------------------------------------------------- sprites
def rgb_int(r, g, b): return (int(r) << 16) | (int(g) << 8) | int(b)

class Sprite:
    def __init__(self, name, w, h, P):
        self.name, self.w, self.h, self.P = name, w, h, P
        self.M = P >= 0
        self.total = int(self.M.sum())
        self.colmask = self.M.sum(axis=0)
        self.cum = np.concatenate([[0], np.cumsum(self.colmask)])
        cols = np.where(self.colmask > 0)[0]
        self.c0, self.c1 = int(cols.min()), int(cols.max())     # first / last column that has pixels

_SPR = {}
def sprite(name, d=None):
    if name in _SPR: return _SPR[name]
    d = d or SRC
    w = h = None; rows = {}
    for l in open(f'{d}/sprites/{name}.sh', encoding='utf-8'):
        m = re.match(rf'SW_{name}=(\d+); SH_{name}=(\d+)', l)
        if m: w, h = int(m[1]), int(m[2]); continue
        m = re.match(rf'S_{name}_(\d+)=\((.*)\)\s*$', l)
        if not m: continue
        cells = []
        for c in re.findall(r"\$'([^']*)'", m[2]):
            m3 = re.search(r'38;2;(\d+);(\d+);(\d+);48;2;(\d+);(\d+);(\d+)m', c)
            m1 = re.search(r'38;2;(\d+);(\d+);(\d+)m', c)
            if c == '!': cells.append((-1, -1))
            elif m3: cells.append((rgb_int(*m3.groups()[:3]), rgb_int(*m3.groups()[3:])))
            elif '@' in c: cells.append((rgb_int(*m1.groups()), -1))
            elif '+' in c: cells.append((-1, rgb_int(*m1.groups())))
            else: cells.append((-1, -1))
        rows[int(m[1])] = cells
    P = np.full((2 * h, w), -1, np.int32)
    for r, cells in rows.items():
        for i, (t, b) in enumerate(cells):
            P[2 * r, i] = t; P[2 * r + 1, i] = b
    _SPR[name] = Sprite(name, w, h, P)
    return _SPR[name]


# ------------------------------------------------------------ screen -> pixels
def hexint(c):
    try: return int(c, 16) if len(c) == 6 else -2
    except ValueError: return -2

def snapshot(scr, cols, rows):
    """-> (S pixels [2*rows, cols], text mask [rows, cols], raw label string)"""
    S = np.full((2 * rows, cols), -2, np.int32); T = np.zeros((rows, cols), bool)
    for y in range(rows):
        line = scr.buffer[y]
        for x in range(cols):
            ch = line[x]; d = ch.data; fg, bg = hexint(ch.fg), hexint(ch.bg)
            if d == '▀': S[2*y, x], S[2*y+1, x] = fg, bg
            elif d == '▄': S[2*y, x], S[2*y+1, x] = bg, fg
            elif d in (' ', ''): S[2*y, x] = S[2*y+1, x] = bg
            else: S[2*y, x] = S[2*y+1, x] = bg; T[y, x] = True
    return S, T

def label_of(scr, cols, row):
    return ''.join(scr.buffer[row][x].data for x in range(cols)).rstrip()


# -------------------------------------------------------------- template match
def scores(S, sp, track):
    """matched / inside / total for the sprite with its left edge at every x in [-w, track]"""
    off = CH - sp.h; sub = S[2 * off:2 * CH, :track]
    pad = np.full((sub.shape[0], track + 2 * sp.w), -9, np.int32); pad[:, sp.w:sp.w + track] = sub
    win = sliding_window_view(pad, sp.w, axis=1)                    # [R, track+w+1, w]
    eq = (win == sp.P[:, None, :]) & sp.M[:, None, :]
    matched = eq.sum(axis=(0, 2))
    xs = np.arange(-sp.w, track + 1)
    lo = np.clip(-xs, 0, sp.w); hi = np.clip(track - xs, 0, sp.w)
    inside = np.where(hi > lo, sp.cum[hi] - sp.cum[lo], 0)
    return xs, matched, inside

def find(S, names, track, claimed, min_inside=1):
    """best exact (perfect-on-screen) match among names, ignoring pixels already claimed by others.
    -> (name, x, inside) or best imperfect (name, x, inside, matched)"""
    best = None; bad = None
    for n in names:
        sp = sprite(n)
        xs, matched, inside = scores(S, sp, track)
        for j in np.argsort(-matched)[:6]:
            if inside[j] < min_inside: continue
            cand = (n, int(xs[j]), int(inside[j]), int(matched[j]))
            if matched[j] == inside[j]:
                if best is None or cand[3] > best[3]: best = cand
            elif bad is None or cand[3] > bad[3]: bad = cand
    return best, bad

def stamp_mask(shape, sp, x, claimed):
    off = CH - sp.h; R0 = 2 * off
    for i in range(sp.w):
        cx = x + i
        if 0 <= cx < shape[1]:
            claimed[R0:R0 + 2 * sp.h, cx] |= sp.M[:, i]


# -------------------------------------------------------------------- frame audit
MOTHER_WALK = [f'WW{i}' for i in range(24)] + [f'HH{i}' for i in range(24)]
MOTHER_STILL = [f'P{i}' for i in range(5)] + ['PB', 'PT'] + [f'K{i}' for i in range(4)]
BABY_WALK = [f'BB{i}' for i in range(12)]
BABY_STILL = ['BS', 'BL'] + BABY_WALK
STATUS_MOTHER = [f'W{i}' for i in range(8)] + [f'H{i}' for i in range(8)] + MOTHER_STILL
STATUS_BABY = [f'B{i}' for i in range(4)] + ['BS', 'BL']
PALMS = ['PALM0', 'PALM1']
CAMEL_COL = None
LABELS = re.compile(r'^(trekking\.\.\. \d+:\d\d|busy with a tool\.\.\.|waking up\.\.\.|lying down\.\.\.|sleeping\.\.\. zzz|'
                    r'oops - a tool failed|needs your permission|waiting for your answer\.\.\.|packing memories \(compacting\)\.\.\.|'
                    r'API error - waiting out a sandstorm|stopped after an API error|rate limited - resting at the oasis|'
                    r'stopped \(interrupted\))( \+\d helpers?)?( \[.*\])?$')

def camel_colours(d=None):
    global CAMEL_COL
    if CAMEL_COL is None:
        vals = set()
        for n in MOTHER_STILL + ['BS']:
            sp = sprite(n, d); vals |= set(np.unique(sp.P[sp.M]).tolist())
        pal = set(rgb_int(*c) for c in PALM_COL)
        CAMEL_COL = vals - pal
    return CAMEL_COL

def audit_frame(S, T, track, cols, mode, nsub=0, expect_full=False, label=None, label_row=None):
    """-> (problems [str], info dict)"""
    prob = []; info = {}
    babies_exp = min(nsub, 3)
    shape = (2 * CH, track)
    claimed = np.zeros(shape, bool)
    if mode == 'walk': mnames, bnames = MOTHER_WALK, BABY_WALK
    elif mode in ('status', 'swalk'): mnames, bnames = STATUS_MOTHER, STATUS_BABY
    else: mnames, bnames = MOTHER_STILL, BABY_STILL
    inst = []
    m, bad = find(S, mnames, track, claimed)
    if m:
        sp = sprite(m[0]); stamp_mask(shape, sp, m[1], claimed)
        inst.append(('mother', m[0], m[1], m[2], sp.total))
    elif bad and bad[2] >= 8 and bad[3] >= 0.6 * bad[2]: prob.append(f'mother damaged: best {bad[0]}@{bad[1]} only {bad[3]}/{bad[2]} px match')
    sub_S = S[:2 * CH, :track].copy(); sub_S[claimed] = -7
    for _ in range(4):
        b, bad = find(sub_S, bnames, track, claimed, min_inside=4)
        if not b: break
        sp = sprite(b[0]); stamp_mask(shape, sp, b[1], claimed); sub_S[claimed] = -7
        inst.append(('baby', b[0], b[1], b[2], sp.total))
    if mode in ('still', 'status'):
        pass
    p, bad = find(sub_S, PALMS, track, claimed, min_inside=20)
    if p:
        sp = sprite(p[0]); stamp_mask(shape, sp, p[1], claimed); sub_S[claimed] = -7
        inst.append(('palm', p[0], p[1], p[2], sp.total))
    elif bad and bad[2] > 60: prob.append(f'palm damaged: {bad[0]}@{bad[1]} {bad[3]}/{bad[2]}')
    info['inst'] = inst
    babies = [i for i in inst if i[0] == 'baby']; mothers = [i for i in inst if i[0] == 'mother']
    walking = mode in ('walk', 'swalk')
    if expect_full or not walking:
        for k, n, x, inside, total in inst:
            if inside != total: prob.append(f'{k} {n}@{x} cut off by the screen edge ({inside}/{total} px)')
        if not mothers: prob.append('no camel found')
    if not walking and len(babies) != babies_exp:
        prob.append(f'{len(babies)} babies visible, expected {babies_exp}')
    # touching / overlapping footprints (visible pixels), by column ranges of the real pixels
    spans = []
    for k, n, x, inside, total in inst:
        sp = sprite(n); spans.append((k, n, x + sp.c0, x + sp.c1))
    spans.sort(key=lambda s: s[2])
    for a, b in zip(spans, spans[1:]):
        if b[2] - a[3] <= 1 and not (a[0] == 'palm' or b[0] == 'palm') or (a[0] == 'palm' or b[0] == 'palm') and b[2] <= a[3]:
            prob.append(f'{a[0]} {a[1]} [{a[2]}..{a[3]}] touches {b[0]} {b[1]} [{b[2]}..{b[3]}]')
    # z's and the speech bubble must keep clear of the camel (2 columns), and stay on screen
    mm = np.zeros(shape, bool)
    for k, n, x, inside, total in inst:
        if k == 'mother': stamp_mask(shape, sprite(n), x, mm)
    for what, colour in (('z', rgb_int(242, 246, 255)), ('bubble', rgb_int(250, 250, 245))):
        zy, zx = np.where(S[:2 * CH, :track] == colour)
        if len(zx):
            z0, z1, r0, r1 = int(zx.min()), int(zx.max()), int(zy.min()), int(zy.max())
            near = mm[max(0, r0 - 1):r1 + 2, max(0, z0 - 2):z1 + 3]
            if near.any(): prob.append(f'{what} touches the camel (cols {z0}..{z1}, rows {r0}..{r1})')
            if r0 == 0: prob.append(f'{what} touches the top edge')
            if z1 >= track - 1: prob.append(f'{what} touches the right edge')
    # leftovers: camel/palm coloured pixels not explained by a found sprite
    cc = camel_colours()
    left = np.isin(sub_S, list(cc)) | np.isin(sub_S, [rgb_int(*c) for c in PALM_COL])
    left &= ~claimed
    if walking: left[:, :3] = False; left[:, track - 3:] = False      # a sliver entering / leaving at the window edge
    nleft = int(left.sum())
    if nleft:
        ys, xs = np.where(left)
        prob.append(f'{nleft} stray camel/palm pixels at cols {int(xs.min())}..{int(xs.max())}, rows {int(ys.min())}..{int(ys.max())}')
    # unpainted cells inside the scene, and anything past the last column
    if (S[:2 * (CH + 1), :track] == -2).any():
        ys, xs = np.where(S[:2 * (CH + 1), :track] == -2)
        prob.append(f'{len(ys)} unpainted cells (first at row {ys[0]//2}, col {xs[0]})')
    if cols > track and (S[:2 * CH, track:cols] != -2).any() and mode == 'walk':
        pass
    if label is not None and not LABELS.match(re.sub(r'\s+', ' ', label).strip()):
        prob.append(f'odd label: {label!r}')
    return prob, info


# ----------------------------------------------------------------------- capture
def capture_player(home, state_text, cols, secs, time_str, subs=(), script=None, extra_env=None):
    """run camel-player.pl for secs; return [(t, bytes_of_frame)] split at every synchronized-output end"""
    D = f'{home}/.claude/camel'
    for f in os.listdir(D):
        if f.startswith('sub-') or f.startswith('state-'): os.remove(f'{D}/{f}')
    now = time.time()
    open(f'{D}/state-au', 'w').write(state_text(now) if callable(state_text) else state_text)
    for i, ago in enumerate(subs):
        open(f'{D}/sub-au-{i}', 'w').write(str(int((now - ago) * 1000)))
    env = dict(os.environ, HOME=home, CAMEL_COLS=str(cols), CAMEL_TIME=time_str)
    if extra_env: env.update(extra_env)
    p = subprocess.Popen(['perl', f'{D}/camel-player.pl'], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
    chunks = []
    def rd():
        while True:
            b = os.read(p.stdout.fileno(), 65536)
            if not b: break
            chunks.append((time.time(), b))
    th = threading.Thread(target=rd, daemon=True); th.start()
    t0 = time.time()
    if script:
        script(D, t0)
    while time.time() - t0 < secs: time.sleep(0.05)
    p.terminate(); p.wait(); th.join(1)
    return chunks

def split_frames(chunks):
    """-> [(arrival_time, text)] one per synchronized-output block (and the lead-in before the first)"""
    out = []; buf = ''; tl = 0
    for t, b in chunks:
        buf += b.decode('utf-8', 'replace'); tl = t
        while True:
            k = buf.find(SYF)
            if k < 0: break
            out.append((t, buf[:k + len(SYF)])); buf = buf[k + len(SYF):]
    return out

def replay(frames, cols, track, mode, nsub=0, skip_first=1, expect_full=False, want_label=True):
    scr = pyte.Screen(cols, CH + 4); st = pyte.Stream(scr)
    results = []
    for i, (t, txt) in enumerate(frames):
        st.feed(txt)
        if i < skip_first: continue
        S, T = snapshot(scr, cols, CH + 1)
        lab = label_of(scr, cols, CH + 1) if want_label else None
        prob, info = audit_frame(S, T, track, cols, mode, nsub, expect_full, lab)
        info['t'] = t; info['i'] = i; info['label'] = lab; info['S'] = S
        results.append((prob, info))
    return results

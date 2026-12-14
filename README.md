# HD camel for Claude Code

A pixel-art camel that shows what Claude Code is doing, under a sky that follows
your real clock (dawn, day, sunset, stars, sun and moon).

| What Claude is doing | What the camel does |
|---|---|
| working | walks left to right, leaving hoof prints |
| running a tool | walks head-down, kicking up dust |
| a tool failed | stumbles |
| needs your permission | stops, looks at you, "?" bubble, blinks |
| asking you a question | taps a hoof, "..." bubble |
| helper agents running | a baby camel walks in from the left and follows (one per helper, up to 3) |
| compacting memory | repacks its saddle bags |
| API error | hunkers down in a sandstorm |
| rate limited | rests at a palm-tree oasis |
| you pressed Esc | stops and sits down |
| finished | lowers its head, kneels, lies down, sleeps (zZz) |

## Install (Git Bash on Windows, macOS, Linux)
    unzip camel-statusline.zip && cd camel && bash install.sh
Restart `claude`. The installer backs up settings.json, keeps your own hooks and
replaces any older camel hooks. To see every state in about a minute:
    bash ~/.claude/camel/camel-demo.sh

## Two ways to watch
1. **Status line**: under Claude's prompt (18 rows tall), redrawn by Claude Code once
   a second. It leaves 6 columns spare so Claude Code never wraps it.
2. **Smooth version** (30 fps while walking): in a second terminal tab or split pane run
       bash ~/.claude/camel/camel-watch.sh
   (Windows Terminal: Alt+Shift+- splits the pane.) Ctrl+C to quit; your screen is restored.

The smooth version draws on its own screen with line wrap off and absolute cursor
positions, so rows can't break or scroll even if the window size is misread, and
every frame is sent as one synchronized update (no tearing, in terminals that
support it: Windows Terminal, mintty, iTerm2, kitty, WezTerm...). Each lap starts
with a full redraw, so no camel is ever left behind at the edge.

## Performance, measured
Linux test machine, nanosecond process accounting, each next to a floor process
measured at the same moment (perl doing nothing but waking 30 times a second).
100% = one CPU core.

| Smooth version | camel | floor |
|---|---|---|
| walking, day (30 fps) | 0.27% | 0.14-0.17% |
| walking, night, twinkling stars (30 fps) | 0.35% | 0.16-0.18% |
| sleeping (z's move 10x/s) | 0.24% | 0.15-0.17% |
| needs permission / asking | about 0.035% | |
| deep sleep (after 10 min) | about 0.04% | |

While a new baby walks in (a few seconds) frames are drawn live, which costs more.
Each walking frame is composited once per sky (the sky is rebuilt every 10
minutes) and then replayed; frames send only the rows that changed. The first
lap after a sky change costs more while it builds the frames.

The status line costs about 0.9 ms of CPU per redraw, against 0.6 ms for bash
just starting. Claude Code starts it once a second.

Not measured: the CPU your terminal app spends drawing. Windows starts processes
much more slowly than Linux, so the status line costs several times more there:
set `"refreshInterval": 2` (or more) to halve it.

Without perl the smooth version falls back to `camel-watch-bash.sh` (10 fps,
about 3-5% of a core while walking).

## Tweaks
- Speed: `SPEED` in camel-lib.sh's camel_scene (10 columns/s smooth, 3 status line) and in camel-player.pl.
- Sky colours and sunrise/sunset times: `KF_M` / `KF_T` / `KF_H` in camel-lib.sh.
- Art: edit `gen/make_sprites.py`, run `python3 gen/make_sprites.py sprites`, then install.sh again.
- Measure on your own Linux/macOS box: `gen/measure.sh working 25 10:00 40`.

## Notes
- Needs a 24-bit colour terminal: Windows Terminal, Git Bash's mintty, iTerm2,
  most Linux terminals. The old classic cmd.exe window may show wrong colours.
- Preview another time of day: `CAMEL_TIME=18:40 bash ~/.claude/camel/camel-watch.sh`

## Install / uninstall
Install:   unzip, open a terminal in the folder, run `bash install.sh`, then restart Claude Code.
Smooth 30 fps version: in a second terminal pane run `bash ~/.claude/camel/camel-watch.sh`.
Uninstall: run `bash uninstall.sh` from the same folder, then restart Claude Code.

# Beasts and Bumpkins — Modern Windows Patch

> An unofficial community patch that makes the 1997 real-time strategy game **Beasts and Bumpkins** run beautifully on Windows 10 and 11.

<!-- Badge placeholders — update once the repo and release pipeline exist -->
![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform: Windows 10/11](https://img.shields.io/badge/platform-Windows%2010%20%2F%2011-0078D6)
![Architecture: x86 (32-bit)](https://img.shields.io/badge/arch-x86%20(32--bit)-lightgrey)
<!-- ![Release](https://img.shields.io/github/v/release/<owner>/<repo>) -->

<!-- Screenshot placeholder — replace with a real in-game screenshot -->
<p align="center">
  <img src="docs/screenshot.png" alt="Beasts and Bumpkins running fullscreen on Windows 11" width="720">
  <br>
  <em>(screenshot placeholder)</em>
</p>

---

## What this is

This is a **clean patcher** for *Beasts and Bumpkins* (Worldweaver Productions, published by EA, 1997).

It contains **only**:

- the patch authors' own code (launcher, music proxy, patching tool),
- the open-source [cnc-ddraw](https://github.com/FunkyFr3sh/cnc-ddraw) library, and
- a small **binary diff** describing the authors' changes to the game executable.

It ships **no copyrighted EA assets** — no game code, no art, no soundtrack. You must **own and have installed an original copy of the game**. The patch applies its changes to *your* executable and runtime files; it is useless on its own.

---

## Features

| Feature | Description |
| --- | --- |
| Runs on modern Windows | Reliable startup and play on Windows 10 / 11. |
| Fullscreen upscaling | Native 640×480 upscaled to any monitor via **cnc-ddraw v7.1** (open source, by FunkyFr3sh). |
| Selectable upscale filters | Smooth (bilinear), Sharp (nearest), **xBRZ** HD-look, Lanczos, Jinc2. |
| CD-less music | A custom `winmm.dll` streams the soundtrack as OGG from a `Music\` folder — no CD in the drive required. |
| Engine bug fixes | Selection-portrait position fix, thought-cloud position/trail fix, and a hi-res object-culling fix (units/buildings near the bottom edge no longer disappear above 640×480). |
| GUI launcher | Pick aspect ratio (4:3, 16:10, 16:9, 21:9, 32:9), render resolution, upscale filter, windowed mode, integer scaling, and the toggles below. |
| Optional toggles | Disable EA-logo + intro splash videos, disable music, enable developer mode. |
| Developer mode | In-game `q` shows an Objects/FPS overlay, plus map/script editor and cheats. |

> **xBRZ note:** xBRZ smoothing only takes effect when the chosen *game render resolution* is **lower** than your monitor resolution (cnc-ddraw has to upscale for the filter to do anything).

---

## Requirements

- An **installed, original copy** of *Beasts and Bumpkins*. The patch needs your own `BEASTS.EXE` as the base for its binary diff.
- **Windows 10 or 11, 64-bit.**
- The game and all patch components are 32-bit x86; they run on 64-bit Windows without extra steps.

---

## Installation / Usage

1. Download the latest **GitHub Release** ZIP. It contains exactly two items:
   - `BeastsLauncher.exe`
   - a `data\` folder (runtime files: cnc-ddraw, the music DLL, the binary diff, the GUI launcher, default configs)
2. Extract the ZIP anywhere you like.
3. Run **`BeastsLauncher.exe`**.
4. When prompted, **point the launcher at your game install** (the folder containing `BEASTS.EXE`).
5. On first run the launcher will:
   - back up your original `BEASTS.EXE`,
   - apply the binary diff to produce the patched executable,
   - copy the runtime files into the game folder,
   - configure the registry,
   - launch the game.
6. Pick your aspect ratio / resolution / filter and play.

---

## Music (optional)

The patch ships **only the playback DLL**, never the soundtrack itself (the music is EA's copyright).

To enable music, rip the audio tracks from **your own game CD** and place them in a `Music\` folder inside your game install, named:

```
Music\Track02.ogg
Music\Track03.ogg
Music\Track04.ogg
Music\Track05.ogg
Music\Track06.ogg
Music\Track07.ogg
Music\Track08.ogg
```

The custom `winmm.dll` then streams these OGG files in place of the original CD audio, so music plays with no disc in the drive. Music can also be toggled off entirely in the launcher.

(Track numbering starts at `Track02` because, as on the original disc, track 1 is the data track — the music tracks are 2–8.)

---

## Building from source

The C components build with **mingw-w64 (i686)**. See **[docs/BUILDING.md](docs/BUILDING.md)** for prerequisites, build commands, and how the release ZIP is assembled.

Source layout:

```
src/launcher/   native EXE launcher (C) + GUI launcher (PowerShell WinForms)
src/winmm/      player.c, stb_vorbis.c, winmm.def  — the OGG music proxy DLL
src/patcher/    make_patch.py (build-time diff generator) + Apply-BinaryPatch.ps1
```

Compiled binaries are published under **GitHub Releases**, not committed to the tree.

---

## How it works

For the technical details — the version chain (original EXE → binary diff → patched EXE), why the binary-diff approach is legally clean, the cnc-ddraw upscaling model, the CD-less music mechanism, and the full list of EXE fixes — see **[docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md)**.

---

## Legal / Disclaimer

This is an **unofficial fan patch**. It is **not affiliated with, authorized, or endorsed by Electronic Arts or Worldweaver Productions**.

- *Beasts and Bumpkins*, its code, art, music, and trademarks are the property of **EA / Worldweaver Productions**. This project distributes **none** of those assets.
- The patch uses a **binary diff**: it ships only the *delta* of the authors' own changes. The base for that diff is **your own legally owned executable** — which is exactly why you must own and install the game.
- Third-party components retain their own licenses (see **[THIRD-PARTY.md](THIRD-PARTY.md)**).
- The patch authors' own code is released under the **MIT License** (see **[LICENSE](LICENSE)**).

Use at your own risk. Always keep the launcher's automatic backup of your original `BEASTS.EXE`.

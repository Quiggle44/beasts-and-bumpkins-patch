# Beasts and Bumpkins — Modern Linux & Windows Patch

> An unofficial community patch that makes the 1997 real-time strategy game **Beasts and Bumpkins** run beautifully on Windows 10 and 11 — and on Linux with Wine.
>
> This is a fork of [RaZLeN/beasts-and-bumpkins-patch](https://github.com/RaZLeN/beasts-and-bumpkins-patch) that adds **support for every language version of the game** (English, German, French, Italian, Spanish) and a **Linux launcher** (Wine). See [CHANGELOG.md](CHANGELOG.md).

<!-- Badge placeholders — update once the repo and release pipeline exist -->
![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform: Windows 10/11](https://img.shields.io/badge/platform-Windows%2010%20%2F%2011-0078D6)
![Platform: Linux (Wine)](https://img.shields.io/badge/platform-Linux%20(Wine)-FCC624)
![Architecture: x86 (32-bit)](https://img.shields.io/badge/arch-x86%20(32--bit)-lightgrey)
<!-- ![Release](https://img.shields.io/github/v/release/<owner>/<repo>) -->

<p align="center">
  <img src="docs/Launcher.png" alt="Beasts and Bumpkins patch launcher" width="480">
  <br>
  <em>The patch launcher — pick game language, aspect ratio, render resolution, upscale filter and options, then Play.</em>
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
| Linux (Wine) | A Python launcher with the same window and options runs the game through Wine — see [Linux](#linux-wine). |
| All game languages | English, German, French, Italian and Spanish game data are detected automatically; several languages can be installed side by side and switched from the launcher. |
| GUI launcher | Pick game language, aspect ratio (4:3, 16:10, 16:9, 21:9, 32:9), render resolution, upscale filter, windowed mode, integer scaling, and the toggles below. |
| Optional toggles | Disable EA-logo + intro splash videos, disable music, enable developer mode. |
| Developer mode | In-game `q` shows an Objects/FPS overlay, plus map/script editor and cheats. |

> **xBRZ note:** xBRZ smoothing only takes effect when the chosen *game render resolution* is **lower** than your monitor resolution (cnc-ddraw has to upscale for the filter to do anything).

---

## Requirements

- An **installed, original copy** of *Beasts and Bumpkins*. The patch needs your own `BEASTS.EXE` as the base for its binary diff.
- **Windows 10 or 11, 64-bit** — or **Linux with Wine** (see [Linux](#linux-wine)).
- The game and all patch components are 32-bit x86; they run on 64-bit Windows without extra steps.

### Game files needed in the game folder

The patched game no longer reads anything from the CD: the launcher points the game at its own folder for **all** of its data. A *minimal* install from the CD leaves the videos and some `.BOX` archives on the disc, so **copy every `.BOX` and `.VID` file from the root of the CD into the game folder** (next to `BEASTS.EXE`). If one is missing, the game may stop or stay on a black screen when it needs that file (for example a mission video).

| Files | What they are | Needed |
| --- | --- | --- |
| `BEASTS.EXE` | the game (patched by the launcher) | yes |
| `MISC.BOX`, `MISSIONS.BOX`, `VIDEO.BOX` | menu texts (all languages), missions, video index | yes |
| `SPEECHn.BOX` + `MISTEXTn.BOX` | voices and mission texts of your language (`n` = 0 English, 1 German, 2 French, 3 Italian, 4 Spanish — see [Game languages](#game-languages)) | yes, at least one pair |
| `EALOGO.VID`, `INTRO.VID` (`INTROF.VID` for French) | intro videos | yes, unless *Disable intro videos* is ticked |
| `M3.VID` … `M29.VID` (13 files), `MAP1.VID` … `MAP30.VID` | mission and map videos shown between missions | yes |
| `OUTRO.VID`, `CREDITS.VID` | ending and credits | yes |
| `BBRBANK.FAT`, `BBSPRAUT.FAT`, `BBSUMMER.FAT`, `BBWINTER.FAT` | graphics banks (one per season) | yes |
| `MIX.DAT`, `REFLECT.DAT`, `DARKNESS.LUD`, `QMIXER95.DLL` | data tables and the sound mixer | yes |
| `SETUP.EXE`, `AUTORUN.*`, `DSETUP*.DLL`, `LEGAL.TXT` | CD installer and DirectX 5 setup | no |

The simplest way: copy **the whole root of the CD** into one folder, then point the launcher at it. The patch itself contains none of these files — you need your own copy of the game.

---

## Installation / Usage

1. Make sure your game folder holds all the game files listed above (`.BOX`, `.VID`, …).
2. Download the latest **GitHub Release** ZIP. It contains:
   - `BeastsLauncher.exe` (Windows) and `BeastsLauncher.sh` (Linux, see below)
   - a `data\` folder (runtime files: cnc-ddraw, the music DLL, the binary diff, the launchers)
3. Extract the ZIP anywhere you like — for example into the game folder itself.
4. Run **`BeastsLauncher.exe`**.
5. When prompted, **point the launcher at your game install** (the folder containing `BEASTS.EXE`).
6. On first run the launcher will:
   - back up your original `BEASTS.EXE`,
   - apply the binary diff to produce the patched executable,
   - copy the runtime files into the game folder,
   - configure the registry,
   - launch the game.
7. Pick your game language / aspect ratio / resolution / filter and play.

---

## Linux (Wine)

The release ZIP also contains `BeastsLauncher.sh`, a Linux launcher with the same window, options and multilingual support. It patches your game exactly like the Windows launcher, then starts it with **Wine**, using the patch's `ddraw.dll` (cnc-ddraw) and `winmm.dll` (music) through Wine DLL overrides.

<p align="center">
  <img src="docs/launcher-linux.png" alt="Linux launcher" width="400">
</p>

**Requirements:** Wine (8 or newer recommended; 32-bit/WoW64 support), Python 3 and Tkinter:

| Distribution | Command |
| --- | --- |
| Debian / Ubuntu / Mint | `sudo apt install wine python3-tk` |
| Fedora | `sudo dnf install wine python3-tkinter` |
| Arch / Manjaro | `sudo pacman -S wine tk` |

**Install and play:**

1. Copy the game from your CD into a folder, with all the [game files](#game-files-needed-in-the-game-folder) (every `.BOX` and `.VID`) — inside a Wine prefix (for example `~/.wine/drive_c/Beasts and Bumpkins`) or anywhere in your home folder. Installing it with the original `SETUP.EXE` under Wine also works.
2. Extract the release ZIP anywhere.
3. Run `sh BeastsLauncher.sh` (or `chmod +x BeastsLauncher.sh` once, then double-click / `./BeastsLauncher.sh`).
4. If the game is not found automatically, select its `BEASTS.EXE`.
5. Pick your options and press **Play**.

Notes:

- **Game folder shared with Windows** (dual boot, or a copied Windows install): supported. Extract the release into the game folder; each launcher keeps its own game-folder setting, and each one puts back the `winmm_orig.dll` its system needs (Wine's on Linux, Windows' on Windows).
- **Wine prefix:** taken from the game folder when it lies inside a prefix (`…/drive_c/…`), otherwise `$WINEPREFIX` or `~/.wine`. The **Prefix…** button changes it.
- **Another Wine** (Wine-GE, a Lutris runner…): set `WINE=/path/to/bin/wine` before starting the launcher.
- **Shortcut / Steam / Lutris:** `BeastsLauncher.sh --play` starts the game directly with the saved settings, without the window.
- **Music** works like on Windows (`Music/Track02.ogg` … `Track08.ogg` in the game folder). The music player is paired with Wine's own `winmm.dll`, copied as `winmm_orig.dll`.
- **Intro videos are skipped by default on Linux.** In testing under Wine the game's own video player stalled on a black screen (the game itself ran fine). Untick *Disable intro videos* to try them; if the screen stays black at startup, tick it again. Mission briefing videos may be affected the same way — reports welcome.
- **Sound device required:** the game's sound mixer crashes at startup when Wine has no audio output at all. Any normal desktop (PulseAudio / PipeWire) is fine.
- **Troubleshooting:** Wine's output of the last launch is saved in `data/bb_launcher_wine.log`. If the game stops right after starting, the launcher shows the end of that log and a likely fix (for example, installing 32-bit Wine: `sudo dpkg --add-architecture i386 && sudo apt update && sudo apt install wine32:i386`).

---

## Game languages

*Beasts and Bumpkins* was released in five languages. The game executable is the same for all of them; only two data files differ per language, and the game selects them through its `Language` registry value:

| `Language` | Language | Speech | Mission text |
| --- | --- | --- | --- |
| 0 | English | `SPEECH0.BOX` | `MISTEXT0.BOX` |
| 1 | German  | `SPEECH1.BOX` | `MISTEXT1.BOX` |
| 2 | French  | `SPEECH2.BOX` | `MISTEXT2.BOX` |
| 3 | Italian | `SPEECH3.BOX` | `MISTEXT3.BOX` |
| 4 | Spanish | `SPEECH4.BOX` | `MISTEXT4.BOX` |

The menu texts of all five languages are already in the shared `MISC.BOX`. Only the French version has its own intro video (`INTROF.VID`); the other languages play `INTRO.VID`.

The launcher scans your game folder and lists all five languages in its **Game language** menu. A language whose files are missing is labelled with the exact file names to copy. To add a language, copy its `SPEECHn.BOX` and `MISTEXTn.BOX` from a CD of that language into your game folder. On first run the launcher picks your Windows display language if its data is installed, otherwise the localized language found in the folder, otherwise English; afterwards it remembers your choice.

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
                + Linux launcher (bb_launcher.py, Python/Tkinter + BeastsLauncher.sh)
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

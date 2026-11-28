# How it works

This document explains the technical design of the patch: how the executable is modified, why that approach is legally clean, how fullscreen upscaling works, how music plays without the CD, and which engine bugs are fixed.

---

## 1. The version chain (binary diff)

The patch never ships a copy of the game executable. Instead it ships a small **binary diff** and reconstructs the patched executable on the user's machine:

```
  pristine original BEASTS.EXE   (the user already owns this — the patch base)
              │
              │  apply binary diff (beasts.bbp)      ← shipped: only the delta
              ▼
       patched BEASTS.EXE         (with engine fixes baked in)
```

The diff format is a small self-contained one (`BBPATCH1`) generated at build
time by `make_patch.py` and applied at runtime by **pure PowerShell** inside the
launcher (`Apply-BinaryPatch`). It is a stream of `COPY`(reuse a run of the
user's own bytes) and `ADD`(our new bytes) ops, and it embeds the expected
source and target MD5 so it refuses to apply to the wrong or already-patched
file. There is no separate patcher executable and no compression-library
dependency. See [BUILDING.md](BUILDING.md) for the exact format.

Concretely, on first run the launcher:

1. Locates the user's game install (the folder with `BEASTS.EXE`).
2. Verifies the EXE's MD5 and **backs up** the pristine `BEASTS.EXE` to `BEASTS_original.exe`.
3. Applies the shipped `beasts.bbp` diff against that pristine EXE to produce the patched EXE.
4. Copies in the runtime files (cnc-ddraw `ddraw.dll` + `Shaders\`, the music `winmm.dll`, and the system winmm as `winmm_orig.dll`); `ddraw.ini` is generated per launch. (On Linux: see *Linux launcher* below.)
5. Configures the registry (data-file paths, install location, and the game `Language` 0–4 with the matching `SPEECHn.BOX` / `MISTEXTn.BOX` — see *Game languages* in the README).

Because the launcher keeps the original backup, the process is reversible.

---

## 2. Why the binary diff keeps it legally clean

A binary diff describes only the **difference** between two files. The shipped diff therefore contains only the authors' own changes to the executable — not EA's code.

- The **base** of the reconstruction is the **user's own, legally owned `BEASTS.EXE`**.
- The patch is **useless without that base**: the diff is mostly `COPY` ops that reference the user's own bytes, plus a few kilobytes of the authors' new bytes — it cannot produce the executable from the diff alone.
- No EA code, art, or audio is redistributed at any point.

This is the same principle used by many fan patches for old games: ship the delta, require the owner's original.

---

## 3. Fullscreen upscaling (cnc-ddraw model)

The game is a pure 2D DirectDraw title that renders at an 8-bit (256-colour) framebuffer. Modernization of the display is handled entirely by **[cnc-ddraw](https://github.com/FunkyFr3sh/cnc-ddraw)** (v7.1, by FunkyFr3sh), a drop-in `ddraw.dll` replacement.

The model is:

1. The game renders at the resolution stored in the registry (`DisplayWidth` / `DisplayHeight`). The recommended and most compatible value is the native **640×480**.
2. **cnc-ddraw upscales** that rendered frame to the full monitor resolution, preserving aspect ratio (no desktop mode change is required).
3. The user selects an **upscale filter**: Smooth (bilinear), Sharp (nearest), **xBRZ** (HD-look pixel-art scaler), Lanczos, or Jinc2.

### The xBRZ caveat

xBRZ (and the other smoothing filters) only do visible work when cnc-ddraw is actually **upscaling** — i.e. when the **game render resolution is lower than the monitor resolution**. If the game already renders at (or above) the monitor resolution, there is nothing left to upscale and the filter has no effect.

For this reason, keeping the game render resolution at native 640×480 and letting cnc-ddraw + xBRZ scale it up is the configuration that gives the best "HD-look" on a modern display.

---

## 4. CD-less music

In 1997 the game played its soundtrack as **CD audio**. On the original hardware the engine would issue an MCI `play cdaudio` command, then almost immediately issue `close`, relying on the physical CD player to keep playing the track to completion. On modern systems with no game CD in the drive, this yields silence.

The patch replaces `winmm.dll` (the Windows multimedia API the game calls into) with a **custom proxy DLL** built from the authors' `player.c` plus **stb_vorbis** (OGG decoding):

- It **intercepts the MCI cdaudio commands**.
- Critically, it **ignores the `close` command** — playback continues, mimicking how a hardware CD player would have kept spinning.
- Instead of CD audio, it **streams OGG files** from a `Music\` folder (`Track02.ogg` … `Track08.ogg`).
- Playback stops only on an explicit `stop` or when a new `play` selects a different track.

The patch ships **only this playback DLL**. The soundtrack itself is EA's copyright and is **not** distributed — the user rips the tracks from their own CD into the `Music\` folder. See the README's *Music (optional)* section.

---

## 5. Linux launcher (Wine)

`bb_launcher.py` (started by `BeastsLauncher.sh`) is a Python/Tkinter port of
`bb_launcher.ps1`. The game itself still runs as a Windows program under Wine;
only the launcher is native:

- **Same patching:** it applies `beasts.bbp` with the same `BBPATCH1` logic and
  MD5 checks, backs up `BEASTS_original.exe`, and flips the same intro-video and
  developer-mode bytes — the resulting `BEASTS.EXE` is byte-identical to the one
  produced by the Windows launcher for the same options.
- **Same `ddraw.ini`:** generated with identical content.
- **Registry:** the game's settings (data-file paths, install location,
  `Language`, `DisplayWidth/Height`) are written into the **Wine** registry with
  `wine reg import`. Unix paths are converted to the Windows paths Wine sees by
  reading the prefix's `dosdevices` (`C:` = `drive_c`, `Z:` = `/`, …).
- **DLLs:** instead of swapping files, it starts the game with
  `WINEDLLOVERRIDES=ddraw=n,b;winmm=n,b` (music on) or `winmm=b` (music off),
  so Wine uses the patch's cnc-ddraw and music proxy from the game folder.
  The music proxy forwards everything except CD audio to `winmm_orig.dll`, which
  on Linux is a copy of **Wine's own** 32-bit `winmm.dll` (taken from the prefix's
  `syswow64`/`system32`, or from Wine's `i386-windows` library folder).
- File names are matched case-insensitively, since CD files are often upper-case.

---

## 6. EXE fixes (baked into the binary diff)

The binary diff applies a small number of targeted fixes to the game executable. These are the authors' own changes; they are what the shipped diff encodes.

- **Selection-portrait position fix** — at higher resolutions the unit selection portrait was drawn off-screen (a hard-coded position in the original). The fix repositions it adaptively so it stays on-screen.
- **Thought-cloud position / trail fix** — the unit "thought cloud" graphic used a hard-coded horizontal base, causing wrong placement and a smear/trail when scrolling at non-native resolutions. The fix derives the base from the current width.
- **Hi-res object-culling fix** — at resolutions above 640×480, buildings and units near the **bottom edge** of the view would disappear, because the engine used a hard-coded draw-band depth. The fix widens that band so bottom-edge objects render correctly. (It is harmless at native 640×480.)

In addition, two **reversible, launcher-toggled** EXE patches exist:

- **Disable intro videos** — nops out the calls that play the EA-logo and intro splash `.VID` files at startup (briefings/outro/credits are untouched). The `.VID` files must remain present; the game plays them with its own engine, so they are *skipped*, not deleted.
- **Developer mode** — sets the engine's master debug flag, enabling the in-game `q` overlay (Objects count + FPS), plus the map/script editor, cheats, and object spawning.

The shipped `beasts.bbp` encodes exactly the difference between the pristine
original and the production patched EXE, so whatever fixes are present in that
build are reproduced verbatim on the user's machine (this also includes minor
hi-res UI adjustments such as menu centering, relevant only when running above
native resolution).

# Building from source

This project builds two native components (a launcher EXE and the music proxy
DLL), ships one PowerShell GUI script and one Python build-time tool, and is
packaged into a release ZIP. All native code is **32-bit x86** and builds with
**mingw-w64 (i686)**.

---

## Prerequisites

- **mingw-w64 (i686 toolchain)** — provides `i686-w64-mingw32-gcc` and
  `i686-w64-mingw32-windres` (the names may be plain `gcc`/`windres` in a
  Windows i686 mingw distribution).
  - Windows: [MSYS2](https://www.msys2.org/) (`pacman -S mingw-w64-i686-toolchain`)
    or a standalone mingw-w64 i686 build.
  - Linux (cross-compile): your distro's `mingw-w64` package.
- **Python 3** — used only at build time to generate the binary patch
  (`make_patch.py`). No third-party Python packages are required.
- **Windows PowerShell 5.1** — the runtime target for the GUI launcher script.
  (No build step; it ships as source.)

Verify the toolchain:

```sh
i686-w64-mingw32-gcc --version
python --version
```

---

## Source layout

```
src/launcher/   launcher.c (+ launcher.rc, BEASTS.ICO)  — native EXE launcher
src/launcher/   bb_launcher.ps1                          — GUI launcher (ships in data/)
src/launcher/   bb_launcher.py, BeastsLauncher.sh        — Linux launcher (Python, no build step)
src/winmm/      player.c, stb_vorbis.c, winmm.def        — the OGG music proxy DLL
src/patcher/    make_patch.py                            — build-time patch generator
src/patcher/    Apply-BinaryPatch.ps1                    — reference applier (also inlined in the launcher)
```

---

## 1. Native launcher (`BeastsLauncher.exe`)

A tiny executable whose only job is to run `data\bb_launcher.ps1` under
PowerShell **without a console window** (Windows GUI subsystem).

```sh
i686-w64-mingw32-gcc src/launcher/launcher.c \
    -o BeastsLauncher.exe -mwindows -O2 -s
```

- `-mwindows` selects the GUI subsystem (no console flash).
- The exe runs `data\bb_launcher.ps1` relative to its own folder.
- **Optional custom icon:** the default build ships no icon (the game's own icon
  is EA artwork and is not distributed). To embed your own icon, put an `.ico`
  file next to `launcher.rc` (which is `MAINICON ICON "BEASTS.ICO"`, so name it
  `BEASTS.ICO` or edit the `.rc`), then:
  ```sh
  i686-w64-mingw32-windres src/launcher/launcher.rc -O coff -o launcher_res.o
  i686-w64-mingw32-gcc src/launcher/launcher.c launcher_res.o \
      -o BeastsLauncher.exe -mwindows -O2 -s
  ```

---

## 2. Music proxy DLL (`winmm.dll`)

A `winmm.dll` proxy that decodes OGG (via stb_vorbis) and plays it through
`waveOut`, intercepting the game's MCI `cdaudio` calls so the soundtrack plays
without the CD. Built from `player.c` + `stb_vorbis.c`, exporting the needed
symbols via `winmm.def` (`stb_vorbis.c` is compiled as part of `player.c`).

```sh
i686-w64-mingw32-gcc -shared \
    src/winmm/player.c src/winmm/winmm.def \
    -o winmm.dll -O2 -s
```

Notes:

- `player.c` `#include`s `stb_vorbis.c`, so do **not** also pass `stb_vorbis.c`
  on the command line (that defines every decoder symbol twice and the link fails).

- `winmm.def` lists the exported functions so the game links against this proxy.
- Calls the proxy does not handle are forwarded to the real system winmm, which
  the launcher makes available in the game folder as `winmm_orig.dll`.
- The key behavior: the game issues `play cdaudio ...` immediately followed by
  `close`, expecting CD-style continuation. The proxy **ignores `close`** and
  keeps streaming until an explicit `stop` or a new `play`. See `src/winmm/player.c`.

---

## 3. Binary patch (`beasts.bbp`)

The patch is **not** classic bsdiff/bzip2. It uses a small self-contained format
(`BBPATCH1`) that is generated at build time by `make_patch.py` and applied at
runtime by pure PowerShell inside `bb_launcher.ps1` (function `Apply-BinaryPatch`,
also available standalone as `src/patcher/Apply-BinaryPatch.ps1`). There is **no
separate patcher exe and no compression library dependency.**

Format (all integers little-endian u32):

```
magic[8] = "BBPATCH1"
src_size u32 | src_md5[16] | tgt_size u32 | tgt_md5[16]
ops until EOF:
    0x01 COPY  src_off u32, length u32     (reuse a run of the user's own bytes)
    0x02 ADD   length u32, bytes[length]    (our new bytes)
```

Because almost every byte of the patched EXE is COPY-ed from the user's own
pristine EXE, the shipped patch contains only the few kilobytes of bytes the
authors actually changed (the `ADD` blocks). It embeds the expected source and
target MD5 so it refuses to apply to the wrong or already-patched file.

Generate the patch during development (needs a pristine original EXE, which is
**not** distributed):

```sh
python src/patcher/make_patch.py BEASTS_pristine.exe BEASTS_patched.exe data/beasts.bbp
# self-test (round-trips in memory, prints op/byte stats, no file written):
python src/patcher/make_patch.py --selftest BEASTS_pristine.exe BEASTS_patched.exe
```

`make_patch.py` internally re-applies the patch and refuses to write it unless
the round-trip reproduces the target byte-for-byte.

---

## Assembling the release ZIP

The end-user download is a single ZIP containing:

```
BeastsLauncher.exe
BeastsLauncher.sh       # Linux launcher entry point (keep it executable)
data\
├── bb_launcher.ps1     # GUI launcher (UTF-8 with BOM)
├── bb_launcher.py      # Linux launcher (Python 3 + Tkinter)
├── beasts.bbp          # binary diff for BEASTS.EXE (BBPATCH1)
├── winmm.dll           # our OGG music proxy (built above)
├── ddraw.dll           # cnc-ddraw (prebuilt, from upstream release)
└── Shaders\            # cnc-ddraw shader files (xBRZ etc.)
```

`ddraw.ini` and `bb_launcher.cfg` are **generated on first run** by the launcher,
so they are not shipped. The launcher copies `ddraw.dll`, `Shaders\`, and the
music DLLs into the user's game folder and applies `beasts.bbp` there.

```sh
mkdir -p release/data/Shaders
cp BeastsLauncher.exe                  release/
cp src/launcher/bb_launcher.ps1        release/data/      # ensure UTF-8 + BOM
cp src/launcher/bb_launcher.py         release/data/
cp src/launcher/BeastsLauncher.sh      release/ && chmod +x release/BeastsLauncher.sh
cp data/beasts.bbp                     release/data/
cp winmm.dll                           release/data/
cp third_party/cnc-ddraw/ddraw.dll     release/data/
cp -r third_party/cnc-ddraw/Shaders/*  release/data/Shaders/
cd release && zip -r ../BeastsAndBumpkins-Patch.zip BeastsLauncher.exe BeastsLauncher.sh data
```

### Build-hygiene rules

- **Do not commit compiled binaries** to the source tree — publish them under
  **GitHub Releases**. Source (C, PS, Python) lives in the tree.
- **Never include any EA asset** in the repo or release: no game EXE, no `.VID`,
  no `.BOX`, no soundtrack/OGG. `.gitignore` enforces this — double-check before
  publishing.
- `bb_launcher.ps1` must be saved as **UTF-8 with BOM** for Windows PowerShell 5.1.
- Zip the release with Info-ZIP `zip` (not `Compress-Archive`) so `BeastsLauncher.sh`
  keeps its executable bit; Linux users can always run `sh BeastsLauncher.sh` anyway.

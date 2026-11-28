# Changelog

## Documentation

- README: new section *Game files needed in the game folder* — every `.BOX` and
  `.VID` file from the CD must be in the game folder (a minimal install leaves
  them on the disc, and the patched game no longer reads the CD).

## Linux launcher fixes

### Fixed
- The game did not start from a game folder shared with Windows:
  - the Linux launcher read the Windows launcher's `gamedir` (a `C:\...` path)
    from the shared `bb_launcher.cfg`; it now uses its own `linux_gamedir` key
    and also finds the game in its own folder (release extracted into the game
    folder);
  - `winmm_orig.dll` was the Windows copy, which the music player cannot use
    under Wine. The Linux launcher now replaces it with Wine's own 32-bit
    `winmm.dll`, and the Windows launcher puts the Windows copy back when it
    finds Wine's one.
- Errors were silent: an unexpected launcher error, or the game stopping right
  after starting, now shows a message with the end of the Wine log and a likely
  fix (32-bit Wine missing, music player, renderer).

## Linux launcher

### Added
- `BeastsLauncher.sh` + `data/bb_launcher.py`: a Linux launcher (Python 3 +
  Tkinter) with the same window, options and five game languages as the Windows
  launcher. It patches the game identically (byte-identical `BEASTS.EXE` and
  `ddraw.ini`), writes the settings into the Wine registry, and starts the game
  with Wine using the patch's cnc-ddraw and music DLLs (DLL overrides).
- Auto-detection of the game in Wine prefixes and common folders, Wine prefix
  selection, `WINE` environment variable for other Wine builds, and `--play` to
  start the game directly (shortcuts, Steam, Lutris).
- README section *Linux (Wine)*, `docs/launcher-linux.png`, HOW-IT-WORKS section 5.

### Tested
- Wine 9.20 (WoW64): first-run patching from the original French `BEASTS.EXE`,
  registry import, cnc-ddraw and music proxy loaded from the game folder, main
  menu reached in French (windowed) and English (fullscreen, xBRZ / OpenGL),
  with the game folder inside a prefix (`C:`) and outside it (`Z:`), and with
  read-only game files (CD copy).
- Not confirmed: the game's intro videos stalled on a black screen in the
  headless test setup (with both cnc-ddraw and Wine's ddraw), so the Linux
  launcher skips them by default. Needs testing on a real Linux desktop.

## Multilingual launcher (fork of RaZLeN/beasts-and-bumpkins-patch)

### Added
- Support for all five language versions of the game: English (0), German (1),
  French (2), Italian (3) and Spanish (4).
- **Game language** menu in the launcher. It always lists the five languages and
  names the missing `SPEECHn.BOX` / `MISTEXTn.BOX` files for incomplete ones.
- Automatic default language: saved choice, else the Windows display language if
  its data is installed, else the localized language found, else English.
- Clear error message when Play is pressed for a language whose files are missing.

### Changed
- The launcher now writes `Language`, `Speech` and `MissionText` in the registry
  from the selected language. Previously it always wrote English
  (`Language = 0`, `speech0.box`, `mistext0.box`), so non-English installs could
  not find their speech and mission text.

### Fixed
- `docs/BUILDING.md`: the `winmm.dll` build command passed `stb_vorbis.c`
  although `player.c` already includes it (duplicate symbols at link time).
- `src/patcher/build_release.ps1`: ship `src/launcher/bb_launcher.ps1` (the
  versioned script) instead of a copy from the unversioned `payload/` folder.

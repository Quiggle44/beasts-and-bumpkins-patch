# Third-party components

This patch includes or builds upon the following third-party components. Each retains its own license. The patch authors' own code is licensed separately under the [MIT License](LICENSE).

The game *Beasts and Bumpkins* itself — its code, art, music, and trademarks — is **not** a component of this project and is **not** redistributed. It remains the property of **Electronic Arts / Worldweaver Productions**.

---

## cnc-ddraw

- **Author:** FunkyFr3sh (and contributors)
- **Used as:** the `ddraw.dll` DirectDraw replacement that upscales the game to the monitor (shipped prebuilt in `data\`).
- **Version:** v7.1.0.0 (git~541b5de, master)
- **Project:** https://github.com/FunkyFr3sh/cnc-ddraw
- **License:** **MIT** — Copyright (c) 2025 github.com/FunkyFr3sh. The full license text is included in the release as `licenses/cnc-ddraw-LICENSE.txt` (and in this repo under `third-party-licenses/`).

---

## stb_vorbis

- **Author:** Sean Barrett (`nothings`)
- **Used in:** the custom `winmm.dll` music proxy (OGG Vorbis decoding).
- **Project:** https://github.com/nothings/stb (file: `stb_vorbis.c`)
- **Version vendored:** `stb_vorbis.c` v1.22.
- **License:** dual — **public domain (Unlicense)** or **MIT-0**, at the user's choice, as stated at the end of the vendored `stb_vorbis.c`.

---

## Binary patch format (BBPATCH1)

- The binary-diff format and tooling (`make_patch.py`, `Apply-BinaryPatch`) are
  **original work by the patch authors**, licensed under the project's
  [MIT License](LICENSE). It is a simple COPY/ADD delta format and does **not**
  use or derive from bsdiff/bspatch or any third-party diff library, and it has
  no compression-library dependency.

---

## Notes

- Prebuilt third-party binaries (e.g. cnc-ddraw) are distributed under their own licenses via the GitHub Release; their license texts must accompany the release as required.
- If you redistribute this patch, include this file and the upstream license texts for all bundled components.

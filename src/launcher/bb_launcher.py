#!/usr/bin/env python3
# Beasts and Bumpkins - modernization patch launcher for Linux (runs the game with Wine).
#
# Linux counterpart of bb_launcher.ps1: same settings, same patching, same
# ddraw.ini, same multilingual game-data handling. Needs Python 3 with Tkinter
# (package "python3-tk" on Debian/Ubuntu, "tk" on Arch/Fedora) and Wine.
#
# Layout (GitHub release):
#   BeastsLauncher.sh          <- starts this script (Linux)
#   BeastsLauncher.exe         <- starts bb_launcher.ps1 (Windows)
#   data/
#     bb_launcher.py           <- this file
#     beasts.bbp               <- binary diff (pristine BEASTS.EXE -> patched)
#     ddraw.dll, Shaders/      <- cnc-ddraw (fullscreen upscaling)
#     winmm.dll                <- CD-less OGG music proxy
#
# This script:
#   - Locates the user's own installed Beasts and Bumpkins (a folder with
#     BEASTS.EXE, inside a Wine prefix or anywhere else).
#   - On first run: backs up BEASTS.EXE and applies beasts.bbp (verified by MD5).
#   - Copies the runtime files (cnc-ddraw, winmm proxy) into the game folder.
#   - Writes the game's settings into the Wine registry and starts BEASTS.EXE
#     with Wine, using the patch's ddraw.dll / winmm.dll (DLL overrides).
#
# Game languages (registry 'Language'; each needs SPEECHn.BOX + MISTEXTn.BOX):
#   0 = English   1 = German   2 = French (also plays INTROF.VID)
#   3 = Italian   4 = Spanish
#
# Command line:
#   bb_launcher.py            open the launcher window
#   bb_launcher.py --play     start the game with the saved settings (no window)
#
# Environment: WINE (wine binary to use), WINEPREFIX (default prefix).
#
# MIT License - see licenses/LICENSE-bb-patch.txt

import hashlib
import locale
import os
import shutil
import struct
import subprocess
import sys
import tempfile

APP_TITLE = 'Beasts and Bumpkins'
DATA_DIR = os.path.dirname(os.path.abspath(__file__))
BBP_PATH = os.path.join(DATA_DIR, 'beasts.bbp')
REG_KEY = r'HKEY_CURRENT_USER\Software\Worldweaver Productions\Beasts and Bumpkins'

# ---------------------------------------------------------------------------
# Settings persistence (key=value file, same format as the Windows launcher)
# ---------------------------------------------------------------------------
def _cfg_path():
    p = os.path.join(DATA_DIR, 'bb_launcher.cfg')
    if os.access(DATA_DIR, os.W_OK):
        return p
    base = os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config')
    d = os.path.join(base, 'bb-launcher')
    os.makedirs(d, exist_ok=True)
    return os.path.join(d, 'bb_launcher.cfg')

CFG_PATH = _cfg_path()
LOG_PATH = os.path.join(os.path.dirname(CFG_PATH), 'bb_launcher_wine.log')
# The game folder is often shared with Windows (dual boot, copied folder), and
# then so is this settings file: the Windows launcher keeps its own 'gamedir'
# (a C:\... path), so the Linux launcher stores its folder under another key.
# Both launchers preserve keys they do not know.
GD_KEY = 'linux_gamedir'

# novideo defaults to '1' on Linux: in testing under Wine (headless, no real
# sound card) the game's own video player stalled on a black screen, while the
# game itself ran fine with the intro skipped. Players can untick the option.
cfg = {
    GD_KEY: '', 'res': '640x480', 'aspect': '', 'windowed': '0', 'integer': '0',
    'filter': 'smooth', 'novideo': '1', 'nomusic': '0', 'devmode': '0', 'lang': '',
    'wineprefix': '', 'wine': '',
}

def load_cfg():
    try:
        with open(CFG_PATH, encoding='utf-8', errors='replace') as f:
            for line in f:
                if '=' in line:
                    k, v = line.split('=', 1)
                    cfg[k.strip()] = v.strip()
    except OSError:
        pass
    if not cfg.get('res'):
        cfg['res'] = '640x480'

def save_cfg():
    try:
        with open(CFG_PATH, 'w', encoding='utf-8') as f:
            for k, v in cfg.items():
                f.write('%s=%s\n' % (k, v))
    except OSError:
        pass

# ---------------------------------------------------------------------------
# Messages (Tk when the window exists, terminal otherwise)
# ---------------------------------------------------------------------------
_tk_root = None

def show_msg(text):
    if _tk_root is not None:
        from tkinter import messagebox
        messagebox.showinfo(APP_TITLE, text, parent=_tk_root)
    else:
        print('%s: %s' % (APP_TITLE, text), file=sys.stderr)

def show_ask(text):
    if _tk_root is not None:
        from tkinter import messagebox
        return messagebox.askyesno(APP_TITLE, text, parent=_tk_root)
    print('%s: %s' % (APP_TITLE, text), file=sys.stderr)
    return False

# ---------------------------------------------------------------------------
# Case-insensitive file lookup (CD files are often upper-case; Wine itself
# opens files case-insensitively, but Python does not)
# ---------------------------------------------------------------------------
def find_ci(folder, name):
    """Real path of folder/name, matching name case-insensitively, or None."""
    if not folder or not os.path.isdir(folder):
        return None
    exact = os.path.join(folder, name)
    if os.path.exists(exact):
        return exact
    low = name.lower()
    try:
        for entry in os.listdir(folder):
            if entry.lower() == low:
                return os.path.join(folder, entry)
    except OSError:
        pass
    return None

def game_exe(gamedir):
    return find_ci(gamedir, 'BEASTS.EXE')

def make_writable(path):
    """Files copied from a CD are often read-only: allow the owner to write them."""
    try:
        if os.path.exists(path) and not os.access(path, os.W_OK):
            os.chmod(path, os.stat(path).st_mode | 0o200)
    except OSError:
        pass

def copy_file(src, dst):
    """Copy contents only (not the read-only bits of the source); overwrite read-only targets."""
    make_writable(dst)
    shutil.copyfile(src, dst)
    return dst

# ---------------------------------------------------------------------------
# Binary patch (.bbp / BBPATCH1) - same format as Apply-BinaryPatch
# ---------------------------------------------------------------------------
class PatchError(Exception):
    pass

def bbp_info(path):
    try:
        with open(path, 'rb') as f:
            p = f.read(48)
    except OSError:
        return None
    if len(p) < 48 or p[:8] != b'BBPATCH1':
        return None
    return {'srcSize': struct.unpack_from('<I', p, 8)[0], 'srcMd5': p[12:28].hex(),
            'tgtSize': struct.unpack_from('<I', p, 28)[0], 'tgtMd5': p[32:48].hex()}

def apply_binary_patch(src_path, patch_path, out_path):
    with open(src_path, 'rb') as f:
        src = f.read()
    with open(patch_path, 'rb') as f:
        patch = f.read()
    if patch[:8] != b'BBPATCH1':
        raise PatchError('bad patch magic')
    ssize = struct.unpack_from('<I', patch, 8)[0]
    smd5 = patch[12:28]
    tsize = struct.unpack_from('<I', patch, 28)[0]
    tmd5 = patch[32:48]
    if len(src) != ssize:
        raise PatchError('source size mismatch (have %d, need %d)' % (len(src), ssize))
    if hashlib.md5(src).digest() != smd5:
        raise PatchError('source MD5 mismatch (wrong or already-patched BEASTS.EXE)')
    out = bytearray()
    o, n = 48, len(patch)
    while o < n:
        op = patch[o]; o += 1
        if op == 1:
            if o + 8 > n:
                raise PatchError('corrupt patch: COPY header past end of patch')
            off, ln = struct.unpack_from('<II', patch, o); o += 8
            if off + ln > len(src):
                raise PatchError('corrupt patch: COPY range past end of source')
            out += src[off:off + ln]
        elif op == 2:
            if o + 4 > n:
                raise PatchError('corrupt patch: ADD header past end of patch')
            (ln,) = struct.unpack_from('<I', patch, o); o += 4
            if o + ln > n:
                raise PatchError('corrupt patch: ADD data past end of patch')
            out += patch[o:o + ln]; o += ln
        else:
            raise PatchError('corrupt patch: bad op %d at offset %d' % (op, o - 1))
    if len(out) != tsize:
        raise PatchError('target size mismatch')
    if hashlib.md5(out).digest() != tmd5:
        raise PatchError('target MD5 mismatch (patch did not apply cleanly)')
    tmp = out_path + '.bbtmp'      # atomic write
    try:
        with open(tmp, 'wb') as f:
            f.write(out)
        os.replace(tmp, out_path)
    except OSError as e:
        try:
            os.remove(tmp)
        except OSError:
            pass
        raise PatchError('write failed: %s' % e)

def test_patched_signature(exe):
    # our patched build carries the .bbfix code cave; its first byte at file 0xE0050 is 0xC7
    try:
        with open(exe, 'rb') as f:
            f.seek(0xE0050)
            return f.read(1) == b'\xc7'
    except OSError:
        return False

def file_md5(path):
    try:
        with open(path, 'rb') as f:
            return hashlib.md5(f.read()).hexdigest()
    except OSError:
        return None

# ---------------------------------------------------------------------------
# Wine: binary, prefix, path conversion, registry
# ---------------------------------------------------------------------------
def wine_binary():
    for c in (cfg.get('wine'), os.environ.get('WINE')):
        if c and (os.path.isfile(c) or shutil.which(c)):
            return shutil.which(c) or c
    return shutil.which('wine')

def wine_prefix(gamedir=None):
    if cfg.get('wineprefix'):
        return cfg['wineprefix']
    gd = os.path.abspath(gamedir or cfg.get(GD_KEY) or '')
    marker = os.sep + 'drive_c' + os.sep
    if marker in gd + os.sep:
        return (gd + os.sep).split(marker)[0]
    return os.environ.get('WINEPREFIX') or os.path.expanduser('~/.wine')

def unix_to_windows(path, prefix):
    """Convert a Unix path to the Windows path Wine sees (via dosdevices)."""
    path = os.path.realpath(path)
    best, best_len = None, -1
    dd = os.path.join(prefix, 'dosdevices')
    try:
        entries = os.listdir(dd)
    except OSError:
        entries = []
    for e in entries:
        if len(e) != 2 or e[1] != ':':
            continue
        target = os.path.realpath(os.path.join(dd, e))
        if path == target or path.startswith(target.rstrip(os.sep) + os.sep):
            if len(target) > best_len:
                best, best_len = (e.upper(), target), len(target)
    if best is None:   # default Wine mapping: Z: is the Unix root
        best = ('Z:', '/')
    drive, target = best
    rel = os.path.relpath(path, target)
    rel = '' if rel == '.' else rel
    return drive + '\\' + rel.replace('/', '\\')

def wine_env(prefix, music):
    env = dict(os.environ)
    env['WINEPREFIX'] = prefix
    # use the patch's ddraw.dll (cnc-ddraw); the music proxy only when music is on
    env['WINEDLLOVERRIDES'] = 'ddraw=n,b;winmm=%s' % ('n,b' if music else 'b')
    env.setdefault('WINEDEBUG', '-all')
    return env

def reg_escape(s):
    return s.replace('\\', '\\\\').replace('"', '\\"')

def write_registry(prefix, values):
    """values: list of (name, str-or-int). Imported with 'wine reg import'."""
    wine = wine_binary()
    lines = ['REGEDIT4', '', '[%s]' % REG_KEY]
    for name, val in values:
        if isinstance(val, int):
            lines.append('"%s"=dword:%08x' % (name, val))
        else:
            lines.append('"%s"="%s"' % (name, reg_escape(val)))
    lines.append('')
    fd, tmp = tempfile.mkstemp(suffix='.reg')
    try:
        with os.fdopen(fd, 'w', encoding='utf-8', newline='\r\n') as f:
            f.write('\n'.join(lines) + '\n')
        r = subprocess.run([wine, 'reg', 'import', unix_to_windows(tmp, prefix)],
                           env=wine_env(prefix, False),
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
        return r.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass

# ---------------------------------------------------------------------------
# Locate the user's game install (folder containing BEASTS.EXE)
# ---------------------------------------------------------------------------
def find_game_dir():
    if cfg.get(GD_KEY) and game_exe(cfg[GD_KEY]):
        return cfg[GD_KEY]
    # the release extracted into the game folder: BeastsLauncher.sh next to BEASTS.EXE
    here = os.path.dirname(DATA_DIR)
    if game_exe(here):
        return here
    prefixes = []
    for p in (cfg.get('wineprefix'), os.environ.get('WINEPREFIX'), os.path.expanduser('~/.wine')):
        if p and p not in prefixes:
            prefixes.append(p)
    subdirs = ['Program Files (x86)/Beasts and Bumpkins', 'Program Files/Beasts and Bumpkins',
               'Beasts and Bumpkins', 'Games/Beasts and Bumpkins', 'GOG Games/Beasts and Bumpkins',
               'WORLDWEA/BEASTS', 'BEASTS']
    for pfx in prefixes:
        for s in subdirs:
            d = os.path.join(pfx, 'drive_c', s)
            if game_exe(d):
                return d
    for d in ('~/Games/Beasts and Bumpkins', '~/Games/beasts-and-bumpkins', '~/Games/BEASTS',
              '~/Beasts and Bumpkins', '~/beasts-and-bumpkins'):
        d = os.path.expanduser(d)
        if game_exe(d):
            return d
    return None

# ---------------------------------------------------------------------------
# Game language (which SPEECHn.BOX / MISTEXTn.BOX pair is present)
# ---------------------------------------------------------------------------
LANG_NAMES = {0: 'English', 1: 'Deutsch', 2: 'Francais', 3: 'Italiano', 4: 'Espanol'}
LANG_CULTURES = {'en': 0, 'de': 1, 'fr': 2, 'it': 3, 'es': 4}
LANG_MAX = 4

def lang_name(n):
    return '%s (%d)' % (LANG_NAMES[n], n) if n in LANG_NAMES else 'Language %d' % n

def missing_lang_files(gamedir, n):
    return [f for f in ('SPEECH%d.BOX' % n, 'MISTEXT%d.BOX' % n) if not find_ci(gamedir, f)]

def available_languages(gamedir):
    if not gamedir or not os.path.isdir(gamedir):
        return []
    return [n for n in range(LANG_MAX + 1) if not missing_lang_files(gamedir, n)]

def system_language():
    for var in ('LC_ALL', 'LC_MESSAGES', 'LANG', 'LANGUAGE'):
        v = os.environ.get(var)
        if v and v not in ('C', 'POSIX'):
            return v[:2].lower()
    try:
        v = locale.getlocale()[0]
        return v[:2].lower() if v else ''
    except (ValueError, TypeError):
        return ''

def resolve_game_language(gamedir):
    # 1) saved choice if still valid; 2) the system language if its data is
    # installed; 3) a localized (non-English) language if present; 4) English.
    avail = available_languages(gamedir)
    if not avail:
        return None
    if cfg.get('lang', '') != '':
        try:
            saved = int(cfg['lang'])
            if saved in avail:
                return saved
        except ValueError:
            pass
    ui = system_language()
    if ui in LANG_CULTURES and LANG_CULTURES[ui] in avail:
        return LANG_CULTURES[ui]
    non_en = [n for n in avail if n != 0]
    return non_en[0] if non_en else avail[0]

# ---------------------------------------------------------------------------
# First-run patch + runtime install into the game folder
# ---------------------------------------------------------------------------
def install_patch(gamedir):
    exe = game_exe(gamedir)
    if not os.path.isfile(BBP_PATH):
        show_msg("Patch file 'beasts.bbp' is missing from the data folder.")
        return False
    info = bbp_info(BBP_PATH)
    if not info:
        show_msg("The patch file 'beasts.bbp' is invalid.")
        return False
    cur_md5 = file_md5(exe)
    cur_size = os.path.getsize(exe)
    if cur_md5 == info['tgtMd5']:
        return True                     # exactly the patched build already
    if cur_md5 == info['srcMd5']:       # pristine original -> back up and apply
        backup = os.path.join(gamedir, 'BEASTS_original.exe')
        if not find_ci(gamedir, 'BEASTS_original.exe'):
            try:
                copy_file(exe, backup)
            except OSError as e:
                show_msg('Could not create a backup (BEASTS_original.exe):\n%s' % e)
                return False
        try:
            apply_binary_patch(exe, BBP_PATH, exe)
            return True
        except (OSError, PatchError) as e:
            show_msg('Failed to apply the patch:\n%s' % e)
            return False
    if cur_size == info['tgtSize'] and test_patched_signature(exe):
        return True                     # patched build with launcher toggles flipped
    return show_ask("Your BEASTS.EXE is an unrecognized version (its checksum matches "
                    "neither the supported original nor the patched build).\n\n"
                    "Continue anyway? The fullscreen wrapper and music will still be installed, "
                    "but the executable bug-fixes will be skipped.")

def find_wine_winmm(prefix):
    """A copy of Wine's own 32-bit winmm.dll, used as winmm_orig.dll by the music proxy."""
    # Prefer Wine's real 32-bit PE build of winmm.dll (i386-windows library folder);
    # the prefix's syswow64/system32 copy is the real DLL in recent Wine, but only
    # a small "placeholder" stub in older versions.
    cands = []
    wine = wine_binary()
    if wine:
        base = os.path.dirname(os.path.dirname(os.path.realpath(wine)))
        for lib in ('lib', 'lib32', 'lib64', os.path.join('lib', 'i386-linux-gnu')):
            cands.append(os.path.join(base, lib, 'wine', 'i386-windows', 'winmm.dll'))
    cands += ['/usr/lib/wine/i386-windows/winmm.dll',
              '/usr/lib32/wine/i386-windows/winmm.dll',
              '/usr/lib/i386-linux-gnu/wine/i386-windows/winmm.dll',
              '/usr/lib/i386-linux-gnu/wine/wine/i386-windows/winmm.dll',
              '/opt/wine-stable/lib/wine/i386-windows/winmm.dll',
              '/opt/wine-staging/lib/wine/i386-windows/winmm.dll',
              '/opt/wine-devel/lib/wine/i386-windows/winmm.dll',
              os.path.join(prefix, 'drive_c', 'windows', 'syswow64', 'winmm.dll'),
              os.path.join(prefix, 'drive_c', 'windows', 'system32', 'winmm.dll')]
    def builtin(p):
        try:
            with open(p, 'rb') as f:
                return f.read(0x50)[0x40:0x50] == b'Wine builtin DLL'
        except OSError:
            return False
    for c in cands:
        if os.path.isfile(c) and builtin(c):
            return c
    return None

def is_wine_dll(path):
    """True for Wine's own DLLs (builtin or placeholder): marker text at offset 0x40."""
    try:
        with open(path, 'rb') as f:
            head = f.read(0x60)
    except OSError:
        return False
    return head[0x40:0x50] == b'Wine builtin DLL' or head[0x40:0x54] == b'Wine placeholder DLL'

def same_file_content(a, b):
    try:
        return os.path.getsize(a) == os.path.getsize(b) and file_md5(a) == file_md5(b)
    except OSError:
        return False

def initialize_runtime(gamedir, prefix, lang, game_w, game_h):
    """Registry + runtime files. Returns True if the music proxy is usable."""
    win_dir = unix_to_windows(gamedir, prefix).rstrip('\\')
    drive, _, sub = win_dir.partition('\\')
    inst_dir = ('\\' + sub).rstrip('\\') + '\\'
    ok = write_registry(prefix, [
        ('Speech', win_dir + '\\speech%d.box' % lang),
        ('Video', win_dir + '\\video.box'),
        ('Missions', win_dir + '\\missions.box'),
        ('MissionText', win_dir + '\\mistext%d.box' % lang),
        ('Audio', win_dir + '\\audio.box'),
        ('Misc', win_dir + '\\misc.box'),
        ('Working', win_dir + '\\'),
        ('CD', win_dir + '\\'),
        ('InstallDrive', drive),
        ('InstallDir', inst_dir),
        ('Link', ''),
        ('Installed', 1),
        ('Language', lang),
        ('DisplayWidth', game_w),
        ('DisplayHeight', game_h),
    ])
    if not ok:
        show_msg('Could not write the game settings into the Wine registry '
                 '(wine reg import failed).\nWine prefix: %s' % prefix)
        return None

    # cnc-ddraw runtime: ddraw.dll + Shaders (ddraw.ini is generated per launch)
    src = os.path.join(DATA_DIR, 'ddraw.dll')
    if os.path.isfile(src):
        copy_file(src, find_ci(gamedir, 'ddraw.dll') or os.path.join(gamedir, 'ddraw.dll'))
    shaders = os.path.join(DATA_DIR, 'Shaders')
    if os.path.isdir(shaders):
        shutil.copytree(shaders, os.path.join(gamedir, 'Shaders'), dirs_exist_ok=True,
                        copy_function=copy_file)

    # music proxy: winmm.dll (ours) forwards everything but CD audio to
    # winmm_orig.dll, which here is a copy of Wine's own winmm.dll. Music on/off
    # is chosen per launch with WINEDLLOVERRIDES, so no file swapping is needed.
    wm_src = os.path.join(DATA_DIR, 'winmm.dll')
    if not os.path.isfile(wm_src):
        return False
    wm_dst = find_ci(gamedir, 'winmm.dll') or os.path.join(gamedir, 'winmm.dll')
    if not same_file_content(wm_src, wm_dst):
        copy_file(wm_src, wm_dst)
    # winmm_orig.dll must be Wine's winmm here. A game folder shared with Windows
    # holds the Windows copy (put there by the Windows launcher, which in turn
    # puts the Windows copy back when it finds Wine's), so refresh it if needed.
    orig = find_ci(gamedir, 'winmm_orig.dll')
    if not orig or not is_wine_dll(orig):
        sys_wm = find_wine_winmm(prefix)
        if not sys_wm:
            return False
        copy_file(sys_wm, orig or os.path.join(gamedir, 'winmm_orig.dll'))
    return True

# ---------------------------------------------------------------------------
# Per-launch toggles operating on the game folder's BEASTS.EXE
# ---------------------------------------------------------------------------
INTRO_OFF = 42399            # file 0xA59F, 55 bytes
INTRO_ORIG = bytes([0x68, 0x74, 0x4b, 0x48, 0x00, 0xb9, 0xc8, 0xeb, 0x4e, 0x00, 0xe8, 0x42, 0x7c, 0x02, 0x00,
                    0x8b, 0x0d, 0x64, 0x42, 0x48, 0x00, 0x83, 0xf9, 0x02, 0x75, 0x07, 0x68, 0x68, 0x4b, 0x48,
                    0x00, 0xeb, 0x05, 0x68, 0x5c, 0x4b, 0x48, 0x00, 0xb9, 0xc8, 0xeb, 0x4e, 0x00, 0x33, 0xdb,
                    0xbd, 0x01, 0x00, 0x00, 0x00, 0xe8, 0x1a, 0x7c, 0x02, 0x00])
INTRO_PATCH = bytes([0x33, 0xdb, 0xbd, 0x01, 0x00, 0x00, 0x00]) + b'\x90' * 48
DEV_OFF = 42384              # file 0xA590, 5 bytes (needs the .bbfix cave)
DEV_ON = bytes([0xE9, 0xBB, 0x40, 0x31, 0x00])
DEV_ORIG = bytes([0xB9, 0xE8, 0x90, 0x55, 0x00])

def _toggle_bytes(exe, off, on_bytes, off_bytes, enabled, need_cave=False):
    make_writable(exe)
    try:
        with open(exe, 'r+b') as f:
            if need_cave:
                f.seek(0xE0050)
                if f.read(1) != b'\xc7':
                    return
            f.seek(off)
            cur = f.read(len(on_bytes))
            if cur not in (on_bytes, off_bytes):
                return                  # unknown version: leave as-is
            target = on_bytes if enabled else off_bytes
            if cur != target:
                f.seek(off)
                f.write(target)
    except OSError as e:
        show_msg('Could not change BEASTS.EXE (is the game running?):\n%s' % e)

def set_intro_video(exe, enabled):
    # intro splash videos on/off (NOPs the two calls that play ealogo.vid + intro.vid)
    _toggle_bytes(exe, INTRO_OFF, INTRO_ORIG, INTRO_PATCH, enabled)

def set_dev_mode(exe, enabled):
    _toggle_bytes(exe, DEV_OFF, DEV_ON, DEV_ORIG, enabled, need_cave=True)

# ---------------------------------------------------------------------------
# Aspect ratios + preset GAME-resolution lists
# ---------------------------------------------------------------------------
ASPECT_DEFS = {
    '4:3': ['640x480', '800x600', '1024x768', '1152x864', '1280x960', '1400x1050', '1600x1200'],
    '16:10': ['1280x768', '1280x800', '1440x900', '1680x1050', '1920x1200', '2560x1600'],
    '16:9': ['1280x720', '1366x768', '1600x900', '1920x1080', '2560x1440', '3200x1800', '3840x2160'],
    '21:9 (Ultrawide)': ['2560x1080', '3440x1440', '3840x1600', '5120x2160'],
    '32:9 (Super Ultrawide)': ['3840x1080', '5120x1440'],
}

def guess_aspect(mode):
    for k, v in ASPECT_DEFS.items():
        if mode in v:
            return k
    try:
        w, h = (int(x) for x in mode.split('x'))
        r = w / h
    except (ValueError, ZeroDivisionError):
        return '4:3'
    ratios = {'4:3': 1.3333, '16:10': 1.6, '16:9': 1.7778,
              '21:9 (Ultrawide)': 2.3704, '32:9 (Super Ultrawide)': 3.5556}
    return min(ratios, key=lambda k: abs(r - ratios[k]))

# ---------------------------------------------------------------------------
# Generate ddraw.ini (cnc-ddraw) - identical to the Windows launcher's output
# ---------------------------------------------------------------------------
def ddraw_ini_text(windowed, integer, flt, game_w, game_h):
    if windowed == '1':
        fullscreen, win, border, resizable = 'false', 'true', 'true', 'true'
        w, h = game_w, game_h
    else:
        fullscreen, win, border, resizable = 'true', 'false', 'false', 'false'
        w, h = 0, 0
    boxing = 'true' if integer == '1' else 'false'
    maintas = 'true'
    renderer, d3dfilter, shader = 'auto', '1', r'Shaders\interpolation\catmull-rom-bilinear.glsl'
    renderer, d3dfilter, shader = {
        'sharp': ('auto', '0', r'Shaders\nearest-neighbor.glsl'),
        'smooth': ('auto', '1', r'Shaders\interpolation\catmull-rom-bilinear.glsl'),
        'xbrz': ('opengl', '1', r'Shaders\xbrz\xbrz-freescale-multipass.glsl'),
        'lanczos': ('opengl', '1', r'Shaders\interpolation\lanczos2-sharp.glsl'),
        'jinc2': ('opengl', '1', r'Shaders\interpolation\jinc2-dedither.glsl'),
    }.get(flt, (renderer, d3dfilter, shader))
    v = dict(fullscreen=fullscreen, win=win, w=w, h=h, maintas=maintas, boxing=boxing,
             renderer=renderer, d3dfilter=d3dfilter, shader=shader, border=border, resizable=resizable)
    return ("""; cnc-ddraw config for Beasts and Bumpkins  (auto-generated by bb_launcher.ps1)
; https://github.com/FunkyFr3sh/cnc-ddraw
; The game renders at DisplayWidth/Height (registry); cnc-ddraw upscales it.

[ddraw]
fullscreen={fullscreen}
windowed={win}
width={w}
height={h}
maintas={maintas}
boxing={boxing}
adjmouse=true
vsync=false
singlecpu=true
nonexclusive=true
noactivateapp=true
maxfps=60
minfps=-1
maxgameticks=-1
renderer={renderer}
d3d9_filter={d3dfilter}
shader={shader}
border={border}
resizable={resizable}
flipclear=0
savesettings=0

[BEASTS]
fullscreen={fullscreen}
windowed={win}
width={w}
height={h}
maintas={maintas}
boxing={boxing}
nonexclusive=true
noactivateapp=true
singlecpu=true
adjmouse=true
maxfps=60
minfps=-1
maxgameticks=-1
renderer={renderer}
d3d9_filter={d3dfilter}
shader={shader}
border={border}
resizable={resizable}
flipclear=0
""").format(**v).replace('bb_launcher.ps1', 'bb_launcher.py')

def write_ddraw_ini(gamedir, windowed, integer, flt, game_w, game_h):
    text = ddraw_ini_text(windowed, integer, flt, game_w, game_h)
    with open(os.path.join(gamedir, 'ddraw.ini'), 'w', encoding='ascii', newline='\r\n') as f:
        f.write(text)

# ---------------------------------------------------------------------------
# Apply settings + launch
# ---------------------------------------------------------------------------
def game_running():
    try:
        r = subprocess.run(['pgrep', '-fi', r'beasts\.exe'], stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL)
        return r.returncode == 0
    except OSError:
        return False

def start_game():
    if game_running():
        show_msg('The game is already running. Close it before changing settings.')
        return False
    wine = wine_binary()
    if not wine:
        show_msg('Wine was not found.\n\nInstall Wine with your distribution\'s package manager '
                 '(for example: sudo apt install wine), or set the WINE environment variable '
                 'to the wine binary to use.')
        return False
    gamedir = cfg.get(GD_KEY, '')
    exe = game_exe(gamedir)
    if not exe:
        show_msg('BEASTS.EXE not found in:\n%s' % gamedir)
        return False
    prefix = wine_prefix(gamedir)

    if cfg.get('lang', '') != '':
        want = int(cfg['lang'])
        miss = missing_lang_files(gamedir, want)
        if miss:
            show_msg('%s: missing files / fichiers manquants :\n%s\n\n'
                     'Copy them from a CD of that language into the game folder:\n'
                     'Copiez-les depuis un CD de cette langue dans le dossier du jeu :\n%s'
                     % (lang_name(want), ', '.join(miss), gamedir))
            return False
    lang = resolve_game_language(gamedir)
    if lang is None:
        show_msg('No game language data found in:\n%s\n\nExpected a SPEECHn.BOX + MISTEXTn.BOX '
                 'pair, n = 0 English, 1 German, 2 French, 3 Italian, 4 Spanish.' % gamedir)
        return False
    cfg['lang'] = str(lang)

    if not install_patch(gamedir):
        return False
    try:
        game_w, game_h = (int(x) for x in cfg['res'].split('x'))
    except ValueError:
        game_w, game_h = 640, 480
    try:
        music_ok = initialize_runtime(gamedir, prefix, lang, game_w, game_h)
    except OSError as e:
        show_msg('Could not install the runtime files into the game folder:\n%s' % e)
        return False
    if music_ok is None:
        return False

    exe = game_exe(gamedir)
    set_intro_video(exe, cfg.get('novideo') != '1')
    set_dev_mode(exe, cfg.get('devmode') == '1')
    write_ddraw_ini(gamedir, cfg.get('windowed'), cfg.get('integer'), cfg.get('filter'), game_w, game_h)

    music = cfg.get('nomusic') != '1'
    if music and not music_ok:
        show_msg("Music is enabled, but Wine's own winmm.dll could not be found to pair with "
                 "the music player. The game will start without music.")
        music = False
    music_dir = find_ci(gamedir, 'Music')
    if music and not find_ci(music_dir, 'Track02.ogg'):
        show_msg('Music is enabled but no Music/Track02.ogg was found in your game folder.\n\n'
                 'The patch ships the music player, not the soundtrack. To get in-game music '
                 'without the CD, rip your own audio CD tracks to:\n%s/Music/Track02.ogg ... '
                 'Track08.ogg\n\nThe game will run fine without them (just no background music).'
                 % gamedir)

    save_cfg()
    try:
        log = open(LOG_PATH, 'w')
    except OSError:
        log = subprocess.DEVNULL
    env = wine_env(prefix, music)
    try:
        proc = subprocess.Popen([wine, os.path.basename(exe)], cwd=gamedir, env=env,
                                stdin=subprocess.DEVNULL, stdout=log, stderr=log, start_new_session=True)
    except OSError as e:
        show_msg('Could not start Wine:\n%s' % e)
        return False
    # If the game stops within a few seconds, it failed to start: say why.
    try:
        code = proc.wait(timeout=6)
    except subprocess.TimeoutExpired:
        return True                      # still running: started fine
    if game_running():
        return True                      # wine handed over to an already running wineserver
    show_msg('The game stopped right after starting (Wine exit code %s).\n\n'
             'Last lines of the Wine log (%s):\n\n%s\n\n%s'
             % (code, LOG_PATH, log_tail(), start_hints(env)))
    return False

def log_tail(n=12):
    try:
        with open(LOG_PATH, encoding='utf-8', errors='replace') as f:
            lines = [l.rstrip() for l in f if l.strip() and 'ALSA lib' not in l]
        return '\n'.join(l[:160] for l in lines[-n:]) or '(empty)'
    except OSError:
        return '(no log)'

def start_hints(env):
    text = log_tail(200).lower()
    hints = []
    if 'wine32' in text or 'bad exe format' in text or 'kernel32.dll' in text:
        hints.append('Your Wine cannot run 32-bit programs. Debian/Ubuntu/Mint:\n'
                     '  sudo dpkg --add-architecture i386 && sudo apt update && sudo apt install wine32:i386')
    if 'winmm' in text:
        hints.append('Try again with "Disable music" ticked (the music player could not be loaded).')
    if 'ddraw' in text or 'opengl' in text or 'd3d' in text:
        hints.append('Try another upscale filter (Smooth or Sharp), or Windowed mode.')
    if not hints:
        hints.append('Try with "Disable music" ticked, then with another filter, and keep the log file '
                     'to report the problem.')
    return '\n'.join(hints)

# ---------------------------------------------------------------------------
# GUI (Tkinter)
# ---------------------------------------------------------------------------
FILTERS = [('smooth', 'Smooth (bilinear) - soft'), ('sharp', 'Sharp (pixels, nearest)'),
           ('xbrz', 'xBRZ - sprite smoothing (HD look)'), ('lanczos', 'Lanczos - crisp'),
           ('jinc2', 'jinc2 - removes old-game dithering')]

def short_path(p, n=62):
    """Shorten a long path for display, keeping its start and end."""
    p = p.replace(os.path.expanduser('~'), '~', 1) if p.startswith(os.path.expanduser('~')) else p
    return p if len(p) <= n else p[:n // 2 - 2] + '...' + p[-(n // 2 - 1):]

def browse_for_game(parent):
    from tkinter import filedialog
    f = filedialog.askopenfilename(parent=parent, title='Select your installed BEASTS.EXE',
                                   filetypes=[('Beasts and Bumpkins', ('BEASTS.EXE', 'beasts.exe', '*.EXE', '*.exe')),
                                              ('All files', '*')],
                                   initialdir=cfg.get(GD_KEY) or wine_prefix() or os.path.expanduser('~'))
    return os.path.dirname(f) if f else None

def run_gui():
    global _tk_root
    import tkinter as tk
    from tkinter import ttk, filedialog

    root = tk.Tk()
    _tk_root = root
    root.title('Beasts and Bumpkins - Launcher')
    root.resizable(False, False)
    root.withdraw()

    found = find_game_dir()
    if not found:
        show_msg('Please locate your installed Beasts and Bumpkins.\n\n'
                 'In the next dialog, select BEASTS.EXE in your game folder.')
        found = browse_for_game(root)
        if not found or not game_exe(found):
            show_msg('No valid BEASTS.EXE selected. Exiting.')
            root.destroy()
            return
    cfg[GD_KEY] = found
    save_cfg()
    root.deiconify()

    pad = dict(padx=12, pady=(8, 0), sticky='ew')
    frm = ttk.Frame(root, padding=(0, 0, 0, 12))
    frm.grid(row=0, column=0)
    frm.columnconfigure(0, minsize=460)

    # --- game folder + Wine ---
    gGame = ttk.LabelFrame(frm, text='Game folder', padding=(10, 4))
    gGame.grid(row=0, column=0, **pad)
    gGame.columnconfigure(0, weight=1)
    varGame = tk.StringVar(value=short_path(cfg[GD_KEY], 56))
    varPrefix = tk.StringVar(value='Wine prefix: ' + short_path(wine_prefix(), 49))
    ttk.Label(gGame, textvariable=varGame, width=48).grid(row=0, column=0, sticky='w')
    ttk.Label(gGame, textvariable=varPrefix, foreground='gray35').grid(row=1, column=0, sticky='w')

    def change_game():
        g = browse_for_game(root)
        if g and game_exe(g):
            cfg[GD_KEY] = g
            varGame.set(short_path(g, 56))
            varPrefix.set('Wine prefix: ' + short_path(wine_prefix(), 49))
            save_cfg()
            update_language_list()
        elif g:
            show_msg('That folder has no BEASTS.EXE.')

    def change_prefix():
        d = filedialog.askdirectory(parent=root, title='Select the Wine prefix (folder containing drive_c)',
                                    initialdir=wine_prefix())
        if d:
            cfg['wineprefix'] = d
            varPrefix.set('Wine prefix: ' + short_path(d, 49))
            save_cfg()

    ttk.Button(gGame, text='Change...', command=change_game).grid(row=0, column=1, padx=(6, 0))
    ttk.Button(gGame, text='Prefix...', command=change_prefix).grid(row=1, column=1, padx=(6, 0), pady=(2, 2))

    # --- game language ---
    gLang = ttk.LabelFrame(frm, text='Game language / Langue du jeu', padding=(10, 4))
    gLang.grid(row=1, column=0, **pad)
    ttk.Label(gLang, text='Language:', width=12).grid(row=0, column=0, sticky='w')
    cmbLang = ttk.Combobox(gLang, state='readonly', width=46)
    cmbLang.grid(row=0, column=1, sticky='w', pady=2)

    def update_language_list():
        labels = []
        for n in range(LANG_MAX + 1):
            label = lang_name(n)
            miss = missing_lang_files(cfg[GD_KEY], n)
            if miss:
                label += '  - manque / missing : ' + ', '.join(miss)
            labels.append(label)
        cmbLang['values'] = labels
        cur = resolve_game_language(cfg[GD_KEY])
        cmbLang.current(cur if cur is not None else 0)
    update_language_list()

    # --- resolution ---
    gRes = ttk.LabelFrame(frm, text='Game resolution', padding=(10, 4))
    gRes.grid(row=2, column=0, **pad)
    ttk.Label(gRes, text='Aspect ratio:', width=12).grid(row=0, column=0, sticky='w')
    cmbAspect = ttk.Combobox(gRes, state='readonly', width=46, values=list(ASPECT_DEFS))
    cmbAspect.grid(row=0, column=1, sticky='w', pady=2)
    ttk.Label(gRes, text='Resolution:', width=12).grid(row=1, column=0, sticky='w')
    cmbRes = ttk.Combobox(gRes, state='readonly', width=46)
    cmbRes.grid(row=1, column=1, sticky='w', pady=2)
    ttk.Label(gRes, foreground='gray35', wraplength=420,
              text='640x480 is cleanest. Higher = more map visible, but menus may show minor UI traces.'
              ).grid(row=2, column=0, columnspan=2, sticky='w', pady=(4, 2))

    def update_resolution_list(*_):
        lst = ASPECT_DEFS.get(cmbAspect.get())
        if not lst:
            return
        cmbRes['values'] = [m + ('  (recommended)' if m == '640x480' else '') for m in lst]
        cmbRes.current(lst.index(cfg['res']) if cfg['res'] in lst else 0)
    cmbAspect.bind('<<ComboboxSelected>>', update_resolution_list)
    if cfg.get('aspect') not in ASPECT_DEFS or cfg['res'] not in ASPECT_DEFS[cfg['aspect']]:
        cfg['aspect'] = guess_aspect(cfg['res'])
    cmbAspect.set(cfg['aspect'])
    update_resolution_list()

    # --- filter ---
    gFilter = ttk.LabelFrame(frm, text='Upscale quality (filter)', padding=(10, 4))
    gFilter.grid(row=3, column=0, **pad)
    ttk.Label(gFilter, text='Filter:', width=12).grid(row=0, column=0, sticky='w')
    cmbFilter = ttk.Combobox(gFilter, state='readonly', width=46, values=[t for _, t in FILTERS])
    cmbFilter.grid(row=0, column=1, sticky='w', pady=2)
    keys = [k for k, _ in FILTERS]
    cmbFilter.current(keys.index(cfg['filter']) if cfg.get('filter') in keys else 0)

    # --- extra options ---
    gExtra = ttk.LabelFrame(frm, text='Options', padding=(10, 4))
    gExtra.grid(row=4, column=0, **pad)
    opts = [('windowed', 'Windowed mode (window instead of fullscreen)'),
            ('integer', 'Integer scaling (sharp pixels)'),
            ('novideo', 'Disable intro videos (EA logo and intro)'),
            ('nomusic', 'Disable music'),
            ('devmode', 'Developer mode (q = objects/FPS overlay)')]
    checks = {}
    for i, (k, text) in enumerate(opts):
        checks[k] = tk.BooleanVar(value=cfg.get(k) == '1')
        ttk.Checkbutton(gExtra, text=text, variable=checks[k]).grid(row=i, column=0, sticky='w', pady=1)

    # --- buttons ---
    bar = ttk.Frame(frm)
    bar.grid(row=5, column=0, padx=12, pady=(12, 0), sticky='e')

    def read_gui():
        cfg['aspect'] = cmbAspect.get()
        sel = cmbRes.get().strip().split(' ')[0]
        if 'x' in sel:
            cfg['res'] = sel
        for k, v in checks.items():
            cfg[k] = '1' if v.get() else '0'
        cfg['filter'] = keys[max(cmbFilter.current(), 0)]
        if cmbLang.current() >= 0:
            cfg['lang'] = str(cmbLang.current())

    def play():
        read_gui()
        try:
            ok = start_game()
        except Exception:                # never fail silently: show and log the error
            import traceback
            tb = traceback.format_exc()
            try:
                with open(LOG_PATH, 'a') as f:
                    f.write('\n--- launcher error ---\n' + tb)
            except OSError:
                pass
            show_msg('The launcher ran into an error:\n\n%s\n(details in %s)' % (tb.strip().splitlines()[-1], LOG_PATH))
            return
        if ok:
            root.destroy()

    import tkinter.font as tkfont
    bold = tkfont.nametofont('TkDefaultFont').copy()
    bold.configure(weight='bold')
    style = ttk.Style(root)
    style.configure('Play.TButton', font=bold)
    ttk.Button(bar, text='Play', style='Play.TButton', width=14, command=play).grid(row=0, column=0, ipady=4)
    ttk.Button(bar, text='Close', width=8, command=root.destroy).grid(row=0, column=1, padx=(8, 0), ipady=4)

    root.mainloop()

# ---------------------------------------------------------------------------
def main(argv):
    load_cfg()
    if '--play' in argv[1:]:
        if not cfg.get(GD_KEY) or not game_exe(cfg[GD_KEY]):
            found = find_game_dir()
            if not found:
                show_msg('Game folder unknown: run the launcher once without --play.')
                return 1
            cfg[GD_KEY] = found
        return 0 if start_game() else 1
    try:
        import tkinter  # noqa: F401
    except ImportError:
        print('Tkinter is not installed. Install it with your package manager, e.g.\n'
              '  Debian/Ubuntu: sudo apt install python3-tk\n'
              '  Fedora:        sudo dnf install python3-tkinter\n'
              '  Arch:          sudo pacman -S tk\n'
              'or start the game with the saved settings:  %s --play' % argv[0], file=sys.stderr)
        return 1
    run_gui()
    return 0

if __name__ == '__main__':
    sys.exit(main(sys.argv))

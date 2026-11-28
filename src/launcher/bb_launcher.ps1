# Beasts and Bumpkins - modernization patch launcher (multilingual game data).
# Game language is detected from the data files in the game folder; each
# language needs its SPEECHn.BOX + MISTEXTn.BOX pair (n = registry 'Language'):
#   0 = English   1 = German   2 = French (also plays INTROF.VID)
#   3 = Italian   4 = Spanish
# Run under Windows PowerShell 5.1 (powershell.exe) for WinForms/Drawing.
#
# Layout (GitHub release):
#   BeastsLauncher.exe         <- tiny native launcher (runs this script)
#   data\
#     bb_launcher.ps1          <- this file
#     beasts.bbp               <- binary diff (pristine BEASTS.EXE -> patched)
#     ddraw.dll, ddraw.ini, Shaders\   <- cnc-ddraw (fullscreen upscaling)
#     winmm.dll                <- CD-less OGG music proxy
#
# This script:
#   - Locates the user's own installed Beasts and Bumpkins.
#   - On first run: backs up BEASTS.EXE and applies beasts.bbp (verified by MD5).
#   - Copies the runtime files (cnc-ddraw, winmm) into the game folder.
#   - Self-configures the registry; lets the user pick aspect ratio + render
#     resolution, upscale filter, windowed/integer modes, and toggles for the
#     intro videos, music, and developer mode. cnc-ddraw upscales to fullscreen.

$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# --- folders -----------------------------------------------------------------
# $dir = this script's folder (the "data" folder shipped with the patch).
$dir = $PSScriptRoot
if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$bbp = Join-Path $dir 'beasts.bbp'

function Show-Msg([string]$text, [string]$title = 'Beasts and Bumpkins') {
    [System.Windows.Forms.MessageBox]::Show($text, $title) | Out-Null
}
function Show-Ask([string]$text, [string]$title = 'Beasts and Bumpkins') {
    return ([System.Windows.Forms.MessageBox]::Show($text, $title,
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question) -eq 'Yes')
}

# ---------------------------------------------------------------------------
# Settings persistence (simple key=value file, stored next to this script)
# ---------------------------------------------------------------------------
$cfgPath = Join-Path $dir 'bb_launcher.cfg'
$cfg = @{
    gamedir = ''; res = '640x480'; aspect = ''; windowed = '0'; integer = '0';
    filter = 'smooth'; novideo = '0'; nomusic = '0'; devmode = '0'; lang = ''
}
if (Test-Path $cfgPath) {
    foreach ($line in Get-Content $cfgPath) {
        if ($line -match '^\s*([^=]+?)\s*=\s*(.*)$') { $cfg[$matches[1]] = $matches[2].Trim() }
    }
}
if (-not $cfg.res) { $cfg.res = '640x480' }
function Save-Cfg {
    $lines = $cfg.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }
    Set-Content -Path $cfgPath -Value $lines -Encoding ASCII
}

# ---------------------------------------------------------------------------
# Binary patch (.bbp / BBPATCH1) helpers
# ---------------------------------------------------------------------------
function Get-BbpInfo([string]$path) {
    # returns @{ srcSize; srcMd5(hex); tgtSize; tgtMd5(hex) } or $null
    try { $p = [System.IO.File]::ReadAllBytes($path) } catch { return $null }
    if ($p.Length -lt 56) { return $null }
    if ([System.Text.Encoding]::ASCII.GetString($p,0,8) -ne 'BBPATCH1') { return $null }
    $hex = { param($b,$o) ($b[$o..($o+15)] | ForEach-Object { $_.ToString('x2') }) -join '' }
    return @{
        srcSize = [BitConverter]::ToUInt32($p, 8)
        srcMd5  = (& $hex $p 12)
        tgtSize = [BitConverter]::ToUInt32($p, 28)
        tgtMd5  = (& $hex $p 32)
    }
}

function Apply-BinaryPatch([string]$SourcePath, [string]$PatchPath, [string]$OutPath) {
    $script:BBPatchError = $null
    try {
        $src   = [System.IO.File]::ReadAllBytes($SourcePath)
        $patch = [System.IO.File]::ReadAllBytes($PatchPath)
    } catch { $script:BBPatchError = "read failed: $($_.Exception.Message)"; return $false }

    if ([System.Text.Encoding]::ASCII.GetString($patch,0,8) -ne 'BBPATCH1') {
        $script:BBPatchError = 'bad patch magic'; return $false }

    $md5 = [System.Security.Cryptography.MD5]::Create()
    $o = 8
    $srcSize = [BitConverter]::ToUInt32($patch, $o); $o += 4
    $srcMd5  = New-Object byte[] 16; [Array]::Copy($patch, $o, $srcMd5, 0, 16); $o += 16
    $tgtSize = [BitConverter]::ToUInt32($patch, $o); $o += 4
    $tgtMd5  = New-Object byte[] 16; [Array]::Copy($patch, $o, $tgtMd5, 0, 16); $o += 16

    if ($src.Length -ne $srcSize) {
        $script:BBPatchError = "source size mismatch (have $($src.Length), need $srcSize)"; return $false }
    if (-not [System.Linq.Enumerable]::SequenceEqual([byte[]]($md5.ComputeHash($src)), [byte[]]$srcMd5)) {
        $script:BBPatchError = 'source MD5 mismatch (wrong or already-patched BEASTS.EXE)'; return $false }

    $out = New-Object System.IO.MemoryStream
    $n = $patch.Length
    try {
        while ($o -lt $n) {
            $op = $patch[$o]; $o++
            if ($op -eq 1) {
                if ($o + 8 -gt $n) { throw 'COPY header past end of patch' }
                $off = [BitConverter]::ToUInt32($patch, $o); $o += 4
                $len = [BitConverter]::ToUInt32($patch, $o); $o += 4
                if ([long]$off + [long]$len -gt $src.Length) { throw 'COPY range past end of source' }
                $out.Write($src, $off, $len)
            } elseif ($op -eq 2) {
                if ($o + 4 -gt $n) { throw 'ADD header past end of patch' }
                $len = [BitConverter]::ToUInt32($patch, $o); $o += 4
                if ([long]$o + [long]$len -gt $n) { throw 'ADD data past end of patch' }
                $out.Write($patch, $o, $len); $o += $len
            } else { throw "bad op $op at offset $($o-1)" }
        }
    } catch {
        $script:BBPatchError = "corrupt patch: $($_.Exception.Message)"; $out.Dispose(); return $false
    }
    $result = $out.ToArray(); $out.Dispose()
    if ($result.Length -ne $tgtSize) {
        $script:BBPatchError = "target size mismatch"; return $false }
    if (-not [System.Linq.Enumerable]::SequenceEqual([byte[]]($md5.ComputeHash($result)), [byte[]]$tgtMd5)) {
        $script:BBPatchError = 'target MD5 mismatch (patch did not apply cleanly)'; return $false }
    # atomic write: temp file then replace, so an interrupted write can never truncate the target
    $tmp = $OutPath + '.bbtmp'
    try {
        [System.IO.File]::WriteAllBytes($tmp, $result)
        if (Test-Path -LiteralPath $OutPath) { [System.IO.File]::Delete($OutPath) }
        [System.IO.File]::Move($tmp, $OutPath)
    } catch {
        $script:BBPatchError = "write failed: $($_.Exception.Message)"
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        return $false
    }
    return $true
}

function Test-PatchedSignature([string]$exe) {
    # our patched build carries the .bbfix code cave; its first byte at file 0xE0050 is 0xC7
    try {
        $fs = [System.IO.File]::Open($exe, 'Open', 'Read')
        try { [void]$fs.Seek(0xE0050, 'Begin'); return ($fs.ReadByte() -eq 0xC7) }
        finally { $fs.Close() }
    } catch { return $false }
}

function Get-FileMd5([string]$path) {
    try {
        $md5 = [System.Security.Cryptography.MD5]::Create()
        $bytes = [System.IO.File]::ReadAllBytes($path)
        return (($md5.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '')
    } catch { return $null }
}

# ---------------------------------------------------------------------------
# Locate the user's game install (folder containing BEASTS.EXE)
# ---------------------------------------------------------------------------
function Find-GameDir {
    # 1) saved choice
    if ($cfg.gamedir -and (Test-Path (Join-Path $cfg.gamedir 'BEASTS.EXE'))) { return $cfg.gamedir }
    # 2) registry written by the original installer
    $k = 'HKCU:\Software\Worldweaver Productions\Beasts and Bumpkins'
    $drv = (Get-ItemProperty $k 'InstallDrive' -ErrorAction SilentlyContinue).InstallDrive
    $idr = (Get-ItemProperty $k 'InstallDir'   -ErrorAction SilentlyContinue).InstallDir
    if ($drv -and $idr) {
        $cand = ($drv.TrimEnd('\') + $idr)
        if (Test-Path (Join-Path $cand 'BEASTS.EXE')) { return $cand }
    }
    # 3) common install paths
    foreach ($c in @(
        'C:\Program Files (x86)\Beasts and Bumpkins', 'C:\Program Files\Beasts and Bumpkins',
        'C:\Beasts and Bumpkins', 'C:\Games\Beasts and Bumpkins',
        'C:\WORLDWEA\BEASTS', 'C:\BEASTS')) {
        if (Test-Path (Join-Path $c 'BEASTS.EXE')) { return $c }
    }
    return $null
}

# ---------------------------------------------------------------------------
# Game language (which SPEECHn.BOX / MISTEXTn.BOX pair is present)
# ---------------------------------------------------------------------------
# Language indexes as used by BEASTS.EXE (registry value 'Language'): the game
# switches on 0..4 to load eng/ger/fre/ita/spa sound banks, and reads
# strings<n>.txt from MISC.BOX (which holds all five). Only French has its own
# intro video (INTROF.VID); the other languages play INTRO.VID.
$langNames = @{ 0 = 'English'; 1 = 'Deutsch'; 2 = 'Francais'; 3 = 'Italiano'; 4 = 'Espanol' }
$langCultures = @{ 'en' = 0; 'de' = 1; 'fr' = 2; 'it' = 3; 'es' = 4 }
$langMax = 4
function Get-LangName([int]$n) {
    if ($langNames.ContainsKey($n)) { return "$($langNames[$n]) ($n)" }
    return "Language $n"
}

function Get-MissingLangFiles([string]$gameDir, [int]$n) {
    # names of the per-language files that are absent for language n
    $miss = @()
    foreach ($f in @("SPEECH$n.BOX", "MISTEXT$n.BOX")) {
        if (-not $gameDir -or -not (Test-Path (Join-Path $gameDir $f))) { $miss += $f }
    }
    return $miss
}

function Get-AvailableLanguages([string]$gameDir) {
    # returns sorted list of language indexes n for which speechN.box AND mistextN.box exist
    $res = @()
    if (-not $gameDir -or -not (Test-Path $gameDir)) { return @() }
    for ($n = 0; $n -le $langMax; $n++) {
        if (@(Get-MissingLangFiles $gameDir $n).Count -eq 0) { $res += $n }
    }
    return $res   # callers wrap with @() to always get a flat array
}

function Resolve-GameLanguage([string]$gameDir) {
    # 1) saved choice if still valid; 2) the Windows display language if its data
    # is installed; 3) a localized (non-English) language if present (a localized
    # CD normally ships only its own language); 4) English.
    $avail = @(Get-AvailableLanguages $gameDir)
    if ($avail.Count -eq 0) { return $null }
    if ($cfg.lang -ne '' -and $cfg.lang -ne $null) {
        $saved = [int]$cfg.lang
        if ($avail -contains $saved) { return $saved }
    }
    $ui = ''
    try { $ui = [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName } catch {}
    if ($ui -and $langCultures.ContainsKey($ui) -and ($avail -contains $langCultures[$ui])) {
        return $langCultures[$ui]
    }
    $nonEn = @($avail | Where-Object { $_ -ne 0 })
    if ($nonEn.Count -gt 0) { return $nonEn[0] }
    return $avail[0]
}

function Browse-ForGame {
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = 'Select your installed BEASTS.EXE'
    $ofd.Filter = 'Beasts and Bumpkins (BEASTS.EXE)|BEASTS.EXE|All executables (*.exe)|*.exe'
    if ($ofd.ShowDialog() -eq 'OK') { return (Split-Path -Parent $ofd.FileName) }
    return $null
}

# ---------------------------------------------------------------------------
# First-run patch + runtime install into the game folder
# ---------------------------------------------------------------------------
function Install-Patch([string]$gameDir) {
    $exe = Join-Path $gameDir 'BEASTS.EXE'
    if (-not (Test-Path $bbp)) { Show-Msg "Patch file 'beasts.bbp' is missing from the data folder."; return $false }
    $info = Get-BbpInfo $bbp
    if (-not $info) { Show-Msg "The patch file 'beasts.bbp' is invalid."; return $false }

    $curMd5  = Get-FileMd5 $exe
    $curSize = (Get-Item $exe).Length

    if ($curMd5 -eq $info.tgtMd5) {
        return $true   # exactly the patched build already
    }
    if ($curMd5 -eq $info.srcMd5) {
        # pristine original -> back up and apply
        $backup = Join-Path $gameDir 'BEASTS_original.exe'
        if (-not (Test-Path $backup)) {
            try { Copy-Item $exe $backup -ErrorAction Stop } catch {
                Show-Msg "Could not create a backup (BEASTS_original.exe):`n$($_.Exception.Message)"; return $false }
        }
        if (Apply-BinaryPatch $exe $bbp $exe) { return $true }
        Show-Msg "Failed to apply the patch:`n$script:BBPatchError"
        return $false
    }
    if ($curSize -eq $info.tgtSize -and (Test-PatchedSignature $exe)) {
        # our patched build (launcher toggles for intro/dev mode may be flipped) - fine
        return $true
    }
    # unknown build
    $msg = "Your BEASTS.EXE is an unrecognized version (its checksum matches " +
           "neither the supported original nor the patched build).`n`n" +
           "Continue anyway? The fullscreen wrapper and music will still be installed, " +
           "but the executable bug-fixes will be skipped."
    return (Show-Ask $msg)
}

function Initialize-Runtime([string]$gameDir, [int]$lang) {
    # registry (paths + install location)
    $k = 'HKCU:\Software\Worldweaver Productions\Beasts and Bumpkins'
    New-Item -Path $k -Force | Out-Null
    Set-ItemProperty $k 'Speech'      "$gameDir\speech$lang.box"  -Type String
    Set-ItemProperty $k 'Video'       "$gameDir\video.box"    -Type String
    Set-ItemProperty $k 'Missions'    "$gameDir\missions.box" -Type String
    Set-ItemProperty $k 'MissionText' "$gameDir\mistext$lang.box" -Type String
    Set-ItemProperty $k 'Audio'       "$gameDir\audio.box"    -Type String
    Set-ItemProperty $k 'Misc'        "$gameDir\misc.box"     -Type String
    Set-ItemProperty $k 'Working'     "$gameDir\"             -Type String
    Set-ItemProperty $k 'CD'          "$gameDir\"             -Type String
    # split into drive/root + relative dir without assuming a "X:\" path (handles UNC too)
    $root  = [System.IO.Path]::GetPathRoot($gameDir)        # 'C:\'  or  '\\server\share\'
    $drive = $root.TrimEnd('\')                             # 'C:'   or  '\\server\share'
    $sub   = $gameDir.Substring($root.Length).Trim('\')     # 'Games\BB'
    $instDir = ('\' + $sub).TrimEnd('\') + '\'              # '\Games\BB\'  (or '\' at root)
    Set-ItemProperty $k 'InstallDrive' $drive   -Type String
    Set-ItemProperty $k 'InstallDir'   $instDir -Type String
    Set-ItemProperty $k 'Link'        ''   -Type String
    Set-ItemProperty $k 'Installed'   1    -Type DWord
    Set-ItemProperty $k 'Language'    $lang -Type DWord

    # remove any Windows compatibility shim (conflicts with the ddraw wrapper)
    $L = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Layers'
    Remove-ItemProperty -Path $L -Name (Join-Path $gameDir 'BEASTS.EXE') -ErrorAction SilentlyContinue

    # cnc-ddraw runtime: ddraw.dll + Shaders (ddraw.ini is generated per-launch)
    foreach ($f in @('ddraw.dll')) {
        $s = Join-Path $dir $f
        if (Test-Path $s) { Copy-Item $s (Join-Path $gameDir $f) -Force }
    }
    if (Test-Path (Join-Path $dir 'Shaders')) {
        Copy-Item (Join-Path $dir 'Shaders') $gameDir -Recurse -Force
    }

    # music helper DLLs in the game folder:
    #   winmm_music.dll = our OGG proxy (canonical copy, from data\winmm.dll)
    #   winmm_orig.dll  = the plain system winmm (so the proxy can forward / so
    #                     "music off" can fall back to silence without hanging)
    $wmSrc   = Join-Path $dir 'winmm.dll'
    $wmMusic = Join-Path $gameDir 'winmm_music.dll'
    if ((Test-Path $wmSrc) -and (-not (Test-Path $wmMusic))) { Copy-Item $wmSrc $wmMusic -Force }
    $wmOrig = Join-Path $gameDir 'winmm_orig.dll'
    # A game folder shared with Linux may hold Wine's winmm.dll here (put there by
    # the Linux launcher): it does not work on Windows, so put the system copy back.
    if ((-not (Test-Path $wmOrig)) -or (Test-WineDll $wmOrig)) {
        $sys = Join-Path $env:WINDIR 'SysWOW64\winmm.dll'
        if (-not (Test-Path $sys)) { $sys = Join-Path $env:WINDIR 'System32\winmm.dll' }
        Copy-Item $sys $wmOrig -Force
    }
}

# Wine's own DLLs carry the text "Wine builtin DLL" / "Wine placeholder DLL" at offset 0x40.
function Test-WineDll([string]$path) {
    try {
        $fs = [System.IO.File]::OpenRead($path)
        try {
            $b = New-Object byte[] 0x60
            [void]$fs.Read($b, 0, $b.Length)
        } finally { $fs.Dispose() }
        $t = [System.Text.Encoding]::ASCII.GetString($b, 0x40, 20)
        return ($t.StartsWith('Wine builtin DLL') -or $t.StartsWith('Wine placeholder DLL'))
    } catch { return $false }
}

# ---------------------------------------------------------------------------
# Per-launch toggles operating on the game folder's BEASTS.EXE
# ---------------------------------------------------------------------------
function Set-GameResolution([int]$w, [int]$h) {
    $k = 'HKCU:\Software\Worldweaver Productions\Beasts and Bumpkins'
    Set-ItemProperty $k 'DisplayWidth'  $w -Type DWord
    Set-ItemProperty $k 'DisplayHeight' $h -Type DWord
}

function Set-Music([string]$gameDir, [bool]$enabled) {
    $wm      = Join-Path $gameDir 'winmm.dll'
    $wmMusic = Join-Path $gameDir 'winmm_music.dll'
    $wmOrig  = Join-Path $gameDir 'winmm_orig.dll'
    try {
        if ($enabled) {
            if (Test-Path $wmMusic) { Copy-Item $wmMusic $wm -Force -ErrorAction Stop }
        } else {
            if (Test-Path $wmOrig)  { Copy-Item $wmOrig  $wm -Force -ErrorAction Stop }
        }
    } catch { Show-Msg "Could not switch music (winmm.dll in use?):`n$($_.Exception.Message)" }
}

# intro splash videos on/off: 55-byte patch at file 0xA59F (NOPs the two
# `call 0x432df0` that play ealogo.vid + intro.vid, keeps ebx=0 / ebp=1)
function Set-IntroVideo([string]$exe, [bool]$enabled) {
    $off = 42399
    $orig = [byte[]](0x68,0x74,0x4b,0x48,0x00,0xb9,0xc8,0xeb,0x4e,0x00,0xe8,0x42,0x7c,0x02,0x00,
                     0x8b,0x0d,0x64,0x42,0x48,0x00,0x83,0xf9,0x02,0x75,0x07,0x68,0x68,0x4b,0x48,
                     0x00,0xeb,0x05,0x68,0x5c,0x4b,0x48,0x00,0xb9,0xc8,0xeb,0x4e,0x00,0x33,0xdb,
                     0xbd,0x01,0x00,0x00,0x00,0xe8,0x1a,0x7c,0x02,0x00)
    $patch = New-Object byte[] 55
    $head  = [byte[]](0x33,0xdb,0xbd,0x01,0x00,0x00,0x00)
    [Array]::Copy($head, $patch, 7)
    for ($i = 7; $i -lt 55; $i++) { $patch[$i] = 0x90 }
    try {
        $fs = [System.IO.File]::Open($exe, 'Open', 'ReadWrite')
        try {
            [void]$fs.Seek($off, 'Begin')
            $cur = New-Object byte[] 55; [void]$fs.Read($cur, 0, 55)
            $mO = $true; $mP = $true
            for ($i = 0; $i -lt 55; $i++) {
                if ($cur[$i] -ne $orig[$i])  { $mO = $false }
                if ($cur[$i] -ne $patch[$i]) { $mP = $false }
            }
            if (-not ($mO -or $mP)) { return }   # unknown version: leave video as-is
            $target = if ($enabled) { $orig } else { $patch }
            $need   = if ($enabled) { -not $mO } else { -not $mP }
            if ($need) { [void]$fs.Seek($off, 'Begin'); $fs.Write($target, 0, 55) }
        } finally { $fs.Close() }
    } catch { Show-Msg "Could not change the intro-video setting (BEASTS.EXE in use?):`n$($_.Exception.Message)" }
}

# developer mode on/off: 5-byte hook at file 0xA590 (needs the .bbfix cave present)
function Set-DevMode([string]$exe, [bool]$enabled) {
    $off  = 42384
    $on   = [byte[]](0xE9,0xBB,0x40,0x31,0x00)
    $orig = [byte[]](0xB9,0xE8,0x90,0x55,0x00)
    try {
        $fs = [System.IO.File]::Open($exe, 'Open', 'ReadWrite')
        try {
            [void]$fs.Seek(0xE0050, 'Begin')
            if ($fs.ReadByte() -ne 0xC7) { return }   # no cave -> dev mode unavailable
            [void]$fs.Seek($off, 'Begin')
            $cur = New-Object byte[] 5; [void]$fs.Read($cur, 0, 5)
            $mOn = $true; $mOff = $true
            for ($i = 0; $i -lt 5; $i++) {
                if ($cur[$i] -ne $on[$i])   { $mOn  = $false }
                if ($cur[$i] -ne $orig[$i]) { $mOff = $false }
            }
            if (-not ($mOn -or $mOff)) { return }
            $target = if ($enabled) { $on } else { $orig }
            $need   = if ($enabled) { -not $mOn } else { -not $mOff }
            if ($need) { [void]$fs.Seek($off, 'Begin'); $fs.Write($target, 0, 5) }
        } finally { $fs.Close() }
    } catch { Show-Msg "Could not change developer mode (BEASTS.EXE in use?):`n$($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
# Aspect ratios + preset GAME-resolution lists
# ---------------------------------------------------------------------------
$aspectDefs = [ordered]@{
    '4:3'                    = @('640x480','800x600','1024x768','1152x864','1280x960','1400x1050','1600x1200')
    '16:10'                  = @('1280x768','1280x800','1440x900','1680x1050','1920x1200','2560x1600')
    '16:9'                   = @('1280x720','1366x768','1600x900','1920x1080','2560x1440','3200x1800','3840x2160')
    '21:9 (Ultrawide)'       = @('2560x1080','3440x1440','3840x1600','5120x2160')
    '32:9 (Super Ultrawide)' = @('3840x1080','5120x1440')
}
function Guess-Aspect([string]$mode) {
    foreach ($k in $aspectDefs.Keys) { if ($aspectDefs[$k] -contains $mode) { return $k } }
    $p = $mode -split 'x'
    if ($p.Count -ne 2 -or [int]$p[1] -eq 0) { return '4:3' }
    $r = [double]$p[0] / [double]$p[1]
    $best = '4:3'; $bestD = 999.0
    $ratios = @{ '4:3'=1.3333; '16:10'=1.6; '16:9'=1.7778; '21:9 (Ultrawide)'=2.3704; '32:9 (Super Ultrawide)'=3.5556 }
    foreach ($k in $ratios.Keys) { $d = [math]::Abs($r - $ratios[$k]); if ($d -lt $bestD) { $bestD = $d; $best = $k } }
    return $best
}
if (-not $cfg.aspect -or -not $aspectDefs.Contains($cfg.aspect) -or -not ($aspectDefs[$cfg.aspect] -contains $cfg.res)) {
    $cfg.aspect = Guess-Aspect $cfg.res
}

# ---------------------------------------------------------------------------
# Generate ddraw.ini (cnc-ddraw) from current choices, into the game folder
# ---------------------------------------------------------------------------
function Write-DdrawIni([string]$gameDir, $windowed, $integer, $filter, $gameW, $gameH) {
    if ($windowed -eq '1') {
        $fullscreen = 'false'; $win = 'true';  $border = 'true';  $resizable = 'true'
        $w = $gameW; $h = $gameH
    } else {
        $fullscreen = 'true';  $win = 'false'; $border = 'false'; $resizable = 'false'
        $w = 0; $h = 0
    }
    $boxing  = if ($integer -eq '1') { 'true' } else { 'false' }
    $maintas = 'true'
    $renderer = 'auto'; $d3dfilter = '1'; $shader = 'Shaders\interpolation\catmull-rom-bilinear.glsl'
    switch ($filter) {
        'sharp'   { $renderer = 'auto';   $d3dfilter = '0'; $shader = 'Shaders\nearest-neighbor.glsl' }
        'smooth'  { $renderer = 'auto';   $d3dfilter = '1'; $shader = 'Shaders\interpolation\catmull-rom-bilinear.glsl' }
        'xbrz'    { $renderer = 'opengl'; $d3dfilter = '1'; $shader = 'Shaders\xbrz\xbrz-freescale-multipass.glsl' }
        'lanczos' { $renderer = 'opengl'; $d3dfilter = '1'; $shader = 'Shaders\interpolation\lanczos2-sharp.glsl' }
        'jinc2'   { $renderer = 'opengl'; $d3dfilter = '1'; $shader = 'Shaders\interpolation\jinc2-dedither.glsl' }
    }
    $ini = @"
; cnc-ddraw config for Beasts and Bumpkins  (auto-generated by bb_launcher.ps1)
; https://github.com/FunkyFr3sh/cnc-ddraw
; The game renders at DisplayWidth/Height (registry); cnc-ddraw upscales it.

[ddraw]
fullscreen=$fullscreen
windowed=$win
width=$w
height=$h
maintas=$maintas
boxing=$boxing
adjmouse=true
vsync=false
singlecpu=true
nonexclusive=true
noactivateapp=true
maxfps=60
minfps=-1
maxgameticks=-1
renderer=$renderer
d3d9_filter=$d3dfilter
shader=$shader
border=$border
resizable=$resizable
flipclear=0
savesettings=0

[BEASTS]
fullscreen=$fullscreen
windowed=$win
width=$w
height=$h
maintas=$maintas
boxing=$boxing
nonexclusive=true
noactivateapp=true
singlecpu=true
adjmouse=true
maxfps=60
minfps=-1
maxgameticks=-1
renderer=$renderer
d3d9_filter=$d3dfilter
shader=$shader
border=$border
resizable=$resizable
flipclear=0
"@
    Set-Content -Path (Join-Path $gameDir 'ddraw.ini') -Value $ini -Encoding ASCII
}

# ---------------------------------------------------------------------------
# Apply settings + launch
# ---------------------------------------------------------------------------
function Start-Game {
    if (Get-Process BEASTS -ErrorAction SilentlyContinue) {
        Show-Msg "The game is already running. Close it before changing settings."; return $false
    }
    $gameDir = $cfg.gamedir
    $exe = Join-Path $gameDir 'BEASTS.EXE'
    if (-not (Test-Path $exe)) { Show-Msg "BEASTS.EXE not found in:`n$gameDir"; return $false }

    if ($cfg.lang -ne '' -and $cfg.lang -ne $null) {
        $want = [int]$cfg.lang
        $miss = @(Get-MissingLangFiles $gameDir $want)
        if ($miss.Count -gt 0) {
            $list = $miss -join ', '
            Show-Msg ("$(Get-LangName $want): missing files / fichiers manquants :`n$list`n`n" +
                      "Copy them from a CD of that language into the game folder:`n" +
                      "Copiez-les depuis un CD de cette langue dans le dossier du jeu :`n$gameDir")
            return $false
        }
    }
    $lang = Resolve-GameLanguage $gameDir
    if ($lang -eq $null) {
        Show-Msg ("No game language data found in:`n$gameDir`n`n" +
                  "Expected a SPEECHn.BOX + MISTEXTn.BOX pair, n = 0 English, " +
                  "1 German, 2 French, 3 Italian, 4 Spanish.")
        return $false
    }
    $cfg.lang = "$lang"

    if (-not (Install-Patch $gameDir)) { return $false }
    Initialize-Runtime $gameDir $lang

    $rparts = $cfg.res -split 'x'
    $gameW = [int]$rparts[0]; $gameH = [int]$rparts[1]
    Set-GameResolution $gameW $gameH

    Set-Music      $gameDir ($cfg.nomusic -ne '1')
    Set-IntroVideo $exe     ($cfg.novideo -ne '1')
    Set-DevMode    $exe     ($cfg.devmode -eq '1')

    Write-DdrawIni $gameDir $cfg.windowed $cfg.integer $cfg.filter $gameW $gameH

    # optional music heads-up (we ship the player, not the copyrighted tracks)
    $musicDir = Join-Path $gameDir 'Music'
    if (($cfg.nomusic -ne '1') -and -not (Test-Path (Join-Path $musicDir 'Track02.ogg'))) {
        Show-Msg ("Music is enabled but no Music\Track02.ogg was found in your game folder.`n`n" +
                  "The patch ships the music player, not the soundtrack. To get in-game music " +
                  "without the CD, rip your own audio CD tracks to:`n$musicDir\Track02.ogg ... Track08.ogg`n`n" +
                  "The game will run fine without them (just no background music).")
    }

    Save-Cfg
    Start-Process -FilePath $exe -WorkingDirectory $gameDir
    return $true
}

# ---------------------------------------------------------------------------
# Resolve game folder up front (prompt once if needed)
# ---------------------------------------------------------------------------
$found = Find-GameDir
if (-not $found) {
    Show-Msg ("Please locate your installed Beasts and Bumpkins.`n`n" +
              "In the next dialog, select BEASTS.EXE in your game folder.")
    $found = Browse-ForGame
    if (-not $found -or -not (Test-Path (Join-Path $found 'BEASTS.EXE'))) {
        Show-Msg "No valid BEASTS.EXE selected. Exiting."; return
    }
}
$cfg.gamedir = $found
Save-Cfg

# ---------------------------------------------------------------------------
# GUI
# ---------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Beasts and Bumpkins - Launcher'
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.ClientSize = New-Object System.Drawing.Size(460, 534)
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

function New-Group($text, $x, $y, $w, $h) {
    $g = New-Object System.Windows.Forms.GroupBox
    $g.Text = $text; $g.Location = New-Object System.Drawing.Point($x, $y)
    $g.Size = New-Object System.Drawing.Size($w, $h); $form.Controls.Add($g); return $g
}
function New-Check($parent, $text, $x, $y, $checked) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text; $c.Location = New-Object System.Drawing.Point($x, $y)
    $c.AutoSize = $true; $c.Checked = $checked; $parent.Controls.Add($c); return $c
}
function New-Label($parent, $text, $x, $y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y)
    $l.AutoSize = $true; $parent.Controls.Add($l); return $l
}

# --- game folder ---
$gGame = New-Group 'Game folder' 12 8 436 58
$lblGame = New-Label $gGame $cfg.gamedir 16 24
$lblGame.MaximumSize = New-Object System.Drawing.Size(330, 28)
$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = 'Change...'; $btnBrowse.Location = New-Object System.Drawing.Point(350, 20)
$btnBrowse.Size = New-Object System.Drawing.Size(72, 26)
$gGame.Controls.Add($btnBrowse)
$btnBrowse.Add_Click({
    $g = Browse-ForGame
    if ($g -and (Test-Path (Join-Path $g 'BEASTS.EXE'))) {
        $cfg.gamedir = $g; $lblGame.Text = $g; Save-Cfg
        Update-LanguageList
    } elseif ($g) { Show-Msg "That folder has no BEASTS.EXE." }
})

# --- game language ---
$gLang = New-Group 'Game language / Langue du jeu' 12 72 436 56
New-Label $gLang 'Language:' 16 26 | Out-Null
$cmbLang = New-Object System.Windows.Forms.ComboBox
$cmbLang.DropDownStyle = 'DropDownList'
$cmbLang.Location = New-Object System.Drawing.Point(110, 23)
$cmbLang.Size = New-Object System.Drawing.Size(310, 24)
$cmbLang.DropDownWidth = 420
$gLang.Controls.Add($cmbLang)
$script:langValues = @()
function Update-LanguageList {
    # Always offer the five game languages (0..4). Languages whose data files are
    # not in the game folder are listed with the names of the missing files.
    $cmbLang.Items.Clear()
    $script:langValues = @(0..$langMax)
    foreach ($n in $script:langValues) {
        $label = Get-LangName $n
        $miss = @(Get-MissingLangFiles $cfg.gamedir $n)
        if ($miss.Count -gt 0) { $label += '  - manque / missing : ' + ($miss -join ', ') }
        [void]$cmbLang.Items.Add($label)
    }
    $cur = Resolve-GameLanguage $cfg.gamedir
    if ($cur -eq $null) { $cur = 0 }
    $idx = [Array]::IndexOf($script:langValues, [int]$cur); if ($idx -lt 0) { $idx = 0 }
    $cmbLang.SelectedIndex = $idx
    $cmbLang.Enabled = $true
}
Update-LanguageList

# --- resolution ---
$gRes = New-Group 'Game resolution' 12 136 436 116
New-Label $gRes 'Aspect ratio:' 16 27 | Out-Null
$cmbAspect = New-Object System.Windows.Forms.ComboBox
$cmbAspect.DropDownStyle = 'DropDownList'
$cmbAspect.Location = New-Object System.Drawing.Point(110, 24)
$cmbAspect.Size = New-Object System.Drawing.Size(310, 24)
foreach ($a in $aspectDefs.Keys) { [void]$cmbAspect.Items.Add($a) }
$gRes.Controls.Add($cmbAspect)
New-Label $gRes 'Resolution:' 16 57 | Out-Null
$cmbResolution = New-Object System.Windows.Forms.ComboBox
$cmbResolution.DropDownStyle = 'DropDownList'
$cmbResolution.Location = New-Object System.Drawing.Point(110, 54)
$cmbResolution.Size = New-Object System.Drawing.Size(310, 24)
$gRes.Controls.Add($cmbResolution)
$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Location = New-Object System.Drawing.Point(16, 86)
$lblHint.Size = New-Object System.Drawing.Size(404, 24)
$lblHint.ForeColor = [System.Drawing.Color]::DimGray
$lblHint.Text = '640x480 is cleanest. Higher = more map visible, but menus may show minor UI traces.'
$gRes.Controls.Add($lblHint)

function Update-ResolutionList {
    $a = [string]$cmbAspect.SelectedItem
    if (-not $a -or -not $aspectDefs.Contains($a)) { return }
    $list = @($aspectDefs[$a]); $cmbResolution.Items.Clear()
    foreach ($m in $list) {
        $tag = if ($m -eq '640x480') { '  (recommended)' } else { '' }
        [void]$cmbResolution.Items.Add("$m$tag")
    }
    $idx = -1
    for ($i = 0; $i -lt $list.Count; $i++) { if ($list[$i] -eq $cfg.res) { $idx = $i; break } }
    if ($idx -lt 0) { $idx = 0 }
    $cmbResolution.SelectedIndex = $idx
}
$cmbAspect.Add_SelectedIndexChanged({ Update-ResolutionList })
$cmbAspect.SelectedItem = $cfg.aspect
if ($cmbAspect.SelectedIndex -lt 0) { $cmbAspect.SelectedIndex = 0 }
Update-ResolutionList

# --- filter ---
$gFilter = New-Group 'Upscale quality (filter)' 12 260 436 56
New-Label $gFilter 'Filter:' 16 26 | Out-Null
$cmbFilter = New-Object System.Windows.Forms.ComboBox
$cmbFilter.DropDownStyle = 'DropDownList'
$cmbFilter.Location = New-Object System.Drawing.Point(80, 23)
$cmbFilter.Size = New-Object System.Drawing.Size(340, 24)
$filterValues = @('smooth','sharp','xbrz','lanczos','jinc2')
[void]$cmbFilter.Items.Add('Smooth (bilinear) - soft')
[void]$cmbFilter.Items.Add('Sharp (pixels, nearest)')
[void]$cmbFilter.Items.Add('xBRZ - sprite smoothing (HD look)')
[void]$cmbFilter.Items.Add('Lanczos - crisp')
[void]$cmbFilter.Items.Add('jinc2 - removes old-game dithering')
$fi = [Array]::IndexOf($filterValues, [string]$cfg.filter); if ($fi -lt 0) { $fi = 0 }
$cmbFilter.SelectedIndex = $fi
$gFilter.Controls.Add($cmbFilter)

# --- extra options ---
$gExtra = New-Group 'Options' 12 324 436 150
$chkWindowed = New-Check $gExtra 'Windowed mode (window instead of fullscreen)'   16 26  ($cfg.windowed -eq '1')
$chkInteger  = New-Check $gExtra 'Integer scaling (sharp pixels)'                 16 50  ($cfg.integer  -eq '1')
$chkNoVideo  = New-Check $gExtra 'Disable intro videos (EA logo and intro)'       16 74  ($cfg.novideo  -eq '1')
$chkNoMusic  = New-Check $gExtra 'Disable music'                                  16 98  ($cfg.nomusic  -eq '1')
$chkDevMode  = New-Check $gExtra 'Developer mode (q = objects/FPS overlay)'       16 122 ($cfg.devmode  -eq '1')

# --- buttons ---
$btnPlay = New-Object System.Windows.Forms.Button
$btnPlay.Text = 'Play'; $btnPlay.Location = New-Object System.Drawing.Point(252, 486)
$btnPlay.Size = New-Object System.Drawing.Size(120, 34)
$btnPlay.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($btnPlay)
$btnClose = New-Object System.Windows.Forms.Button
$btnClose.Text = 'Close'; $btnClose.Location = New-Object System.Drawing.Point(380, 486)
$btnClose.Size = New-Object System.Drawing.Size(68, 34)
$form.Controls.Add($btnClose)

function Read-Gui {
    $cfg.aspect = [string]$cmbAspect.SelectedItem
    $sel = [string]$cmbResolution.SelectedItem
    if ($sel -match '^\s*(\d+x\d+)') { $cfg.res = $matches[1] }
    $cfg.windowed = if ($chkWindowed.Checked) { '1' } else { '0' }
    $cfg.integer  = if ($chkInteger.Checked)  { '1' } else { '0' }
    $cfg.novideo  = if ($chkNoVideo.Checked)  { '1' } else { '0' }
    $cfg.nomusic  = if ($chkNoMusic.Checked)  { '1' } else { '0' }
    $cfg.devmode  = if ($chkDevMode.Checked)  { '1' } else { '0' }
    $cfg.filter   = $filterValues[$cmbFilter.SelectedIndex]
    if ($script:langValues.Count -gt 0 -and $cmbLang.SelectedIndex -ge 0) {
        $cfg.lang = "$($script:langValues[$cmbLang.SelectedIndex])"
    }
}
$btnPlay.Add_Click({ Read-Gui; if (Start-Game) { $form.Close() } })
$btnClose.Add_Click({ $form.Close() })
[void]$form.ShowDialog()

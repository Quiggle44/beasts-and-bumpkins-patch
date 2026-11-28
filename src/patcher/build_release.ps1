# build_release.ps1 - assemble the public release from the sandbox.
# Needs the pristine original BEASTS.EXE at input\BEASTS_original.exe.
#
# Steps:
#   1. Verify the pristine source MD5.
#   2. Build a CANONICAL target from work\BEASTS_final.exe (intro videos ON,
#      developer mode OFF) so the shipped base is deterministic.
#   3. Generate data\beasts.bbp (pristine -> canonical) via make_patch.py.
#   4. Verify the patch reproduces the canonical target.
#   5. Stage release\Beasts-and-Bumpkins-Patch\ (BeastsLauncher.exe, BeastsLauncher.sh + data\) and zip it.
#      Note: Compress-Archive drops the Unix executable bit of BeastsLauncher.sh;
#      Linux users run it with `sh BeastsLauncher.sh` (or zip with Info-ZIP instead).

$ErrorActionPreference = 'Stop'
$P = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)   # ...\bb-dev\patch
$PRISTINE_MD5 = '2d2852fcb22e6f65a0cf3415abaf4411'

$src  = Join-Path $P 'input\BEASTS_original.exe'
$final= Join-Path $P 'work\BEASTS_final.exe'
$canon= Join-Path $P 'work\BEASTS_canonical.exe'
$bbp  = Join-Path $P 'payload\data\beasts.bbp'

function MD5([string]$f) { (Get-FileHash $f -Algorithm MD5).Hash.ToLower() }

# --- 1. verify pristine ------------------------------------------------------
if (-not (Test-Path $src)) { throw "Missing pristine original: $src" }
$m = MD5 $src
if ($m -ne $PRISTINE_MD5) {
    throw "Pristine MD5 mismatch.`n  have: $m`n  need: $PRISTINE_MD5`nThis is not the supported original BEASTS.EXE."
}
Write-Host "[1] pristine OK ($m)"

# --- 2. canonical target (intro ON, dev OFF) ---------------------------------
Copy-Item $final $canon -Force
$introOrig = [byte[]](0x68,0x74,0x4b,0x48,0x00,0xb9,0xc8,0xeb,0x4e,0x00,0xe8,0x42,0x7c,0x02,0x00,
                      0x8b,0x0d,0x64,0x42,0x48,0x00,0x83,0xf9,0x02,0x75,0x07,0x68,0x68,0x4b,0x48,
                      0x00,0xeb,0x05,0x68,0x5c,0x4b,0x48,0x00,0xb9,0xc8,0xeb,0x4e,0x00,0x33,0xdb,
                      0xbd,0x01,0x00,0x00,0x00,0xe8,0x1a,0x7c,0x02,0x00)   # video enabled
$devOff   = [byte[]](0xB9,0xE8,0x90,0x55,0x00)                            # dev mode off
$fs = [System.IO.File]::Open($canon, 'Open', 'ReadWrite')
try {
    [void]$fs.Seek(0xA59F, 'Begin'); $fs.Write($introOrig, 0, $introOrig.Length)
    [void]$fs.Seek(0xA590, 'Begin'); $fs.Write($devOff,   0, $devOff.Length)
    [void]$fs.Seek(0xE0050,'Begin')
    if ($fs.ReadByte() -ne 0xC7) { throw "canonical target lost its .bbfix cave signature" }
} finally { $fs.Close() }
Write-Host "[2] canonical target built ($(MD5 $canon))"

# --- 3. generate the patch ---------------------------------------------------
python (Join-Path $PSScriptRoot 'make_patch.py') $src $canon $bbp
if ($LASTEXITCODE -ne 0) { throw "make_patch.py failed" }
Write-Host "[3] patch written: $bbp ($((Get-Item $bbp).Length) bytes)"

# --- 4. verify round-trip via the shipping applier ---------------------------
. (Join-Path $PSScriptRoot 'Apply-BinaryPatch.ps1')
$test = Join-Path $P 'work\verify_patched.exe'
if (-not (Apply-BinaryPatch $src $bbp $test)) { throw "applier failed: $script:BBPatchError" }
if ((MD5 $test) -ne (MD5 $canon)) { throw "round-trip mismatch: applied != canonical" }
Remove-Item $test -Force
Write-Host "[4] round-trip OK (pristine + beasts.bbp == canonical)"

# --- 5. stage + zip ----------------------------------------------------------
$rel = Join-Path $P 'release\Beasts-and-Bumpkins-Patch'
if (Test-Path $rel) { Remove-Item $rel -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $rel 'data') | Out-Null

Copy-Item (Join-Path $P 'src\launcher\BeastsLauncher.exe') (Join-Path $rel 'BeastsLauncher.exe')
$data = Join-Path $rel 'data'
Copy-Item (Join-Path $P 'src\launcher\bb_launcher.ps1')  $data   # versioned source = shipped script
Copy-Item (Join-Path $P 'src\launcher\bb_launcher.py')   $data   # Linux launcher
Copy-Item (Join-Path $P 'src\launcher\BeastsLauncher.sh') (Join-Path $rel 'BeastsLauncher.sh')
Copy-Item $bbp                                          $data
Copy-Item (Join-Path $P 'payload\data\winmm.dll')       $data
Copy-Item (Join-Path $P 'payload\data\ddraw.dll')       $data
# shaders without the redundant package zip
Copy-Item (Join-Path $P 'payload\data\Shaders') $data -Recurse
Remove-Item (Join-Path $data 'Shaders\shader-package.zip') -Force -ErrorAction SilentlyContinue

# licenses bundled with the binaries they cover (kept inside data\ so the top level stays "2 objects")
$lic = Join-Path $data 'licenses'
New-Item -ItemType Directory -Force -Path $lic | Out-Null
Copy-Item (Join-Path $P 'third-party-licenses\cnc-ddraw-LICENSE.txt') $lic
Copy-Item (Join-Path $P 'LICENSE')        (Join-Path $lic 'LICENSE-bb-patch.txt')
Copy-Item (Join-Path $P 'THIRD-PARTY.md') $lic

$zip = Join-Path $P 'release\BeastsAndBumpkins-Patch.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $rel '*') -DestinationPath $zip
Write-Host "[5] release staged: $rel"
Write-Host "    zip: $zip ($([math]::Round((Get-Item $zip).Length/1MB,2)) MB)"
Write-Host "DONE."

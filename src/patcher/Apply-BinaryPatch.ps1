# Apply-BinaryPatch.ps1 - pure-PowerShell applier for the BBPATCH1 format
# produced by make_patch.py. Reads a pristine source file + a .bbp patch and
# writes the patched output, verifying source and target MD5. No external deps.
#
# Returns $true on success, $false on any mismatch/error (with $script:BBPatchError set).
# Dot-source this file or paste the function into the launcher.

function Apply-BinaryPatch {
    param(
        [Parameter(Mandatory)][string]$SourcePath,
        [Parameter(Mandatory)][string]$PatchPath,
        [Parameter(Mandatory)][string]$OutPath
    )
    $script:BBPatchError = $null
    try {
        $src   = [System.IO.File]::ReadAllBytes($SourcePath)
        $patch = [System.IO.File]::ReadAllBytes($PatchPath)
    } catch {
        $script:BBPatchError = "read failed: $($_.Exception.Message)"; return $false
    }

    $magic = [System.Text.Encoding]::ASCII.GetString($patch, 0, 8)
    if ($magic -ne 'BBPATCH1') { $script:BBPatchError = 'bad patch magic'; return $false }

    $md5 = [System.Security.Cryptography.MD5]::Create()
    $o = 8
    $srcSize = [BitConverter]::ToUInt32($patch, $o); $o += 4
    $srcMd5  = New-Object byte[] 16; [Array]::Copy($patch, $o, $srcMd5, 0, 16); $o += 16
    $tgtSize = [BitConverter]::ToUInt32($patch, $o); $o += 4
    $tgtMd5  = New-Object byte[] 16; [Array]::Copy($patch, $o, $tgtMd5, 0, 16); $o += 16

    if ($src.Length -ne $srcSize) {
        $script:BBPatchError = "source size mismatch (have $($src.Length), need $srcSize)"; return $false
    }
    $haveSrcMd5 = $md5.ComputeHash($src)
    if (-not [System.Linq.Enumerable]::SequenceEqual([byte[]]$haveSrcMd5, [byte[]]$srcMd5)) {
        $script:BBPatchError = 'source MD5 mismatch (wrong/already-patched BEASTS.EXE)'; return $false
    }

    $out = New-Object System.IO.MemoryStream
    $n = $patch.Length
    try {
        while ($o -lt $n) {
            $op = $patch[$o]; $o++
            if ($op -eq 1) {            # COPY srcOff, length
                if ($o + 8 -gt $n) { throw 'COPY header past end of patch' }
                $off = [BitConverter]::ToUInt32($patch, $o); $o += 4
                $len = [BitConverter]::ToUInt32($patch, $o); $o += 4
                if ([long]$off + [long]$len -gt $src.Length) { throw 'COPY range past end of source' }
                $out.Write($src, $off, $len)
            } elseif ($op -eq 2) {      # ADD length, bytes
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
        $script:BBPatchError = "target size mismatch (got $($result.Length), expected $tgtSize)"; return $false
    }
    $haveTgtMd5 = $md5.ComputeHash($result)
    if (-not [System.Linq.Enumerable]::SequenceEqual([byte[]]$haveTgtMd5, [byte[]]$tgtMd5)) {
        $script:BBPatchError = 'target MD5 mismatch (patch did not apply cleanly)'; return $false
    }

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

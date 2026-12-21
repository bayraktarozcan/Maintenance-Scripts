# Maintenance Scripts - local hook setup
# Copies the tracked hooks (.githooks/pre-commit and .githooks/pre-push) into
# the repository hook directory of this clone, so a global ggshield
# core.hooksPath wrapper can chain them: the wrapper runs the local hook
# first and `ggshield secret scan ...` second. It never points
# core.hooksPath at the tracked folder - a local override would bypass the
# wrapper, so an override that does point there is removed instead.
# Usage: powershell -NoProfile -File Tools/Install-Hooks.ps1 [-Check]
# -Check verifies every installed hook is byte-identical to its tracked
# source and exits 1 on any mismatch, without changing the repository.
# Replacing a hook preserves the previous file as <name>.bak. A missing
# tracked source is an error, never a silent skip.
[CmdletBinding()]
param(
    [switch]$Check
)

$script:Failed = 0
$script:Git = 'git'
$script:HooksSourceDirName = '.githooks'
$script:HooksPathSetting = 'core.hooksPath'
$script:HookBackupSuffix = '.bak'

$root = ((& $script:Git rev-parse --show-toplevel 2>$null | Out-String).Trim())
if ([string]::IsNullOrEmpty($root)) {
    Write-Output "[FAIL] not inside a git working tree"
    exit 1
}

$commonDir = ((& $script:Git -C $root rev-parse --git-common-dir 2>$null | Out-String).Trim())
if (-not [System.IO.Path]::IsPathRooted($commonDir)) {
    $commonDir = Join-Path $root $commonDir
}
$hooksDir = Join-Path $commonDir 'hooks'

function Get-FileHashValue {
    param([string]$Path)
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

$hookNames = @('pre-commit', 'pre-push')
foreach ($hookName in $hookNames) {
    $source = Join-Path (Join-Path $root $script:HooksSourceDirName) $hookName
    $dest = Join-Path $hooksDir $hookName
    if (-not (Test-Path -LiteralPath $source)) {
        Write-Output ("[FAIL] tracked hook source missing: " + $script:HooksSourceDirName + '/' + $hookName)
        $script:Failed = 1
        continue
    }
    if ($Check) {
        if (-not (Test-Path -LiteralPath $dest)) {
            Write-Output ("[MISSING] " + $hookName)
            $script:Failed = 1
        } elseif ((Get-FileHashValue $dest) -eq (Get-FileHashValue $source)) {
            Write-Output ("[ok] " + $hookName)
        } else {
            Write-Output ("[DIFF] " + $hookName + " differs from " + $script:HooksSourceDirName + "/" + $hookName)
            $script:Failed = 1
        }
        continue
    }
    if (-not (Test-Path -LiteralPath $hooksDir)) {
        New-Item -ItemType Directory -Path $hooksDir | Out-Null
    }
    if (Test-Path -LiteralPath $dest) {
        if ((Get-FileHashValue $dest) -eq (Get-FileHashValue $source)) {
            Write-Output ("[ok] " + $hookName + " already current")
            continue
        }
        Copy-Item -LiteralPath $dest -Destination ($dest + $script:HookBackupSuffix) -Force
        Write-Output ("[bak] " + $hookName + " -> " + $hookName + $script:HookBackupSuffix)
    }
    Copy-Item -LiteralPath $source -Destination $dest -Force
    if ((Get-FileHashValue $dest) -eq (Get-FileHashValue $source)) {
        Write-Output ("[ok] " + $hookName + " installed")
    } else {
        Write-Output ("[FAIL] " + $hookName + " hash mismatch after install")
        $script:Failed = 1
    }
}

$localHooksPath = ((& $script:Git -C $root config --local --get $script:HooksPathSetting 2>$null | Out-String).Trim())
if ($localHooksPath -eq $script:HooksSourceDirName) {
    if ($Check) {
        Write-Output ("[FAIL] local " + $script:HooksPathSetting + " override points at " + $script:HooksSourceDirName + " and bypasses the global wrapper; run without -Check to remove it")
        $script:Failed = 1
    } else {
        & $script:Git -C $root config --local --unset $script:HooksPathSetting | Out-Null
        Write-Output ("[ok] removed local " + $script:HooksPathSetting + " override so the global hooksPath applies")
    }
}

$effectiveHooksPath = ((& $script:Git -C $root config --get $script:HooksPathSetting 2>$null | Out-String).Trim())
if ([string]::IsNullOrEmpty($effectiveHooksPath)) {
    Write-Output ("[note] no " + $script:HooksPathSetting + " is set; the copied hooks run directly and no ggshield wrapper chains behind them")
} else {
    Write-Output ("[note] effective " + $script:HooksPathSetting + ": " + $effectiveHooksPath)
}

if ($script:Failed -ne 0) {
    if ($Check) { Write-Output "Check FAILED" } else { Write-Output "Setup FAILED" }
    exit 1
}
if ($Check) { Write-Output "Check passed" } else { Write-Output "Setup passed" }
exit 0

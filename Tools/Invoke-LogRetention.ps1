# Maintenance Scripts - per-script log retention
# Keeps one script's log folder bounded: logs older than -MaxAgeDays or beyond
# the newest -Keep move into Old-Logs, and index.txt is rebuilt with the header
# first, the active entries newest first, an Old-Logs line, and the archived
# entries below it. Entries are never dropped: a moved entry is rewritten with
# its new path, and an unrecognized line is preserved verbatim.
# Runs on Windows PowerShell 5.1 and PowerShell 7+. The index keeps its original
# encoding and line ending; it is replaced atomically through a temp file.
# A log's age comes from its trailing timestamp name when present, otherwise
# from its last write time; an impossible future value is treated as now.
# A lock file serializes concurrent runs of the same folder: a run that cannot
# take the lock within -LockTimeoutSeconds leaves everything to the holder.
# Usage: powershell -NoProfile -File Tools/Invoke-LogRetention.ps1 -LogDir Logs\WinGet-Upgrade
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogDir,
    [int]$Keep = 10,
    [int]$MaxAgeDays = 10,
    [int]$LockTimeoutSeconds = 30
)

$ErrorActionPreference = 'Stop'

$script:IndexFileName = 'index.txt'
$script:OldFolderName = 'Old-Logs'
$script:OldSectionLine = 'Old-Logs'
$script:IndexEntryPattern = '^(\d{8}_\d{6})\s+(.+)$'
$script:IndexHeaderPattern = '^Script:'
$script:LockFileName = '.retention.lock'
$script:StampPattern = '_(\d{8}_\d{6})$'
$script:StampFormat = 'yyyyMMdd_HHmmss'
$script:ClockSkewTolerance = [TimeSpan]::FromMinutes(5)
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:Utf8Bom = New-Object System.Text.UTF8Encoding($true)

function Get-LogTimestamp {
    # The trailing stamp in the name is the logical creation time and survives
    # a later touch; an unparseable name falls back to the file time. A value
    # ahead of the clock is skew, not evidence of newness, so it reads as now.
    param([IO.FileInfo]$File, [datetime]$Now)
    $value = $File.LastWriteTime
    $stampMatch = [regex]::Match($File.BaseName, $script:StampPattern)
    if ($stampMatch.Success) {
        $parsed = [datetime]::MinValue
        if ([datetime]::TryParseExact($stampMatch.Groups[1].Value, $script:StampFormat, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsed)) {
            $value = $parsed
        }
    }
    if ($value -gt $Now.Add($script:ClockSkewTolerance)) { return $Now }
    return $value
}

function Get-NormalizedPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    try { return [IO.Path]::GetFullPath($Path).TrimEnd('\', '/') } catch { return $null }
}

function Get-UniqueDestination {
    param([string]$Directory, [string]$Name)
    $candidate = Join-Path $Directory $Name
    if (-not (Test-Path -LiteralPath $candidate)) { return $candidate }
    $base = [IO.Path]::GetFileNameWithoutExtension($Name)
    $extension = [IO.Path]::GetExtension($Name)
    $suffix = 1
    while ($suffix -lt 10000) {
        $candidate = Join-Path $Directory ('{0}_{1}{2}' -f $base, $suffix, $extension)
        if (-not (Test-Path -LiteralPath $candidate)) { return $candidate }
        $suffix++
    }
    throw ("No free destination name for " + $Name)
}

function Read-IndexFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $text = [IO.File]::ReadAllText($Path)
    $newLine = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    return [pscustomobject]@{ Text = $text; HasBom = $hasBom; NewLine = $newLine }
}

function Write-IndexFile {
    param([string]$Path, [string]$Text, [bool]$HasBom)
    $encoding = if ($HasBom) { $script:Utf8Bom } else { $script:Utf8NoBom }
    $temp = $Path + '.tmp'
    [IO.File]::WriteAllText($temp, $Text, $encoding)
    Move-Item -LiteralPath $temp -Destination $Path -Force
}

if (-not (Test-Path -LiteralPath $LogDir)) {
    $null = New-Item -ItemType Directory -Path $LogDir -Force
}
$logRoot = (Resolve-Path -LiteralPath $LogDir).Path.TrimEnd('\', '/')
$oldRoot = Join-Path $logRoot $script:OldFolderName
$oldPrefix = $oldRoot + [IO.Path]::DirectorySeparatorChar
if (-not (Test-Path -LiteralPath $oldRoot)) {
    $null = New-Item -ItemType Directory -Path $oldRoot -Force
}

# --- take the folder lock, then move the logs outside the keep window ------
$lockPath = Join-Path $oldRoot $script:LockFileName
$lock = $null
$lockDeadline = (Get-Date).AddSeconds([Math]::Max(0, $LockTimeoutSeconds))
while ($true) {
    try {
        $lock = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        break
    } catch [System.IO.IOException] {
        if ((Get-Date) -ge $lockDeadline) {
            Write-Warning ("Another log retention run holds " + $logRoot + "; leaving the folder to it.")
            return
        }
        Start-Sleep -Milliseconds 200
    }
}

try {
    $indexPath = Join-Path $logRoot $script:IndexFileName
    $now = Get-Date
    $cutoff = $now.AddDays(-$MaxAgeDays)
    $logs = @(Get-ChildItem -LiteralPath $logRoot -File |
        Where-Object { $_.Name -ne $script:IndexFileName -and $_.Extension -eq '.txt' } |
        ForEach-Object { [pscustomobject]@{ File = $_; When = (Get-LogTimestamp -File $_ -Now $now) } } |
        Sort-Object -Property @{ Expression = 'When'; Descending = $true }, @{ Expression = { $_.File.Name }; Descending = $true })
    $kept = 0
    $movedByLeaf = @{}
    foreach ($record in $logs) {
        $log = $record.File
        $tooOld = ($record.When -lt $cutoff)
        if ($kept -ge $Keep -or $tooOld) {
            $destination = Get-UniqueDestination -Directory $oldRoot -Name $log.Name
            try {
                Move-Item -LiteralPath $log.FullName -Destination $destination
            } catch {
                # A file that vanished meanwhile was moved by another run; the
                # lock makes this rare, and a real failure still surfaces.
                if (-not (Test-Path -LiteralPath $log.FullName)) { continue }
                throw
            }
            $movedByLeaf[$log.Name] = $destination
            continue
        }
        $kept++
    }

    # --- rebuild the index without losing a record -------------------------
    $index = Read-IndexFile -Path $indexPath
    if ($null -eq $index) { return }

$header = $null
$preserved = New-Object System.Collections.Generic.List[string]
$entries = New-Object System.Collections.Generic.List[object]
$lineOrder = 0
foreach ($line in ($index.Text -split '\r?\n')) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    if ($null -eq $header -and $line -match $script:IndexHeaderPattern) { $header = $line; continue }
    if ($line -eq $script:OldSectionLine) { continue }
    $match = [regex]::Match($line, $script:IndexEntryPattern)
    if (-not $match.Success) { $preserved.Add($line); continue }
    $entries.Add([pscustomobject]@{
        Stamp = $match.Groups[1].Value
        Path  = $match.Groups[2].Value.Trim()
        Order = $lineOrder
    })
    $lineOrder++
}

foreach ($entry in $entries) {
    $normalized = Get-NormalizedPath $entry.Path
    if ($normalized) {
        $entry.Path = $normalized
        if (-not $normalized.StartsWith($oldPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            $leaf = [IO.Path]::GetFileName($normalized)
            $recordedParent = [IO.Path]::GetDirectoryName($normalized)
            if ($movedByLeaf.ContainsKey($leaf) -and
                [string]::Equals($recordedParent, $logRoot, [StringComparison]::OrdinalIgnoreCase)) {
                $entry.Path = $movedByLeaf[$leaf]
            } elseif (-not (Test-Path -LiteralPath $normalized) -and (Test-Path -LiteralPath (Join-Path $oldRoot $leaf))) {
                $entry.Path = Join-Path $oldRoot $leaf
            }
        }
    }
}

$sortProperties = @(
    @{ Expression = { $_.Stamp }; Descending = $true },
    @{ Expression = { $_.Order }; Descending = $false }
)
$activeEntries = @($entries | Where-Object { -not $_.Path.StartsWith($oldPrefix, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object -Property $sortProperties)
$archivedEntries = @($entries | Where-Object { $_.Path.StartsWith($oldPrefix, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object -Property $sortProperties)

$output = New-Object System.Collections.Generic.List[string]
if ($header) { $output.Add($header) }
foreach ($line in $preserved) { $output.Add($line) }
foreach ($entry in $activeEntries) { $output.Add(('{0} {1}' -f $entry.Stamp, $entry.Path)) }
$output.Add($script:OldSectionLine)
foreach ($entry in $archivedEntries) { $output.Add(('{0} {1}' -f $entry.Stamp, $entry.Path)) }

Write-IndexFile -Path $indexPath -Text (($output -join $index.NewLine) + $index.NewLine) -HasBom $index.HasBom
} finally {
    if ($lock) { $lock.Dispose() }
}

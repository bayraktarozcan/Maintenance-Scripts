# Maintenance Scripts - per-script log retention
# Keeps one script's log folder bounded: logs older than -MaxAgeDays or beyond
# the newest -Keep move into Old-Logs, and index.txt is rebuilt with the header
# first, the active entries newest first, an Old-Logs line, and the archived
# entries below it. Entries are never dropped: a moved entry is rewritten with
# its new path, and an unrecognized line is preserved verbatim.
# Runs on Windows PowerShell 5.1 and PowerShell 7+. The index keeps its original
# encoding and line ending; it is replaced atomically through a temp file.
# Usage: powershell -NoProfile -File Tools/Invoke-LogRetention.ps1 -LogDir Logs\WinGet-Upgrade
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$LogDir,
    [int]$Keep = 10,
    [int]$MaxAgeDays = 10
)

$ErrorActionPreference = 'Stop'

$script:IndexFileName = 'index.txt'
$script:OldFolderName = 'Old-Logs'
$script:OldSectionLine = 'Old-Logs'
$script:IndexEntryPattern = '^(\d{8}_\d{6})\s+(.+)$'
$script:IndexHeaderPattern = '^Script:'
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:Utf8Bom = New-Object System.Text.UTF8Encoding($true)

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
if (-not (Test-Path -LiteralPath $oldRoot)) {
    $null = New-Item -ItemType Directory -Path $oldRoot -Force
}

# --- move the logs that fall outside the keep window ------------------------
$indexPath = Join-Path $logRoot $script:IndexFileName
$logs = @(Get-ChildItem -LiteralPath $logRoot -File |
    Where-Object { $_.Name -ne $script:IndexFileName -and $_.Extension -eq '.txt' } |
    Sort-Object -Property @{ Expression = 'LastWriteTime'; Descending = $true }, @{ Expression = 'Name'; Descending = $true })
$cutoff = (Get-Date).AddDays(-$MaxAgeDays)
$kept = 0
$movedByLeaf = @{}
foreach ($log in $logs) {
    $tooOld = ($log.LastWriteTime -lt $cutoff)
    if ($kept -ge $Keep -or $tooOld) {
        $destination = Get-UniqueDestination -Directory $oldRoot -Name $log.Name
        Move-Item -LiteralPath $log.FullName -Destination $destination
        $movedByLeaf[$log.Name] = $destination
        continue
    }
    $kept++
}

# --- rebuild the index without losing a record -----------------------------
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
        $oldPrefix = $oldRoot + '\'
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
$oldPrefixForSort = $oldRoot + '\'
$activeEntries = @($entries | Where-Object { -not $_.Path.StartsWith($oldPrefixForSort, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object -Property $sortProperties)
$archivedEntries = @($entries | Where-Object { $_.Path.StartsWith($oldPrefixForSort, [StringComparison]::OrdinalIgnoreCase) } | Sort-Object -Property $sortProperties)

$output = New-Object System.Collections.Generic.List[string]
if ($header) { $output.Add($header) }
foreach ($line in $preserved) { $output.Add($line) }
foreach ($entry in $activeEntries) { $output.Add(('{0} {1}' -f $entry.Stamp, $entry.Path)) }
$output.Add($script:OldSectionLine)
foreach ($entry in $archivedEntries) { $output.Add(('{0} {1}' -f $entry.Stamp, $entry.Path)) }

Write-IndexFile -Path $indexPath -Text (($output -join $index.NewLine) + $index.NewLine) -HasBom $index.HasBom

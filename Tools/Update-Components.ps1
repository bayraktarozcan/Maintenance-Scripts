<#
.SYNOPSIS
    Updates global Python (pip), pipx-managed, and Node.js (npm) packages to their latest versions.

.DESCRIPTION
    This script updates globally installed packages for Python, pipx, and Node.js:
    - Python: upgrades Python runtime (via winget), upgrades pip itself, then upgrades all outdated packages via pip list --outdated
    - pipx: checks pipx itself and lists pipx-managed packages via `pipx list --json`, checks latest via `pip index versions`, upgrades pipx itself via `pipx upgrade pipx` and each outdated package via `pipx upgrade <name>`
    - Node.js: upgrades Node.js runtime (via winget), upgrades npm itself, then upgrades global packages to latest

    Follows the project conventions: no elevation, per-user scope only, UTF-8 output.

.PARAMETER LogPath
    Appends every rendered line to this file as plain UTF-8 while the console keeps its colors.
    The launcher passes its log file so output streams live instead of being buffered.

.EXAMPLE
    powershell -NoProfile -File Tools/Update-Components.ps1

.EXAMPLE
    powershell -NoProfile -File Tools/Update-Components.ps1 -Check

.EXAMPLE
    powershell -NoProfile -File Tools/Update-Components.ps1 -ReportPath Logs\Update-Components\run.json
#>

[CmdletBinding()]
param(
    [switch]$Check,
    [string]$ReportPath,
    [string]$LogPath
)

$ErrorActionPreference = 'Stop'

# External commands and package identities are named once here and used by
# name below; user-facing prose keeps its own wording.
$script:WingetCommand = 'winget'
$script:ProjectTextRelativePath = '..\Scripts\Get-ProjectText.ps1'
$script:PythonCommand = 'py'
$script:PythonManagerCommand = 'pymanager'
$script:NpmCommand = 'npm'
$script:NodeCommand = 'node'
$script:PwshCommand = 'pwsh'
$script:PythonWingetIdFamily = 'Python.Python'
$script:PythonWingetIdPrefix = $script:PythonWingetIdFamily + '.'
$script:PythonManagerWingetId = 'Python.PythonInstallManager'
$script:PythonLauncherWingetId = 'Python.Launcher'
$script:NodeJsWingetIdFamily = 'OpenJS.NodeJS'
$script:NodeJsWingetId = $script:NodeJsWingetIdFamily + '.LTS'
$script:PowerShellWingetId = 'Microsoft.PowerShell'
$script:HostTools = @('gitleaks', 'actionlint', 'lychee')
$script:HostToolWingetIds = @{
    'gitleaks'   = 'Gitleaks.Gitleaks'
    'actionlint' = 'rhysd.actionlint'
    'lychee'     = 'lycheeverse.lychee'
}

# Plan actions and result statuses: one spelling per state, shared by the
# collectors, the comparisons and the label switch.
$script:StateSkip = 'Skip'
$script:StateUpdateAvailable = 'Update available'
$script:StateUpToDate = 'Up to date'
$script:StateSkipped = 'Skipped'
$script:StateUnknown = 'Unknown'
$script:StateUpdated = 'Updated'
$script:StateError = 'Error'
$script:StatePartiallyUpdated = 'Partially updated'

# Component identities in display order: the plan and result collectors and
# every row lookup use these names, so a row is renamed in one place.
$script:Components = [ordered]@{
    PythonRuntime    = 'Python runtime'
    Pip              = 'pip'
    PipPackages      = 'pip packages'
    Pipx             = 'pipx'
    PipxPackages     = 'pipx packages'
    NodeRuntime      = 'Node.js runtime'
    Npm              = 'npm'
    NpmPackages      = 'npm packages'
    Gitleaks         = 'gitleaks'
    Actionlint       = 'actionlint'
    Lychee           = 'lychee'
    PowerShell       = 'PowerShell 7'
    Pester           = 'Pester'
    PSScriptAnalyzer = 'PSScriptAnalyzer'
}

# Product text is resolved through the shared language helper. English is the
# default; Scripts/Config.ini selects Turkish with a Language=TR entry. A
# missing config is confirmed at startup: an interactive console is asked once
# and the file is created with the answer.
. (Join-Path $PSScriptRoot $script:ProjectTextRelativePath)
$null = Initialize-ProjectLanguageConfig
Write-ProjectStartupHint -Parameters '-Check, -ReportPath <path>, -LogPath <path>'

function Get-LatestFromIndexVersions {
    param([string]$Text)
    # pip index versions output (pip 26.x): "Available versions: 26.3, 26.2.2, ..."
    $m = [regex]::Match([string]$Text, '(?im)^(?:Available versions|LATEST)\s*:\s*([^\r\n,]+)')
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    $m = [regex]::Match([string]$Text, '(?im)Available versions\s*:\s*([^\r\n,]+)')
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    return $null
}

function Write-UpdateComponentsReport {
    param([bool]$ExecutionCompleted)
    $report = [ordered]@{
        schemaVersion       = 1
        tool                = 'Update-Components'
        timestamp           = (Get-Date).ToString('o')
        mode                = $(if ($Check) { 'check' } else { 'execute' })
        executionCompleted  = $ExecutionCompleted
        host                = [ordered]@{
            machine    = $env:COMPUTERNAME
            user       = $env:USERNAME
            psVersion  = $PSVersionTable.PSVersion.ToString()
            pipVersion = $(if (Test-Command $script:PythonCommand) { Get-PipVersion } else { $null })
        }
        plan                = @($script:Plan | ForEach-Object { [ordered]@{ component=$_.Component; action=$_.Action; current=$_.Current; target=$_.Target; details=$_.Details } })
        result              = @($script:Result | ForEach-Object { [ordered]@{ component=$_.Component; status=$_.Status; before=$_.Before; after=$_.After; details=$_.Details } })
        success             = (-not $script:OverallFailed)
        exitCode            = $(if ($script:OverallFailed) { 1 } else { 0 })
    }
    if (-not $ReportPath) { return $report }
    try {
        $rp = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportPath)
        $dir = [System.IO.Path]::GetDirectoryName($rp)
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $json = $report | ConvertTo-Json -Depth 8
        [System.IO.File]::WriteAllText($rp, $json, [System.Text.UTF8Encoding]::new($false))
        Write-Log (T ('JSON report written: {0}' -f $rp) ('JSON raporu yazıldı: {0}' -f $rp)) 'INFO'
    } catch {
        Write-Log (T ('Failed to write JSON report ({0}): {1}' -f $ReportPath, $_.Exception.Message) ('JSON raporu yazılamadı ({0}): {1}' -f $ReportPath, $_.Exception.Message)) 'WARN'
        $script:OverallFailed = $true
    }
    return $report
}

# Plan collector (what WILL be updated - detection phase)
$script:Plan = @(
    foreach ($componentName in $script:Components.Values) {
        @{ Component = $componentName; Action = $script:StateSkip; Current = ''; Target = ''; Details = '' }
    }
)

# Result collector (what WAS updated - execution phase)
$script:Result = @(
    foreach ($componentName in $script:Components.Values) {
        @{ Component = $componentName; Status = $script:StateSkipped; Before = ''; After = ''; Details = '' }
    }
)

# Single source of truth for the collector shape. Derived once, before any
# execution-phase code can rebind $script:Result.
$script:ResultComponentNames = @($script:Result | ForEach-Object { $_.Component })

function Get-ConsoleWidth {
    # Wrapping is a console concern only: a redirected stream (launcher log,
    # pipe, CI) has no window to measure and its reader does its own wrapping.
    try {
        if ([Console]::IsOutputRedirected) { return 0 }
    } catch {
        return 0
    }
    try {
        return [int]$Host.UI.RawUI.WindowSize.Width
    } catch {
        try { return [int][Console]::WindowWidth } catch { return 0 }
    }
}

function Format-ConsoleLine {
    # A long line used to wrap at the console edge and continue at column 0, so
    # a continuation read as a new record and lost the indent of the line it
    # belongs to. The continuation now resumes under the message it continues:
    # the caller's prefix plus the message's own leading spaces.
    param([string]$Prefix, [string]$Message, [int]$Width)

    if ($Width -le 0) { return $Prefix + $Message }
    # One cell of slack: a line that fills the window exactly can wrap on its
    # own before the newline is written.
    $limit = $Width - 1
    if (($Prefix.Length + $Message.Length) -le $limit) { return $Prefix + $Message }

    $lead = [regex]::Match($Message, '^ +').Value
    $indent = $Prefix.Length + $lead.Length
    $available = $limit - $indent
    # Below this a hanging indent leaves too little text per line to help; the
    # unwrapped line is left to the host only when a word cannot fit beside
    # the indent at all.
    if ($available -lt 8) { return $Prefix + $Message }

    $pad = ' ' * $indent
    $remaining = $Message.Substring($lead.Length).Trim()
    $chunks = New-Object System.Collections.Generic.List[string]
    while ($remaining.Length -gt $available) {
        # Break at the last space that still fits; a token wider than the line
        # is split so no chunk can overflow the window.
        $cut = $remaining.Substring(0, $available + 1).LastIndexOf(' ')
        if ($cut -lt 1) { $cut = $available }
        $chunks.Add($remaining.Substring(0, $cut).TrimEnd())
        $remaining = $remaining.Substring($cut).TrimStart()
    }
    $chunks.Add($remaining)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($Prefix + $lead + $chunks[0])
    for ($i = 1; $i -lt $chunks.Count; $i++) { $lines.Add($pad + $chunks[$i]) }
    return $lines.ToArray()
}

function Write-UpdateComponentsConsoleLine {
    # Console-only counterpart of Write-Log for lines that have no log record
    # (the log itself could not be opened or written). Same hanging indent,
    # so a long path or exception continues under its prefix instead of
    # resuming at column 0 like a new, unindented record.
    param([string]$Prefix, [string]$Message, [string]$ForegroundColor)

    $lines = @(Format-ConsoleLine -Prefix $Prefix -Message $Message -Width (Get-ConsoleWidth))
    foreach ($line in $lines) {
        if ($ForegroundColor) { Write-Host $line -ForegroundColor $ForegroundColor }
        else { Write-Host $line }
    }
}

# The launcher owns the log file (it stamps the BOM and writes the header).
# Every rendered line is appended here as plain UTF-8, one write per line, so
# an external reader can tail the file while the run is still in progress.
$script:LogFile = $null
$script:LogWriteWarned = $false
$script:LogEncoding = New-Object System.Text.UTF8Encoding($false)
if ($LogPath) {
    try {
        $script:LogFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogPath)
        $logDirectory = [System.IO.Path]::GetDirectoryName($script:LogFile)
        if ($logDirectory -and -not (Test-Path -LiteralPath $logDirectory)) {
            $null = New-Item -ItemType Directory -Path $logDirectory -Force
        }
    } catch {
        $script:LogFile = $null
        Write-UpdateComponentsConsoleLine -Prefix 'WARN: ' -Message (T ('cannot open log file {0} - {1}' -f $LogPath, $_.Exception.Message) ('günlük dosyası açılamadı {0} - {1}' -f $LogPath, $_.Exception.Message)) -ForegroundColor Yellow
    }
}

function Write-Log {

    param([string]$Message, [string]$Level = 'INFO')

    $timestamp = Get-Date -Format 'HH:mm:ss'

    # The log keeps the established plain-text shape: [time] message for
    # normal lines, [time] [LEVEL] message for warnings and errors. A blank
    # message is a phase separator, so it stays a blank line instead of
    # entering the log as a timestamp with a trailing space.
    $tagLevel = ($Level -eq 'WARN' -or $Level -eq 'ERROR')
    $blank = [string]::IsNullOrWhiteSpace($Message)
    $prefix = if ($tagLevel) { "[$timestamp] [$Level] " } else { "[$timestamp] " }
    $line = if ($blank) { '' } else { $prefix + $Message }

    $color = switch ($Level) {
        'DEBUG'  { 'DarkGray' }
        'STEP'   { 'Cyan' }
        'UPDATE' { 'Magenta' }
        'OK'     { 'Green' }
        'WARN'   { 'Yellow' }
        'ERROR'  { 'Red' }
        default  { $null }
    }

    # The console shows a wrapped line with a hanging indent; the log keeps one
    # record per line, because a fixed wrap width in a file would be another
    # reader's problem, not a repair.
    $consoleLines = if ($blank) { @('') } else { @(Format-ConsoleLine -Prefix $prefix -Message $Message -Width (Get-ConsoleWidth)) }
    foreach ($consoleLine in $consoleLines) {
        if ($color) {
            Write-Host $consoleLine -ForegroundColor $color
        } else {
            Write-Host $consoleLine
        }
    }

    if ($script:LogFile) {
        try {
            [System.IO.File]::AppendAllText($script:LogFile, $line + [Environment]::NewLine, $script:LogEncoding)
        } catch {
            if (-not $script:LogWriteWarned) {
                $script:LogWriteWarned = $true
                Write-UpdateComponentsConsoleLine -Prefix ("[$timestamp] [WARN] ") -Message (T ('Log write failed: {0}' -f $_.Exception.Message) ('Günlük yazımı başarısız: {0}' -f $_.Exception.Message)) -ForegroundColor Yellow
            }
        }
    }

}

# Direct invocation means stderr is no longer captured by the launcher. Route
# an unhandled terminating error through Write-Log so the log keeps the cause
# before the process exits with the same nonzero code.
trap {
    Write-Log (T ('Unhandled error: {0}' -f $_.Exception.Message) ('İşlenmeyen hata: {0}' -f $_.Exception.Message)) 'ERROR'
    exit 1
}

function Test-Command {
    param([string]$Command)
    $null -ne (Get-Command $Command -ErrorAction SilentlyContinue)
}

function Invoke-NativeCapture {
    param([string]$Command, [string[]]$Arguments, [switch]$DiscardError)
    # Windows PowerShell 5.1 turns native stderr lines into terminating errors
    # under ErrorActionPreference=Stop: a package manager warning ("script
    # installed outside PATH") then reads as a failed command even when the
    # command exited 0. The preference is relaxed around the call only; the exit
    # code and the output stay the caller's evidence. -DiscardError keeps stderr
    # out of the text when the result is parsed as JSON or compared to a header.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $text = if ($DiscardError) { (& $Command @Arguments 2>$null | Out-String) } else { (& $Command @Arguments 2>&1 | Out-String) }
        return [pscustomobject]@{ Output = $text; ExitCode = $LASTEXITCODE }
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Run-Command {
    param([string]$Command, [string[]]$Arguments, [string]$Description)
    Write-Log (T ('Running: {0} {1}' -f $Command, ($Arguments -join ' ')) ('Çalıştırılıyor: {0} {1}' -f $Command, ($Arguments -join ' '))) 'DEBUG'
    if ($Check) {
        Write-Log (T ('[CHECK MODE] Would run: {0} {1}' -f $Command, ($Arguments -join ' ')) ('[DENETİM MODU] Çalıştırılacak: {0} {1}' -f $Command, ($Arguments -join ' '))) 'INFO'
        return 0
    }
    # The child's output is buffered to $output, so without this line the
    # screen is silent for the whole download. Announce it before starting.
    Write-Log (T ('Downloading: {0}...' -f $Description) ('İndiriliyor: {0}...' -f $Description)) 'STEP'
    $exitCode = 0
    $output = $null
    try {
        $capture = Invoke-NativeCapture -Command $Command -Arguments $Arguments
        $output = $capture.Output
        $exitCode = $capture.ExitCode
    } catch {
        $exitCode = 1
        $output = $_.Exception.Message
        Write-Log (T ('Exception: {0}' -f $_.Exception.Message) ('Özel durum: {0}' -f $_.Exception.Message)) 'ERROR'
    }
    # A blocked install script is not a warning to wave through: the package
    # installed without its lifecycle scripts, so the run must name it and
    # fail instead of reporting a silent success. Callers pass a scoped
    # --allow-scripts for the package being installed, so a block that still
    # reaches this point is a residual (for example a dependency script).
    if ($Command -eq $script:NpmCommand -and $output -match 'install scripts blocked') {
        $blockedDetail = ((@($output -split "`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ -match 'install-scripts' }) -join ' | ')
        if ($blockedDetail.Length -gt 300) { $blockedDetail = $blockedDetail.Substring(0, 300) + ' ...' }
        Write-Log (T ('{0} completed but install scripts were blocked: {1}' -f $Description, $blockedDetail) ('{0} tamamlandı ancak kurulum betikleri engellendi: {1}' -f $Description, $blockedDetail)) 'WARN'
        return 1
    }
    # winget returns negative codes when no updates available - treat as success
    $wingetAlreadyUpToDateCodes = @(-1978335212, -1978335189, -1978335190, -1978335191)
    if ($exitCode -eq 0 -or ($Command -eq $script:WingetCommand -and $wingetAlreadyUpToDateCodes -contains $exitCode)) {
        Write-Log (T ('{0} completed' -f $Description) ('{0} tamamlandı' -f $Description)) 'INFO'
        return 0
    }
    # npm returns exit code 1 for warnings - check if only warnings
    if ($Command -eq $script:NpmCommand -and $exitCode -eq 1 -and $output -match '^npm (warn|notice)') {
        Write-Log (T ('{0} completed with warnings' -f $Description) ('{0} uyarılarla tamamlandı' -f $Description)) 'INFO'
        return 0
    }
    if ($output) {
        # The whole failure is reported, not only its first line: a pipx or pip
        # error often names the cause on the second line, and a truncated
        # message sends the reader to the source for something the log already
        # had. The joined text is bounded so one noisy child cannot flood it.
        $detail = ((@($output -split "`n") | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ' | ')
        if ($detail.Length -gt 400) { $detail = $detail.Substring(0, 400) + ' ...' }
        $msg = T ('{0} failed with exit code {1}' -f $Description, $exitCode) ('{0} şu çıkış koduyla başarısız oldu: {1}' -f $Description, $exitCode)
        Write-Log ($msg + ": " + $detail) 'WARN'
    } else {
        Write-Log (T ('{0} failed with exit code {1}' -f $Description, $exitCode) ('{0} şu çıkış koduyla başarısız oldu: {1}' -f $Description, $exitCode)) 'WARN'
    }
    return $exitCode
}

function ConvertFrom-WingetTable {
    param([string[]]$Lines)
    # Parses fixed-width winget table output. Column boundaries are derived from the
    # header line (whitespace gaps between tokens), not from the separator, because
    # winget's separator is a single continuous run of dashes with no internal gaps.
    $sepIndex = -1
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i] -match '^-{8,}') { $sepIndex = $i; break }
    }
    if ($sepIndex -lt 1) { return @() }
    $header = $Lines[$sepIndex - 1]
    $colStarts = @()
    $inWhitespace = $true
    for ($i = 0; $i -lt $header.Length; $i++) {
        if ([char]::IsWhiteSpace($header[$i])) { $inWhitespace = $true; continue }
        if ($inWhitespace) { $colStarts += $i; $inWhitespace = $false }
    }
    if ($colStarts.Count -lt 2) { return @() }
    $cols = @()
    for ($c = 0; $c -lt $colStarts.Count; $c++) {
        $start = $colStarts[$c]
        $end = if ($c -lt $colStarts.Count - 1) { $colStarts[$c + 1] } else { $header.Length }
        $len = [Math]::Max(0, $end - $start)
        $name = if ($len -gt 0) { $header.Substring($start, $len).Trim() } else { '' }
        $cols += [pscustomobject]@{ Name = $name; Start = $start; End = $end }
    }
    $rows = @()
    for ($i = $sepIndex + 1; $i -lt $Lines.Count; $i++) {
        $line = $Lines[$i]
        if ([string]::IsNullOrWhiteSpace($line)) { break }
        if ($line -match '^\d+\s+(upgrades?|package|yükseltme)' -or $line -match '^No installed package' -or $line -match 'bulunamad') { break }
        $obj = [ordered]@{}
        foreach ($col in $cols) {
            $start = $col.Start
            $end = [Math]::Min($col.End, $line.Length)
            $val = if ($start -lt $line.Length) { $line.Substring($start, [Math]::Max(0, $end - $start)).Trim() } else { '' }
            $key = $col.Name
            if (-not $key) { $key = "Col$($cols.IndexOf($col))" }
            $obj[$key] = $val
        }
        $rows += [pscustomobject]$obj
    }
    return $rows
}

function Get-WingetTableField {
    param([psobject]$Row, [string[]]$Names)
    if (-not $Row) { return $null }
    foreach ($n in $Names) {
        $prop = $Row.PSObject.Properties | Where-Object { $_.Name -eq $n } | Select-Object -First 1
        if ($prop -and -not [string]::IsNullOrWhiteSpace([string]$prop.Value)) { return [string]$prop.Value }
    }
    foreach ($n in $Names) {
        $prop = $Row.PSObject.Properties | Where-Object { $_.Name -like "*$n*" } | Select-Object -First 1
        if ($prop -and -not [string]::IsNullOrWhiteSpace([string]$prop.Value)) { return [string]$prop.Value }
    }
    return $null
}

function Invoke-WingetList {
    param([string[]]$Arguments)
    $capture = Invoke-NativeCapture -Command $script:WingetCommand -Arguments $Arguments
    $exit = $capture.ExitCode
    $out = $capture.Output
    # A transient source/cache failure ("Failed to open the predefined source",
    # 0x80071130) leaves no table to parse and would report the component as
    # Unknown. One read-only retry absorbs it; a persistent failure still ends
    # as Unknown instead of a quiet "up to date".
    if ($out -match 'Failed to open the predefined source|0x80071130') {
        Write-Log (T 'winget source query failed; retrying once' 'winget kaynak sorgusu başarısız oldu; bir kez yeniden denenecek') 'WARN'
        $capture = Invoke-NativeCapture -Command $script:WingetCommand -Arguments $Arguments
        $exit = $capture.ExitCode
        $out = $capture.Output
    }
    $lines = @($out -split "`r?`n")
    $noMatch = ($out -match 'No installed package found matching input criteria') -or ($out -match 'Giriş ölçütleriyle eşleşen yüklü paket bulunamad')
    $rows = @(ConvertFrom-WingetTable -Lines $lines)
    return [pscustomobject]@{ ExitCode = $exit; Output = $out; Lines = $lines; NoMatch = $noMatch; Rows = $rows }
}

function Resolve-WingetPackage {
    param([string[]]$CandidateIds, [string]$NameQuery = '', [string]$ExpectedVersion = '')
    # 1) Optional structured path: Microsoft.WinGet.Client (if installed) — most reliable.
    if (Get-Command -Name Get-WinGetPackage -ErrorAction SilentlyContinue) {
        foreach ($id in @($CandidateIds | Where-Object { $_ })) {
            try {
                $pkg = Get-WinGetPackage -Id $id -Exact -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($pkg) {
                    return [pscustomobject]@{ Found = $true; Id = [string]$pkg.Id; Name = [string]$pkg.Name; InstalledVersion = [string]$pkg.InstalledVersion; AvailableVersion = $(if ($pkg.PSObject.Properties['AvailableVersions'] -and $pkg.AvailableVersions) { [string]($pkg.AvailableVersions | Select-Object -First 1) } else { $null }); Source = 'Microsoft.WinGet.Client' }
                }
            } catch { }
        }
    }
    # 2) Exact ID probes via fixed-width table parsing.
    foreach ($id in @($CandidateIds | Where-Object { $_ })) {
        $r = Invoke-WingetList -Arguments @('list', '--id', $id, '--exact')
        if (-not $r.NoMatch -and $r.Rows.Count -gt 0) {
            $row = $r.Rows | Select-Object -First 1
            $inst = Get-WingetTableField $row @('Version', 'Sürüm')
            $avail = Get-WingetTableField $row @('Available', 'Mevcut')
            $name = Get-WingetTableField $row @('Name', 'Ad')
            $rid = Get-WingetTableField $row @('Id')
            return [pscustomobject]@{ Found = $true; Id = $(if ($rid) { $rid } else { $id }); Name = $name; InstalledVersion = $inst; AvailableVersion = $avail; Source = 'winget table' }
        }
    }
    # 3) Name query fallback (handles ID/version-display mismatches, e.g. Python rows).
    if ($NameQuery) {
        $r = Invoke-WingetList -Arguments @('list', '-q', $NameQuery)
        if (-not $r.NoMatch -and $r.Rows.Count -gt 0) {
            $pick = $r.Rows | Where-Object {
                $idv = Get-WingetTableField $_ @('Id'); $vv = Get-WingetTableField $_ @('Version', 'Sürüm')
                ($idv -like ($script:PythonWingetIdFamily + '*') -or $idv -like ($script:NodeJsWingetIdFamily + '*')) -and
                (-not $ExpectedVersion -or $vv -eq $ExpectedVersion -or $vv -like "*> $ExpectedVersion*" -or $vv -like "$ExpectedVersion*")
            } | Select-Object -First 1
            if (-not $pick) { $pick = $r.Rows | Select-Object -First 1 }
            $inst = Get-WingetTableField $pick @('Version', 'Sürüm')
            $avail = Get-WingetTableField $pick @('Available', 'Mevcut')
            if ($inst -match '^>\s*(\S+)$') { $inst = $matches[1] } # display quirk
            $name = Get-WingetTableField $pick @('Name', 'Ad')
            $rid = Get-WingetTableField $pick @('Id')
            return [pscustomobject]@{ Found = $true; Id = $rid; Name = $name; InstalledVersion = $inst; AvailableVersion = $avail; Source = 'winget query'; Ambiguous = ($r.Rows.Count -gt 1) }
        }
    }
    return [pscustomobject]@{ Found = $false; Id = $null; Name = $null; InstalledVersion = $null; AvailableVersion = $null; Source = $null }
}

function Get-PythonWingetId {
    # Compatibility helper; prefer Resolve-PythonWingetPackage for ID + installed state.
    $pkg = Resolve-PythonWingetPackage
    if ($pkg -and $pkg.Found) { return $pkg.Id }
    try {
        $ver = & $script:PythonCommand --version 2>&1 | Select-String -Pattern 'Python (\d+\.\d+)'
        if ($ver) { return "$($script:PythonWingetIdPrefix)$($ver.Matches[0].Groups[1].Value)" }
    } catch { }
    return $null
}

function Resolve-PythonWingetPackage {
    $current = if (Test-Command $script:PythonCommand) { Get-PythonVersion } else { $null }
    $mm = $null
    if ($current -and $current -match '^(\d+\.\d+)') { $mm = $matches[1] }
    $candidates = @()
    if ($mm) { $candidates += "$($script:PythonWingetIdPrefix)$mm" }
    $candidates += @($script:PythonWingetIdPrefix + '3')
    # The Python install manager's winget package describes the manager itself;
    # its version is never a runtime target. Runtimes the manager installs are
    # resolved through its own index in Get-PyManagerRuntimeLatest.
    $query = if ($mm) { "Python $mm" } else { 'Python' }
    $pkg = Resolve-WingetPackage -CandidateIds $candidates -NameQuery $query -ExpectedVersion $current
    if ($pkg.Found) { return $pkg }
    # Last resort: broad query, pick best Python.Python.* row
    $r = Invoke-WingetList -Arguments @('list')
    $rows = @($r.Rows | Where-Object { (Get-WingetTableField $_ @('Id')) -like ($script:PythonWingetIdPrefix + '*') })
    if ($mm) {
        $rows = @($rows | Where-Object {
            $idv = Get-WingetTableField $_ @('Id'); $vv = Get-WingetTableField $_ @('Version', 'Sürüm')
            $idv -eq "$($script:PythonWingetIdPrefix)$mm" -or $vv -eq $current -or $vv -like "*> $current*"
        })
    }
    if ($rows.Count -gt 0) {
        $row = $rows | Select-Object -First 1
        $inst = Get-WingetTableField $row @('Version', 'Sürüm'); if ($inst -match '^>\s*(\S+)$') { $inst = $matches[1] }
        return [pscustomobject]@{ Found = $true; Id = (Get-WingetTableField $row @('Id')); Name = (Get-WingetTableField $row @('Name', 'Ad')); InstalledVersion = $inst; AvailableVersion = (Get-WingetTableField $row @('Available', 'Mevcut')); Source = 'winget list scan'; Ambiguous = ($rows.Count -gt 1) }
    }
    return [pscustomobject]@{ Found = $false; Id = $(if ($mm) { "$($script:PythonWingetIdPrefix)$mm" } else { $null }); Name = $null; InstalledVersion = $null; AvailableVersion = $null; Source = $null }
}

function Get-PythonVersion {
    $ver = & $script:PythonCommand --version 2>&1 | Select-String -Pattern 'Python (\d+\.\d+\.\d+)'
    if ($ver) { return $ver.Matches[0].Groups[1].Value }
    return 'unknown'
}

function Get-PyManagerRuntimeLatest {
    # Latest runtime for a major.minor family from the Python install manager's
    # own online index - the same source `pymanager install` installs from.
    # The manager's winget package version is the manager's own version and must
    # never be used as the runtime target (regression: 3.15.2 -> 26.5.240.0).
    param([string]$Family)
    if (-not $Family -or -not (Test-Command $script:PythonManagerCommand)) { return $null }
    # Windows PowerShell 5.1 turns native stderr lines into terminating errors
    # under ErrorActionPreference=Stop; the manager writes proxy warnings to
    # stderr on every run, so relax the preference around the call only.
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & $script:PythonManagerCommand @('list', '--online', '-1', '-f', 'jsonl', $Family) 2>&1
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if ($LASTEXITCODE -ne 0) { return $null }
    $jsonLine = @($raw | Out-String) -split "`r?`n" |
        Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -First 1
    if (-not $jsonLine) { return $null }
    try { $record = $jsonLine | ConvertFrom-Json } catch { return $null }
    $version = [string]$record.'sort-version'
    if (-not $version) { return $null }
    return [pscustomobject]@{ Version = $version; Tag = [string]$record.tag; Source = 'pymanager index' }
}

function ConvertFrom-PyLauncherList {
    param([string[]]$Lines)
    # Parses `py --list` output. Measured shape on this host:
    #   -V:3.15 *        Python 3.15.3
    #   -V:3.12          Python 3.12 (64-bit)
    # The asterisk marks the default interpreter. The invocation selector is
    # derived from the major.minor family (-3.12), never from the list token.
    $items = @()
    foreach ($line in $Lines) {
        if ($line -match '^\s*(-V:\S+|-?\d+\.\d+\S*)\s+(\*)?\s*(.+?)\s*$') {
            $token = $Matches[1]
            $isDefault = ($Matches[2] -eq '*')
            $description = $Matches[3]
            $mm = $null
            if ($token -match '(\d+\.\d+)') { $mm = $Matches[1] }
            if (-not $mm) { continue }
            $items += [pscustomobject]@{
                ListToken   = $token
                Selector    = "-$mm"
                MajorMinor  = $mm
                IsDefault   = $isDefault
                Description = $description
            }
        }
    }
    return ,@($items)
}

function ConvertFrom-PipOutdatedJson {
    param([string]$Json)
    # Reads the entries of a `pip list --outdated --format=json` payload and
    # keeps their shape. The array must be read as a whole: piping it through
    # ConvertFrom-Json emits the array as one object under Windows PowerShell
    # 5.1, so @(... | ConvertFrom-Json).Count returned 1 for any array, an
    # empty one included, while PowerShell 7 enumerated it; two engines
    # reported different numbers for the same host. -InputObject gives both
    # one shape. An empty payload and an empty array both mean "no entry",
    # while $null means the payload could not be read, because a failed read
    # must never read as an empty (up-to-date) list.
    if ([string]::IsNullOrWhiteSpace($Json)) { return $null }
    try { $parsed = ConvertFrom-Json -InputObject $Json -ErrorAction Stop } catch { return $null }
    if ($null -eq $parsed) { return ,@() }
    if ($parsed -is [System.Array]) { return ,$parsed }
    return ,@($parsed)
}

function Get-InterpreterPipAudit {
    param([string]$Selector, [switch]$IncludeOutdated)
    $pipVersion = 'unknown'
    $outdatedCount = $null
    try {
        $verCapture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @($Selector, '-m', 'pip', '--version') -DiscardError
        if ($verCapture.Output -match 'pip ([\d.]+)') { $pipVersion = $Matches[1] }
    } catch { }
    if ($IncludeOutdated) {
        try {
            $listCapture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @($Selector, '-m', 'pip', 'list', '--outdated', '--format=json') -DiscardError
            if ($listCapture.ExitCode -eq 0) {
                $outdatedList = ConvertFrom-PipOutdatedJson -Json $listCapture.Output
                if ($null -ne $outdatedList) { $outdatedCount = $outdatedList.Count }
            }
        } catch { }
    }
    return [pscustomobject]@{ PipVersion = $pipVersion; OutdatedCount = $outdatedCount }
}

function Format-PipOutdatedCount {
    param([bool]$IsDefault, $Count)
    # The default interpreter's packages are listed by the pip section below,
    # so its line points there; a non-default series reports its own count,
    # and an unreadable count stays Unknown instead of borrowing the default
    # section's numbers.
    if ($IsDefault) { return (T '(see pip packages below)' '(aşağıdaki pip paketlerine bakın)') }
    if ($null -ne $Count) { return [string]$Count }
    return (T 'unknown' 'bilinmiyor')
}

function Get-PyLauncherInventory {
    # Read-only audit of every interpreter the py launcher has registered.
    # The default interpreter keeps the existing Python runtime row; every
    # other series is reported (exact version, its own pip, its outdated pip
    # count) and never updated, installed or repointed here, so a deliberately
    # pinned series stays exactly as installed.
    $items = @()
    if (-not (Test-Command $script:PythonCommand)) { return ,@($items) }
    try {
        $listCapture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('--list') -DiscardError
        if ($listCapture.ExitCode -ne 0) { return ,@($items) }
        $entries = ConvertFrom-PyLauncherList -Lines @($listCapture.Output -split "`r?`n")
    } catch {
        return ,@($items)
    }
    foreach ($entry in $entries) {
        $version = 'unknown'
        try {
            $verCapture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @($entry.Selector, '--version') -DiscardError
            if ($verCapture.Output -match 'Python (\d+\.\d+\.\d+)') { $version = $Matches[1] }
        } catch { }
        if ($version -eq 'unknown' -and $entry.Description -match '(\d+\.\d+\.\d+)') { $version = $Matches[1] }
        $pipAudit = Get-InterpreterPipAudit -Selector $entry.Selector -IncludeOutdated:(-not $entry.IsDefault)
        $items += [pscustomobject]@{
            ListToken       = $entry.ListToken
            Selector        = $entry.Selector
            MajorMinor      = $entry.MajorMinor
            IsDefault       = $entry.IsDefault
            Version         = $version
            PipVersion      = $pipAudit.PipVersion
            PipOutdatedCount = $pipAudit.OutdatedCount
        }
    }
    return ,@($items)
}

function ConvertFrom-PyManagerList {
    param([string[]]$Lines)
    # Parses `pymanager list`. Measured shape on this host:
    #   3.15[-64]  *  Python 3.15.3         PythonCore  3.15.3   python3[-64].exe, ...
    #   3.12          Python 3.12 (64-bit)  PythonCore  3.12.10
    # Header, separator and the unmanaged-runtimes note line do not match.
    $items = @()
    foreach ($line in $Lines) {
        if ($line -match '^(?<Tag>\S+)\s+(?<Star>\*)?\s*Python\s+.*?\s{2,}PythonCore\s+(?<Version>\d+\.\d+\.\d+)') {
            $items += [pscustomobject]@{ Tag = $Matches.Tag; Version = $Matches.Version; IsDefault = ($Matches.Star -eq '*') }
        }
    }
    return ,@($items)
}

function Get-PyManagerInventory {
    $runtimes = @()
    if (Test-Command $script:PythonManagerCommand) {
        try {
            $capture = Invoke-NativeCapture -Command $script:PythonManagerCommand -Arguments @('list') -DiscardError
            if ($capture.ExitCode -eq 0) { $runtimes = ConvertFrom-PyManagerList -Lines @($capture.Output -split "`r?`n") }
        } catch { }
    }
    return ,@($runtimes)
}

function Get-PythonManagerVersion {
    # The install manager's own version, for reporting only. It is never a
    # runtime target (see Get-PyManagerRuntimeLatest).
    if (-not (Test-Command $script:WingetCommand)) { return 'unknown' }
    try {
        $r = Invoke-WingetList -Arguments @('list', '--id', $script:PythonManagerWingetId, '--exact')
        $row = @($r.Rows | Where-Object { (Get-WingetTableField $_ @('Id')) -eq $script:PythonManagerWingetId }) | Select-Object -First 1
        if ($row) {
            $version = Get-WingetTableField $row @('Version', 'Sürüm')
            if ($version -match '^>\s*(\S+)$') { $version = $Matches[1] }
            if ($version) { return $version }
        }
    } catch { }
    return 'unknown'
}

function Get-PyLauncherVersion {
    try {
        $pyPath = (Get-Command $script:PythonCommand -ErrorAction Stop).Source
        $fileVersion = (Get-Item -LiteralPath $pyPath).VersionInfo.FileVersion
        if ($fileVersion) { return $fileVersion }
    } catch { }
    return 'unknown'
}

function Get-PyLauncherUpdate {
    # Read-only detection of a Python Launcher update through winget, the
    # same source WinGet-Upgrade applies it from. Reporting only: this
    # script never upgrades the launcher itself (WinGet-Upgrade owns it via
    # --all), so a newer available version is named in the log instead of
    # passing unnoticed. Returns the available version string or $null.
    if (-not (Test-Command $script:WingetCommand)) { return $null }
    try {
        $r = Invoke-WingetList -Arguments @('list', '--id', $script:PythonLauncherWingetId, '--exact')
        $row = @($r.Rows | Where-Object { (Get-WingetTableField $_ @('Id')) -eq $script:PythonLauncherWingetId }) | Select-Object -First 1
        if ($row) {
            $available = Get-WingetTableField $row @('Available', 'Mevcut')
            if ($available) { return $available }
        }
    } catch { }
    return $null
}

function Get-PipVersion {
    $out = & $script:PythonCommand -m pip --version 2>&1
    $match = [System.Text.RegularExpressions.Regex]::Match($out, 'pip ([\d.]+)')
    if ($match.Success) { return $match.Groups[1].Value }
    return 'unknown'
}

function Get-NodeVersion {
    $ver = & $script:NodeCommand --version 2>&1
    return $ver.Trim().TrimStart('v')
}

function Get-NpmVersion {
    $ver = & $script:NpmCommand --version 2>&1
    return $ver.Trim()
}

function Get-NativeFailureTail {
    param([string]$Command, [string[]]$Arguments, [int]$LineCount = 3)
    # A native command explains a failure on stderr, which the JSON read
    # discards. This re-reads the failing command once with stderr merged and
    # returns its last non-empty lines, joined and capped, so the log names
    # the cause instead of only the exit code.
    try {
        $merged = Invoke-NativeCapture -Command $Command -Arguments $Arguments
        $tail = @($merged.Output -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Last $LineCount)
        if ($tail.Count -eq 0) { return (T 'no error text' 'hata metni yok') }
        $text = $tail -join ' | '
        if ($text.Length -gt 300) { $text = $text.Substring(0, 300) + ' ...' }
        return $text
    } catch {
        return $_.Exception.Message
    }
}

function Get-PipOutdated {
    # Returns the outdated package list as an array (@() when pip reports
    # none) or $null when the list could not be read. $null is not an empty
    # list: a failed read that reads as "0 packages" is false good news, and
    # the old piped read also let a pip failure reach the trap under Windows
    # PowerShell 5.1 and end the whole run. Both the JSON parse and the native
    # call now report the failure instead.
    $capture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pip', 'list', '--outdated', '--format=json') -DiscardError
    if ($capture.ExitCode -eq 0) {
        $list = ConvertFrom-PipOutdatedJson -Json $capture.Output
        # The comma keeps an empty list an empty array: a bare return of @()
        # emits nothing and the caller would read it as $null (Unknown).
        if ($null -ne $list) { return ,$list }
    }
    $cause = Get-NativeFailureTail -Command $script:PythonCommand -Arguments @('-m', 'pip', 'list', '--outdated', '--format=json')
    Write-Log (T ('pip list --outdated could not be read (exit {0}): {1}' -f $capture.ExitCode, $cause) ('pip list --outdated okunamadı (çıkış {0}): {1}' -f $capture.ExitCode, $cause)) 'WARN'
    return $null
}

function Test-PipMetadataHealth {
    # Every pip read needs every installed distribution's metadata, so one
    # dist-info left half-removed by an upgrade (pip renames before deleting,
    # and a file locked on Windows survives the rename) makes `pip list`,
    # `pip list --outdated` and anything else that scans the installed set
    # fail. `pip list --format=json` reads that set without touching an index,
    # so it isolates metadata health from a network failure. Returns $true when
    # the set reads and $false when it does not, naming the cause in a warning.
    $capture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pip', 'list', '--format=json') -DiscardError
    if ($capture.ExitCode -eq 0) { return $true }
    $cause = Get-NativeFailureTail -Command $script:PythonCommand -Arguments @('-m', 'pip', 'list', '--format=json')
    Write-Log (T ('pip metadata is unreadable after the upgrade (exit {0}): {1}' -f $capture.ExitCode, $cause) ('yükseltmeden sonra pip metadata okunamıyor (çıkış {0}): {1}' -f $capture.ExitCode, $cause)) 'WARN'
    return $false
}

function Get-PipxList {
    # Returns pipx-managed packages as array of {Name, Version}; $null means the
    # list could not be read, which is a gap the caller must report, not an
    # empty list that would read as "everything is up to date".
    # pipx packages live in isolated venvs and are invisible to pip list --outdated.
    if (-not (Test-Command $script:PythonCommand)) { return $null }
    try {
        $capture = Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pipx', 'list', '--json') -DiscardError
        $json = $capture.Output
        $exit = $capture.ExitCode
        if ($exit -ne 0) {
            Write-Log (T ('pipx list failed with exit code {0}' -f $exit) ('pipx listesi {0} çıkış koduyla başarısız oldu' -f $exit)) 'WARN'
            return $null
        }
        if (-not $json -or $json.Trim() -eq '' -or $json.Trim() -eq '{}') { return ,@() }
        $obj = $json | ConvertFrom-Json
        $items = @()
        if ($obj.venvs) {
            foreach ($name in $obj.venvs.PSObject.Properties.Name) {
                $venv = $obj.venvs.$name
                $pkg = $venv.metadata.main_package
                $items += [pscustomobject]@{
                    Name   = [string]$pkg.package
                    Version = [string]$pkg.package_version
                }
            }
        }
        # The comma keeps an empty result an empty array instead of $null.
        return ,@($items)
    } catch {
        Write-Log (T ('pipx list failed: {0}' -f $_.Exception.Message) ('pipx listesi alınamadı: {0}' -f $_.Exception.Message)) 'WARN'
        return $null
    }
}

function Resolve-PipxInstallMode {
    param([string]$ListJson, [string]$ShowOutput)
    # 'pipx' when pipx manages itself (a venv named pipx in "pipx list"), 'pip'
    # when it is a regular pip package, and 'unknown' when neither output proves
    # it. The two installs need different upgrade commands.
    if ($ListJson) {
        try { $obj = $ListJson | ConvertFrom-Json } catch { $obj = $null }
        if ($obj -and $obj.venvs -and (@($obj.venvs.PSObject.Properties.Name) -contains 'pipx')) {
            return 'pipx'
        }
    }
    if ($ShowOutput -match '(?m)^Name:\s*pipx\s*$') { return 'pip' }
    return 'unknown'
}

function Get-PipxInstallMode {
    if (-not (Test-Command $script:PythonCommand)) { return 'unknown' }
    $listJson = ''
    $show = ''
    try {
        $listJson = (Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pipx', 'list', '--json') -DiscardError).Output
        $show = (Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pip', 'show', 'pipx') -DiscardError).Output
    } catch { }
    return Resolve-PipxInstallMode -ListJson $listJson -ShowOutput $show
}

function Resolve-PipxUpgradePlan {
    param([string]$Installed, [string]$Target, [string]$Mode)
    # The pip packages step runs before this one and upgrades pipx as a regular
    # package, so an installed version that already matches the target needs no
    # second command. Otherwise the manager that installed pipx owns the
    # upgrade: a pipx-managed pipx upgrades itself, while the documented
    # "py -m pip install pipx" setup is upgraded by pip.
    if ($Installed -and $Target -and $Installed -ne 'unknown' -and $Installed -eq $Target) {
        return [pscustomobject]@{ Kind = 'done'; Arguments = @() }
    }
    switch ($Mode) {
        'pipx' { return [pscustomobject]@{ Kind = 'self'; Arguments = @('-m', 'pipx', 'upgrade', 'pipx') } }
        'pip' { return [pscustomobject]@{ Kind = 'pip'; Arguments = @('-m', 'pip', 'install', '--upgrade', 'pipx') } }
        default { return [pscustomobject]@{ Kind = 'unknown'; Arguments = @() } }
    }
}

function Get-PipxVersion {
    # pipx prints its own version as "1.19.1"; some builds prefix the name.
    if (-not (Test-Command $script:PythonCommand)) { return 'unknown' }
    try {
        $out = (Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pipx', '--version')).Output
        if ($out -match '(\d+(?:\.\d+)+)') { return $matches[1] }
    } catch { }
    return 'unknown'
}

function Get-PipxLatestVersion {
    param([string]$Package)
    # Queries PyPI index for the latest version of a pipx-managed package (non-mutating).
    if (-not (Test-Command $script:PythonCommand)) { return $null }
    try {
        $idxOut = (Invoke-NativeCapture -Command $script:PythonCommand -Arguments @('-m', 'pip', 'index', 'versions', $Package)).Output
        $ver = Get-LatestFromIndexVersions -Text $idxOut
        if ($ver) { return $ver }
        # Fallback: first line "pkgname (latest)"
        $first = ($idxOut -split "`r?`n" | Where-Object { $_ -match '^\S+\s*\(\S+\)' } | Select-Object -First 1)
        if ($first -match '\(\s*([\d.]+)\s*\)') { return $matches[1] }
    } catch { }
    return $null
}

function Get-NpmOutdatedGlobal {
    # Returns array of outdated global npm packages.
    # npm outdated -g --json returns an object keyed by package name:
    # {"pkg":{"current":"1.0.0","wanted":"1.0.0","latest":"2.0.0",...}}
    $items = @()
    try {
        $raw = & $script:NpmCommand outdated -g --json 2>$null | Out-String
        if ($raw -and $raw.Trim() -and $raw.Trim() -ne '{}') {
            $obj = $raw | ConvertFrom-Json
            if ($obj) {
                foreach ($prop in @($obj.PSObject.Properties)) {
                    if (-not $prop.Name) { continue }
                    $v = $prop.Value
                    $items += [pscustomobject]@{
                        name    = [string]$prop.Name
                        current = [string]$v.current
                        wanted  = [string]$v.wanted
                        latest  = [string]$v.latest
                    }
                }
            }
        }
    } catch { }
    if ($items.Count -gt 0) { return @($items) }
    # Fallback: parse text output
    $text = & $script:NpmCommand outdated -g 2>$null
    if ($text) {
        $text -split "`n" | ForEach-Object {
            # npm outdated output: Package  Current  Wanted  Latest  Location
            if ($_ -match '^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)') {
                $items += [pscustomobject]@{ name = $matches[1]; current = $matches[2]; wanted = $matches[3]; latest = $matches[4] }
            }
        }
    }
    return @($items)
}

function Get-WingetPackageStatus {
    param([string[]]$CandidateIds, [string]$NameQuery = '', [string]$ExpectedVersion = '')
    # Returns: @{ Found; Id; Installed; Available; Parseable; NoUpgradeMatch; Source; Note }
    $pkg = Resolve-WingetPackage -CandidateIds $CandidateIds -NameQuery $NameQuery -ExpectedVersion $ExpectedVersion
    $primaryId = if ($pkg.Found -and $pkg.Id) { $pkg.Id } elseif ($CandidateIds -and $CandidateIds.Count -gt 0) { $CandidateIds[0] } else { $null }
    $wingetStatus = [pscustomobject]@{ Found = [bool]$pkg.Found; Id = $primaryId; Installed = $pkg.InstalledVersion; Available = $pkg.AvailableVersion; Parseable = $false; NoUpgradeMatch = $false; Source = $pkg.Source; Note = $null }
    if ($pkg.Found -and $pkg.AvailableVersion) { $wingetStatus.Parseable = $true; return $wingetStatus }
    if (-not $primaryId) { $wingetStatus.Note = T 'winget ID could not be resolved' 'winget kimliği çözümlenemedi'; return $wingetStatus }
    # Precise upgrade probe (winget v1.29+: lists only upgradable matches).
    $ua = Invoke-WingetList -Arguments @('list', '--id', $primaryId, '--exact', '--upgrade-available')
    if ($ua.NoMatch) {
        $wingetStatus.NoUpgradeMatch = $true
        $wingetStatus.Parseable = $true
        if ($wingetStatus.Installed) { $wingetStatus.Note = T 'no upgrade (--upgrade-available)' 'yükseltme yok (--upgrade-available)' }
        return $wingetStatus
    }
    if ($ua.Rows.Count -gt 0) {
        $row = $ua.Rows | Select-Object -First 1
        $avail = Get-WingetTableField $row @('Available', 'Mevcut')
        $inst = Get-WingetTableField $row @('Version', 'Sürüm')
        if ($inst) { $wingetStatus.Installed = $inst }
        if ($avail) { $wingetStatus.Available = $avail; $wingetStatus.Parseable = $true; $wingetStatus.Source = 'winget --upgrade-available' }
        return $wingetStatus
    }
    # Regex fallback: extract Available version from raw output when structured parsing fails.
    $rawLine = $ua.Output -split "`r?`n" | Where-Object { $_ -match [regex]::Escape($primaryId) } | Select-Object -First 1
    if ($rawLine) {
        $verRe = '\d+(?:\.\d+)+(?:[-\+][A-Za-z0-9.\-]+)?'
        $m = [regex]::Match($rawLine, ([regex]::Escape($primaryId) + '\s+(' + $verRe + ')\s+(' + $verRe + ')'))
        if ($m.Success) {
            if (-not $wingetStatus.Installed) { $wingetStatus.Installed = $m.Groups[1].Value }
            $wingetStatus.Available = $m.Groups[2].Value
            $wingetStatus.Parseable = $true
            $wingetStatus.Source = 'winget --upgrade-available (regex)'
            return $wingetStatus
        }
    }
    # Fallback: parse raw head for diagnostics; never claim up-to-date from unparseable output.
    $head = (($ua.Output -split "`r?`n" | Where-Object { $_ -and $_ -notmatch '^-+$' } | Select-Object -First 3) -join ' | ')
    Write-Log (T ('winget ({0}): target version field not parsed; raw header: {1}' -f $primaryId, $head) ('winget ({0}): hedef sürüm alanı çözümlenemedi; ham başlık: {1}' -f $primaryId, $head)) 'DEBUG'
    $wingetStatus.Note = T 'target version not determined (unparseable output)' 'hedef sürüm belirlenemedi (çözümlenemeyen çıktı)'
    return $wingetStatus
}

function Compare-ToolVersion {
    param([string]$Candidate, [string]$Current)
    # Numeric, component-wise comparison with missing components read as zero:
    # 7.7.0 and 7.7.0.0 are the same version. pwsh reports three components
    # while winget reports four, so a plain string comparison claims an update
    # on every run. [version] cannot be used: it reads an unspecified
    # component as -1, which makes 7.7.0 smaller than 7.7.0.0.
    # Returns Newer / Same / Older / Unknown.
    $shape = '^\d{1,9}(\.\d{1,9}){0,3}$'
    if ($Candidate -notmatch $shape -or $Current -notmatch $shape) { return $script:StateUnknown }
    $candidateParts = @($Candidate.Split('.') | ForEach-Object { [int]$_ })
    $currentParts = @($Current.Split('.') | ForEach-Object { [int]$_ })
    $count = [Math]::Max($candidateParts.Count, $currentParts.Count)
    for ($i = 0; $i -lt $count; $i++) {
        $candidatePart = if ($i -lt $candidateParts.Count) { $candidateParts[$i] } else { 0 }
        $currentPart = if ($i -lt $currentParts.Count) { $currentParts[$i] } else { 0 }
        if ($candidatePart -gt $currentPart) { return 'Newer' }
        if ($candidatePart -lt $currentPart) { return 'Older' }
    }
    return 'Same'
}

function Check-WingetUpdateAvailable {
    param([string]$Id)
    # Compatibility wrapper: returns available version or $null; callers must treat $null as unknown, not current.
    $s = Get-WingetPackageStatus -CandidateIds @($Id)
    if ($s.Available) { return $s.Available }
    return $null
}

function Get-ComponentLabel {
    # Display-only translation. The stored Component value stays English so the
    # JSON report and the internal comparisons keep one stable vocabulary.
    param([string]$Component)
    switch ($Component) {
        $script:Components.PythonRuntime { return (T $script:Components.PythonRuntime 'Python çalışma zamanı') }
        $script:Components.PipPackages { return (T $script:Components.PipPackages 'pip paketleri') }
        $script:Components.PipxPackages { return (T $script:Components.PipxPackages 'pipx paketleri') }
        $script:Components.NodeRuntime { return (T $script:Components.NodeRuntime 'Node.js çalışma zamanı') }
        $script:Components.NpmPackages { return (T $script:Components.NpmPackages 'npm paketleri') }
        default { return $Component }
    }
}

function Get-ActionLabel {
    # Display-only translation for plan actions and result statuses. The stored
    # values stay English because the phase totals and the JSON report match on them.
    param([string]$Action)
    switch ($Action) {
        $script:StateUpdateAvailable  { return (T $script:StateUpdateAvailable 'Güncelleme var') }
        $script:StateUpToDate        { return (T $script:StateUpToDate 'Güncel') }
        $script:StateSkipped           { return (T $script:StateSkipped 'Atlandı') }
        $script:StateSkip              { return (T $script:StateSkip 'Atla') }
        $script:StateUnknown           { return (T $script:StateUnknown 'Bilinmiyor') }
        $script:StateUpdated           { return (T $script:StateUpdated 'Güncellendi') }
        $script:StatePartiallyUpdated { return (T $script:StatePartiallyUpdated 'Kısmen güncellendi') }
        $script:StateError             { return (T $script:StateError 'Hata') }
        default { return $Action }
    }
}

function Set-Plan {
    param([string]$Component, [string]$Action, [string]$Current = '', [string]$Target = '', [string]$Details = '')
    $idx = $script:Plan | Where-Object { $_.Component -eq $Component }
    if ($idx) {
        $idx.Action = $Action
        if ($Current) { $idx.Current = $Current }
        if ($Target)  { $idx.Target  = $Target }
        if ($Details) { $idx.Details = $Details }
    }
    # Announce each component as its check ends; this is the only per-component line.
    $detail = if ($Details) { " ($Details)" } else { '' }
    # A single value is shown once; equal versions and an empty target never
    # render a dangling or repeated arrow.
    $range = if ($Current -and $Target -and $Target -ne $Current) { " [$Current -> $Target]" } elseif ($Current) { " [$Current]" } else { '' }
    $liveLevel = if ($Action -eq $script:StateUpdateAvailable) { 'UPDATE' } else { 'INFO' }
    Write-Log "    $(Get-ComponentLabel $Component): $(Get-ActionLabel $Action)$range$detail" $liveLevel
}

# Fail-closed invariant: the execution report must always be the full,
# thirteen-row collector. A rebound variable must never degrade into a single
# scalar that renders as an empty "Results" row while the run still says success.
function Assert-ResultCollector {
    param([string]$Where = 'check')

    $rows = @($script:Result)
    $problems = @()
    if ($rows.Count -ne $script:ResultComponentNames.Count) {
        $problems += "row count $($rows.Count) != $($script:ResultComponentNames.Count)"
    }
    foreach ($name in $script:ResultComponentNames) {
        $matched = @($rows | Where-Object { $_ -is [System.Collections.IDictionary] -and $_.Component -eq $name })
        if ($matched.Count -ne 1) { $problems += "component '$name' matched $($matched.Count) times" }
    }
    foreach ($row in $rows) {
        if ($row -isnot [System.Collections.IDictionary]) { continue }
        foreach ($field in @('Component', 'Status')) {
            $value = $row[$field]
            if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) {
                $problems += "row with empty $field"
            }
        }
    }
    if ($problems.Count -gt 0) {
        throw "[ResultCollector] Invalid result collector at $Where : $($problems -join '; ')"
    }
}

function Set-Result {
    param([string]$Component, [string]$Status, [string]$Before = '', [string]$After = '', [string]$Details = '')
    Assert-ResultCollector -Where "Set-Result:$Component"
    $idx = $script:Result | Where-Object { $_.Component -eq $Component }
    if ($idx) {
        $idx.Status = $Status
        if ($Before) { $idx.Before = $Before }
        if ($After)  { $idx.After  = $After }
        if ($Details) { $idx.Details = $Details }
    }
    # Only components with a planned update get a second line in phase 2.
    # Everything else was already shown in phase 1; repeating it is noise.
    $planned = @($script:Plan | Where-Object { $_.Component -eq $Component -and $_.Action -eq $script:StateUpdateAvailable })
    if ($planned.Count -eq 0) { return }

    $after = if ($After) { $After } elseif ($Before) { $Before } else { '' }
    $detail = if ($Details) { " ($Details)" } else { '' }
    $rowLevel = switch -Regex ($Status) {
        '^(Updated|Up to date)$' { 'OK'; break }
        '^Partially updated$' { 'WARN'; break }
        '^Error$' { 'ERROR'; break }
        default { 'INFO' }
    }
    Write-Log "    $(Get-ComponentLabel $Component): $(Get-ActionLabel $Status) [$after]$detail" $rowLevel
}

function Show-PlanItems {
    param([string]$Component)
    # Package names are written where they are detected, not again in a
    # closing table. The JSON report still carries the full Items array.
    $row = @($script:Plan | Where-Object { $_.Component -eq $Component }) | Select-Object -First 1
    # @($null) is a one-element array: without this guard an unknown component
    # or an empty Items array would emit a blank "      - " line.
    if (-not $row -or -not $row.Items) { return }
    foreach ($item in @($row.Items)) { Write-Log "      - $item" }
}

function Show-PhaseOneTotals {

    # Closing count for phase 1: the number and the names, nothing else.
    $updates = @($script:Plan | Where-Object { $_.Action -eq $script:StateUpdateAvailable })
    $names = ($updates | ForEach-Object { Get-ComponentLabel $_.Component }) -join ', '

    Write-Log ""

    if ($updates.Count -gt 0) {
        Write-Log (T ('1/2 Found {0} update(s): {1}' -f $updates.Count, $names) ('1/2 {0} güncelleme bulundu: {1}' -f $updates.Count, $names)) 'UPDATE'
    } else {
        Write-Log (T '1/2 Found 0 update(s)' '1/2 Güncelleme bulunamadı') 'OK'
    }

    Write-Log ""

}

function Show-PhaseTotals {
    param([array]$PlanRows, [array]$ResultRows)

    # Planned rows whose operation finished without an Error or partial state.
    # "Up to date" here means the update was attempted and nothing was left to
    # change; the live component lines above still show the distinction.
    $planned = @($PlanRows | Where-Object { $_.Action -eq $script:StateUpdateAvailable })
    $plannedNames = @($planned | ForEach-Object { $_.Component })
    $applied = @($ResultRows | Where-Object { $plannedNames -contains $_.Component -and $_.Status -in @($script:StateUpdated, $script:StateUpToDate) })

    if ($planned.Count -eq 0) {
        Write-Log (T '2/2 No component updates to apply' '2/2 Uygulanacak bileşen güncellemesi yok') 'OK'
        return
    }

    $level = if ($applied.Count -eq $planned.Count) { 'OK' } else { 'WARN' }
    Write-Log (T ('2/2 {0} of {1} component update(s) applied successfully' -f $applied.Count, $planned.Count) ('2/2 {1} bileşen güncellemesinden {0} tanesi başarıyla uygulandı' -f $applied.Count, $planned.Count)) $level

}

Write-Log (T 'Component updater' 'Bileşen güncelleyici') 'STEP'
if ($Check) { Write-Log (T 'CHECK MODE: no changes will be made' 'DENETİM MODU: değişiklik yapılmayacak') 'INFO' }

# ============================================================
# PHASE 1: DETECTION — Build the PLAN (what WILL be updated)
# ============================================================
Write-Log (T '1/2 Checking...' '1/2 Denetleniyor...') 'STEP'

# --- Python runtime ---
Write-Log "  - Python (winget/pymanager)" 'INFO'

$pyWingetId = $null
$pyCurrent = 'unknown'
$script:PyUpdateVia = $script:WingetCommand
$script:PyManagerTag = $null
if (Test-Command $script:WingetCommand -and (Test-Command $script:PythonCommand)) {
    $pyCurrent = Get-PythonVersion
    $pyPkg = Resolve-PythonWingetPackage
    $pyWingetId = $pyPkg.Id
    # A winget row is only trusted as the runtime's package when it really
    # describes the running runtime (classic python.org installs, where the
    # winget package version equals the runtime version). A mismatched row
    # (for example winget correlating the manager-era runtime to another
    # package id) falls through to the Python install manager instead.
    $pyRowMatchesRuntime = $false
    if ($pyPkg.Found -and $pyPkg.InstalledVersion) {
        $pyInstNorm = if ($pyPkg.InstalledVersion -match '^>\s*(\S+)$') { $matches[1] } else { $pyPkg.InstalledVersion }
        $pyRowMatchesRuntime = ($pyInstNorm -eq $pyCurrent)
    }
    if ($pyPkg.Found -and $pyRowMatchesRuntime) {
        $pyStatus = Get-WingetPackageStatus -CandidateIds @($pyWingetId) -NameQuery $(if ($pyCurrent -match '^(\d+\.\d+)') { "Python $($matches[1])" } else { 'Python' }) -ExpectedVersion $pyCurrent
        if ($pyStatus.Id) { $pyWingetId = $pyStatus.Id }
        $pyDetail = "winget: $pyWingetId"
        if ($pyStatus.Source) { $pyDetail += (T ('; source: {0}' -f $pyStatus.Source) ('; kaynak: {0}' -f $pyStatus.Source)) }
        $pyCmp = Compare-ToolVersion -Candidate $pyStatus.Available -Current $pyCurrent
        if ($pyCmp -eq 'Newer') {
            Set-Plan $script:Components.PythonRuntime $script:StateUpdateAvailable $pyCurrent $pyStatus.Available $pyDetail
        } elseif ($pyCmp -in @('Same', 'Older') -or ($pyStatus.NoUpgradeMatch -and -not $pyStatus.Available)) {
            Set-Plan $script:Components.PythonRuntime $script:StateUpToDate $pyCurrent $pyCurrent $pyDetail
        } elseif (-not $pyWingetId) {
            Set-Plan $script:Components.PythonRuntime $script:StateSkipped $pyCurrent '' (T 'Version not detected / winget ID not found' 'Sürüm algılanamadı / winget kimliği bulunamadı')
        } else {
            Set-Plan $script:Components.PythonRuntime $script:StateUnknown $pyCurrent '' "$pyDetail; $($pyStatus.Note)"
        }
    } elseif (Test-Command $script:PythonManagerCommand) {
        # Manager-managed (or winget-untracked) runtime: the target version
        # comes from the manager's online index, never from the manager's own
        # winget package version.
        $pyWingetId = $null
        $pyFamily = if ($pyCurrent -match '^(\d+\.\d+)') { $matches[1] } else { $null }
        $pyMgr = Get-PyManagerRuntimeLatest -Family $pyFamily
        $pyDetail = if ($pyMgr) {
            (T ('pymanager tag {0}; source: {1}' -f $pyMgr.Tag, $pyMgr.Source) ('pymanager etiketi {0}; kaynak: {1}' -f $pyMgr.Tag, $pyMgr.Source))
        } else {
            (T 'pymanager index version not determined' 'pymanager dizininden sürüm belirlenemedi')
        }
        $pyCmp = Compare-ToolVersion -Candidate $(if ($pyMgr) { $pyMgr.Version } else { $null }) -Current $pyCurrent
        if ($pyCmp -eq 'Newer') {
            $script:PyUpdateVia = $script:PythonManagerCommand
            $script:PyManagerTag = $pyMgr.Tag
            Set-Plan $script:Components.PythonRuntime $script:StateUpdateAvailable $pyCurrent $pyMgr.Version $pyDetail
        } elseif ($pyCmp -in @('Same', 'Older')) {
            Set-Plan $script:Components.PythonRuntime $script:StateUpToDate $pyCurrent $pyCurrent $pyDetail
        } else {
            Set-Plan $script:Components.PythonRuntime $script:StateUnknown $pyCurrent '' $pyDetail
        }
    } elseif (-not $pyWingetId) {
        Set-Plan $script:Components.PythonRuntime $script:StateSkipped $pyCurrent '' (T 'Version not detected / winget ID not found' 'Sürüm algılanamadı / winget kimliği bulunamadı')
    } else {
        Set-Plan $script:Components.PythonRuntime $script:StateUnknown $pyCurrent '' "winget: $pyWingetId"
    }
} else {
    Set-Plan $script:Components.PythonRuntime $script:StateSkipped '' '' $(if (-not (Test-Command $script:WingetCommand)) { T 'winget not found' 'winget bulunamadı' } else { T 'py not found' 'py bulunamadı' })
}

# --- Python inventory (read-only audit of every registered interpreter) ---
# The runtime row above manages only the default interpreter's family. The
# inventory below additionally reports every other registered series with
# its own pip state, plus the manager and launcher versions, without ever
# updating, installing or repointing them: a deliberately pinned series
# (for example a kept 3.12) stays exactly as installed, and the default
# interpreter is never changed here.
$pyInventory = Get-PyLauncherInventory
foreach ($pyItem in $pyInventory) {
    $pyRole = if ($pyItem.IsDefault) { T 'default' 'varsayılan' } else { T 'non-default, manual only' 'varsayılan değil, yalnızca elle' }
    $pyOutdatedText = Format-PipOutdatedCount -IsDefault:$pyItem.IsDefault -Count $pyItem.PipOutdatedCount
    Write-Log (T ('    Python inventory: {0} ({1}) version {2}; pip {3}; outdated pip packages: {4}' -f $pyItem.ListToken, $pyRole, $pyItem.Version, $pyItem.PipVersion, $pyOutdatedText) ('    Python envanteri: {0} ({1}) sürüm {2}; pip {3}; eski pip paketleri: {4}' -f $pyItem.ListToken, $pyRole, $pyItem.Version, $pyItem.PipVersion, $pyOutdatedText)) 'INFO'
}
$pyManagerRuntimes = Get-PyManagerInventory
$pyManagerTags = if ($pyManagerRuntimes.Count -gt 0) { ($pyManagerRuntimes | ForEach-Object { '{0} ({1})' -f $_.Tag, $_.Version }) -join ', ' } else { T 'none detected' 'algılanmadı' }
$pyManagerVersion = Get-PythonManagerVersion
Write-Log (T ('    Python Install Manager: version {0}; managed/registered runtimes: {1}' -f $pyManagerVersion, $pyManagerTags) ('    Python Install Manager: sürüm {0}; yönetilen/kayıtlı çalışma zamanları: {1}' -f $pyManagerVersion, $pyManagerTags)) 'INFO'
$pyRegistered = ($pyInventory | ForEach-Object { $_.ListToken }) -join ', '
$pyLauncherVersion = Get-PyLauncherVersion
Write-Log (T ('    Python Launcher: version {0}; registered interpreters: {1}' -f $pyLauncherVersion, $pyRegistered) ('    Python Launcher: sürüm {0}; kayıtlı yorumlayıcılar: {1}' -f $pyLauncherVersion, $pyRegistered)) 'INFO'
$pyLauncherAvailable = Get-PyLauncherUpdate
if ($pyLauncherAvailable -and (Compare-ToolVersion -Candidate $pyLauncherAvailable -Current $pyLauncherVersion) -eq 'Newer') {
    Write-Log (T ('    Python Launcher update available: {0} -> {1} (WinGet-Upgrade.bat applies it)' -f $pyLauncherVersion, $pyLauncherAvailable) ('    Python Launcher güncellemesi mevcut: {0} -> {1} (WinGet-Upgrade.bat uygular)' -f $pyLauncherVersion, $pyLauncherAvailable)) 'WARN'
}

Write-Log "  - pip" 'INFO'

# --- pip ---
$pipCurrent = 'unknown'
if (Test-Command $script:PythonCommand) {
    $pipCurrent = Get-PipVersion
    # Check if pip upgrade available - use pip install --upgrade --dry-run --report for reliable JSON
    $pipLatest = $null
    $pipLatestSource = $null
    try {
        $pipReportTemp = [System.IO.Path]::GetTempFileName()
        $out = & $script:PythonCommand -m pip install --upgrade --dry-run --ignore-installed --report $pipReportTemp pip 2>&1
        if ($LASTEXITCODE -eq 0 -and (Test-Path $pipReportTemp)) {
            $pipReport = Get-Content $pipReportTemp -Raw | ConvertFrom-Json
            $inst = @($pipReport.install) | Where-Object { $_.metadata.name -eq 'pip' } | Select-Object -First 1
            if (-not $inst -and $pipReport.install -and $pipReport.install.Count -gt 0) { $inst = $pipReport.install[0] }
            if ($inst -and $inst.metadata.version) { $pipLatest = [string]$inst.metadata.version; $pipLatestSource = 'pip --report' }
        }
        Remove-Item $pipReportTemp -ErrorAction SilentlyContinue
    } catch { Remove-Item $pipReportTemp -ErrorAction SilentlyContinue }
    if (-not $pipLatest) {
        # Fallback: pip index versions (verified pip 26.x: "Available versions: <latest>, ...").
        # fast-deps is not a supported --use-feature on pip 26.x; avoid speculative flags.
        try {
            $idxOut = (& $script:PythonCommand -m pip index versions pip 2>&1 | Out-String)
            $pipLatest = Get-LatestFromIndexVersions -Text $idxOut
            if ($pipLatest) { $pipLatestSource = 'pip index versions' }
        } catch { }
    }
    $pipDetail = if ($pipLatestSource) { T ('source: {0}' -f $pipLatestSource) ('kaynak: {0}' -f $pipLatestSource) } else { T 'pip target version not determined' 'pip hedef sürümü belirlenemedi' }
    if ($pipLatest -and $pipLatest -ne $pipCurrent) {
        Set-Plan $script:Components.Pip $script:StateUpdateAvailable $pipCurrent $pipLatest $pipDetail
    } elseif ($pipLatest) {
        Set-Plan $script:Components.Pip $script:StateUpToDate $pipCurrent $pipCurrent $pipDetail
    } else {
        Set-Plan $script:Components.Pip $script:StateUnknown $pipCurrent '' $pipDetail
    }
} else {
    Set-Plan $script:Components.Pip $script:StateSkipped '' '' (T 'py not found' 'py bulunamadı')
}

# --- pip packages ---
if (Test-Command $script:PythonCommand) {
    $outdated = Get-PipOutdated
    if ($null -eq $outdated) {
        # The list could not be read; that is a gap in the check, not an
        # up-to-date result, so it is planned as Unknown and named.
        Set-Plan $script:Components.PipPackages $script:StateUnknown '' '' (T 'outdated list could not be read' 'eski paket listesi okunamadı')
    } elseif ($outdated.Count -gt 0) {
        $details = ($outdated | ForEach-Object { "$($_.name) $($_.version) -> $($_.latest_version)" }) -join ', '
        $countLabel = T ('{0} package(s)' -f $outdated.Count) ('{0} paket' -f $outdated.Count)
        Set-Plan $script:Components.PipPackages $script:StateUpdateAvailable $countLabel $countLabel $details
        $planRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.PipPackages }
        $planRow.Items = @($outdated | ForEach-Object { "$($_.name) $($_.version) -> $($_.latest_version)" })
        Show-PlanItems -Component $script:Components.PipPackages
    } else {
        $zeroLabel = T '0 packages' '0 paket'
        Set-Plan $script:Components.PipPackages $script:StateUpToDate $zeroLabel $zeroLabel
    }
} else {
    Set-Plan $script:Components.PipPackages $script:StateSkipped '' '' (T 'py not found' 'py bulunamadı')
}

# --- pipx ---
Write-Log "  - pipx" 'INFO'

$pipxCurrent = 'unknown'
$pipxLatest = $null

if (Test-Command $script:PythonCommand) {
    $pipxCurrent = Get-PipxVersion
    $pipxLatest = Get-PipxLatestVersion -Package 'pipx'
    if ($pipxLatest -and $pipxLatest -ne $pipxCurrent) {
        Set-Plan $script:Components.Pipx $script:StateUpdateAvailable $pipxCurrent $pipxLatest
    } elseif ($pipxLatest) {
        Set-Plan $script:Components.Pipx $script:StateUpToDate $pipxCurrent $pipxCurrent
    } else {
        Set-Plan $script:Components.Pipx $script:StateUnknown $pipxCurrent '' (T 'latest version not determined' 'en son sürüm belirlenemedi')
    }
} else {
    Set-Plan $script:Components.Pipx $script:StateSkipped '' '' (T 'py not found' 'py bulunamadı')
}

# --- pipx packages ---
Write-Log (T '  - pipx packages' '  - pipx paketleri') 'INFO'

$pipxOutdatedPkgs = @()
if (Test-Command $script:PythonCommand) {
    $pipxPkgs = Get-PipxList
    if ($null -eq $pipxPkgs) {
        # A list that could not be read proves nothing; reporting it as
        # "up to date" would be a quiet lie.
        Set-Plan $script:Components.PipxPackages $script:StateUnknown '' '' (T 'pipx list could not be read' 'pipx listesi okunamadı')
    } else {
        foreach ($pkg in @($pipxPkgs)) {
            $latest = Get-PipxLatestVersion -Package $pkg.Name
            if ($latest -and $latest -ne $pkg.Version) {
                $pipxOutdatedPkgs += [pscustomobject]@{
                    name    = $pkg.Name
                    version = $pkg.Version
                    latest  = $latest
                }
            }
        }
        if ($pipxOutdatedPkgs.Count -gt 0) {
            # Each outdated package gets its own line, with both versions. The
            # header carries no count and no package list, so nothing is repeated.
            Set-Plan $script:Components.PipxPackages $script:StateUpdateAvailable
            $planRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.PipxPackages }
            $planRow.Items = @($pipxOutdatedPkgs | ForEach-Object { "$($_.name) $($_.version) -> $($_.latest)" })
            # The JSON report carries no Items field, so the same list is recorded
            # in Details; Set-Plan already ran, so the console is not repeated.
            $planRow.Details = $planRow.Items -join ', '
            Show-PlanItems -Component $script:Components.PipxPackages
        } else {
            Set-Plan $script:Components.PipxPackages $script:StateUpToDate
        }
    }
} else {
    Set-Plan $script:Components.PipxPackages $script:StateSkipped '' '' (T 'py not found' 'py bulunamadı')
}

# --- Node.js runtime ---
Write-Log "  - Node.js/winget" 'INFO'

$nodeCurrent = 'unknown'
$nodeWingetId = $script:NodeJsWingetId
if (Test-Command $script:WingetCommand -and (Test-Command $script:NodeCommand)) {
    $nodeCurrent = Get-NodeVersion
    $nodeStatus = Get-WingetPackageStatus -CandidateIds @($script:NodeJsWingetId) -ExpectedVersion $nodeCurrent
    if ($nodeStatus.Id) { $nodeWingetId = $nodeStatus.Id }
    $nodeDetail = "winget: $nodeWingetId"
    if ($nodeStatus.Source) { $nodeDetail += (T ('; source: {0}' -f $nodeStatus.Source) ('; kaynak: {0}' -f $nodeStatus.Source)) }
    $nodeCmp = Compare-ToolVersion -Candidate $nodeStatus.Available -Current $nodeCurrent
    if ($nodeCmp -eq 'Newer') {
        Set-Plan $script:Components.NodeRuntime $script:StateUpdateAvailable $nodeCurrent $nodeStatus.Available $nodeDetail
    } elseif ($nodeCmp -in @('Same', 'Older') -or ($nodeStatus.NoUpgradeMatch -and -not $nodeStatus.Available)) {
        Set-Plan $script:Components.NodeRuntime $script:StateUpToDate $nodeCurrent $nodeCurrent $nodeDetail
    } else {
        Set-Plan $script:Components.NodeRuntime $script:StateUnknown $nodeCurrent '' "$nodeDetail; $($nodeStatus.Note)"
    }
} else {
    Set-Plan $script:Components.NodeRuntime $script:StateSkipped '' '' $(if (-not (Test-Command $script:WingetCommand)) { T 'winget not found' 'winget bulunamadı' } else { T 'node not found' 'node bulunamadı' })
}

# --- npm ---
Write-Log "  - npm" 'INFO'

$npmCurrent = 'unknown'
if (Test-Command $script:NpmCommand) {
    $npmCurrent = Get-NpmVersion
    $npmLatest = $null
    try {
        $out = & $script:NpmCommand view npm@latest version 2>$null
        if ($out) { $npmLatest = $out.Trim() }
    } catch { }
    if ($npmLatest -and $npmLatest -ne $npmCurrent) {
        Set-Plan $script:Components.Npm $script:StateUpdateAvailable $npmCurrent $npmLatest
    } else {
        Set-Plan $script:Components.Npm $script:StateUpToDate $npmCurrent $npmCurrent
    }
} else {
    Set-Plan $script:Components.Npm $script:StateSkipped '' '' (T 'npm not found' 'npm bulunamadı')
}

# --- npm packages ---
if (Test-Command $script:NpmCommand) {
    $npmOutdated = Get-NpmOutdatedGlobal
    if ($npmOutdated -and $npmOutdated.Count -gt 0) {
        $details = ($npmOutdated | ForEach-Object { "$($_.name) $($_.current) -> $($_.latest)" }) -join ', '
        $countLabel = T ('{0} package(s)' -f $npmOutdated.Count) ('{0} paket' -f $npmOutdated.Count)
        Set-Plan $script:Components.NpmPackages $script:StateUpdateAvailable $countLabel $countLabel $details
        $planRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.NpmPackages }
        $planRow.Items = @($npmOutdated | ForEach-Object { "$($_.name) $($_.current) -> $($_.latest)" })
        Show-PlanItems -Component $script:Components.NpmPackages
    } else {
        $zeroLabel = T '0 packages' '0 paket'
        Set-Plan $script:Components.NpmPackages $script:StateUpToDate $zeroLabel $zeroLabel
    }
} else {
    Set-Plan $script:Components.NpmPackages $script:StateSkipped '' '' (T 'npm not found' 'npm bulunamadı')
}

# --- Host tools (winget: gitleaks, actionlint, lychee, PowerShell 7) ---
Write-Log (T '  - host tools (winget)' '  - yerel araçlar (winget)') 'INFO'

foreach ($tool in $script:HostTools) {
    $tid = $script:HostToolWingetIds[$tool]
    if (-not (Test-Command $script:WingetCommand) -or -not (Test-Command $tool)) {
        Set-Plan $tool $script:StateSkipped '' '' $(if (-not (Test-Command $script:WingetCommand)) { T 'winget not found' 'winget bulunamadı' } else { T ('{0} not found' -f $tool) ('{0} bulunamadı' -f $tool) })
        continue
    }
    $tCur = & $tool @('--version') 2>&1 | Out-String
    if ($tCur -match '(\d+\.\d+\.\d+)') { $tCur = $matches[1] } else { $tCur = 'unknown' }
    $tStatus = Get-WingetPackageStatus -CandidateIds @($tid) -ExpectedVersion $tCur
    $tCmp = Compare-ToolVersion -Candidate $tStatus.Available -Current $tCur
    if ($tCmp -eq 'Newer') {
        Set-Plan $tool $script:StateUpdateAvailable $tCur $tStatus.Available "winget: $tid"
    } elseif ($tCmp -in @('Same', 'Older') -or ($tStatus.NoUpgradeMatch -and -not $tStatus.Available)) {
        Set-Plan $tool $script:StateUpToDate $tCur $tCur "winget: $tid"
    } else {
        Set-Plan $tool $script:StateUnknown $tCur '' "winget: $tid; $($tStatus.Note)"
    }
}

# PowerShell 7+ (winget, latest 7.x)
if (Test-Command $script:WingetCommand) {
    $pwshCur = if (Test-Command $script:PwshCommand) { (& $script:PwshCommand -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>&1 | Out-String).Trim() } else { T 'not installed' 'kurulu değil' }
    $pwshStatus = Get-WingetPackageStatus -CandidateIds @($script:PowerShellWingetId) -ExpectedVersion $pwshCur
    $pwshCmp = Compare-ToolVersion -Candidate $pwshStatus.Available -Current $pwshCur
    if ($pwshCmp -eq 'Newer') {
        Set-Plan $script:Components.PowerShell $script:StateUpdateAvailable $pwshCur $pwshStatus.Available "winget: $($script:PowerShellWingetId)"
    } elseif ($pwshCmp -in @('Same', 'Older') -or ($pwshStatus.NoUpgradeMatch -and -not $pwshStatus.Available)) {
        Set-Plan $script:Components.PowerShell $script:StateUpToDate $pwshCur $pwshCur "winget: $($script:PowerShellWingetId)"
    } else {
        Set-Plan $script:Components.PowerShell $script:StateUnknown $pwshCur '' "winget: $($script:PowerShellWingetId); $($pwshStatus.Note)"
    }
} else {
    Set-Plan $script:Components.PowerShell $script:StateSkipped '' '' (T 'winget not found' 'winget bulunamadı')
}

# --- Pester (PowerShell module, latest from PSGallery) ---
Write-Log "  - Pester (PSGallery)" 'INFO'
if (Test-Command $script:PwshCommand) {
    $pesterCur = (& $script:PwshCommand -NoProfile -Command "(Get-Module -ListAvailable Pester | Sort-Object Version -Descending | Select-Object -First 1).Version.ToString()" 2>&1 | Out-String).Trim()
    if (-not $pesterCur) { $pesterCur = T 'not installed' 'kurulu değil' }
    $pesterLatest = (& $script:PwshCommand -NoProfile -Command "(Find-Module Pester -ErrorAction SilentlyContinue).Version.ToString()" 2>&1 | Out-String).Trim()
    if ($pesterLatest -and $pesterLatest -ne $pesterCur) {
        Set-Plan $script:Components.Pester $script:StateUpdateAvailable $pesterCur $pesterLatest (T 'PSGallery latest' 'PSGallery en son sürüm')
    } elseif ($pesterLatest) {
        Set-Plan $script:Components.Pester $script:StateUpToDate $pesterCur $pesterCur (T 'PSGallery latest' 'PSGallery en son sürüm')
    } else {
        Set-Plan $script:Components.Pester $script:StateUnknown $pesterCur '' (T 'PSGallery lookup failed' 'PSGallery sorgusu başarısız')
    }
} else {
    Set-Plan $script:Components.Pester $script:StateSkipped '' '' (T 'pwsh not found' 'pwsh bulunamadı')
}

# --- PSScriptAnalyzer (PowerShell module, latest from PSGallery) ---
Write-Log "  - PSScriptAnalyzer (PSGallery)" 'INFO'
if (Test-Command $script:PwshCommand) {
    $scriptAnalyzerCur = (& $script:PwshCommand -NoProfile -Command "(Get-Module -ListAvailable PSScriptAnalyzer | Sort-Object Version -Descending | Select-Object -First 1).Version.ToString()" 2>&1 | Out-String).Trim()
    if (-not $scriptAnalyzerCur) { $scriptAnalyzerCur = T 'not installed' 'kurulu değil' }
    $scriptAnalyzerLatest = (& $script:PwshCommand -NoProfile -Command "(Find-Module PSScriptAnalyzer -ErrorAction SilentlyContinue).Version.ToString()" 2>&1 | Out-String).Trim()
    if ($scriptAnalyzerLatest -and $scriptAnalyzerLatest -ne $scriptAnalyzerCur) {
        Set-Plan $script:Components.PSScriptAnalyzer $script:StateUpdateAvailable $scriptAnalyzerCur $scriptAnalyzerLatest (T 'PSGallery latest' 'PSGallery en son sürüm')
    } elseif ($scriptAnalyzerLatest) {
        Set-Plan $script:Components.PSScriptAnalyzer $script:StateUpToDate $scriptAnalyzerCur $scriptAnalyzerCur (T 'PSGallery latest' 'PSGallery en son sürüm')
    } else {
        Set-Plan $script:Components.PSScriptAnalyzer $script:StateUnknown $scriptAnalyzerCur '' (T 'PSGallery lookup failed' 'PSGallery sorgusu başarısız')
    }
} else {
    Set-Plan $script:Components.PSScriptAnalyzer $script:StateSkipped '' '' (T 'pwsh not found' 'pwsh bulunamadı')
}

# Close phase 1 with the total; per-component lines were already streamed.
Show-PhaseOneTotals

if ($Check) {
    # A component whose target version could not be determined was not checked.
    # That is a gap in the check, so the report and the exit code carry it
    # instead of a quiet 0.
    $uncheckedPlan = @($script:Plan | Where-Object { $_.Action -eq $script:StateUnknown })
    if ($uncheckedPlan.Count -gt 0) {
        $script:OverallFailed = $true
        $uncheckedNames = ($uncheckedPlan | ForEach-Object { Get-ComponentLabel $_.Component }) -join ', '
        Write-Log (T ('{0} component(s) could not be checked: {1}' -f $uncheckedPlan.Count, $uncheckedNames) ('{0} bileşen denetlenemedi: {1}' -f $uncheckedPlan.Count, $uncheckedNames)) 'WARN'
    }
    Write-UpdateComponentsReport -ExecutionCompleted:$false | Out-Null
    Write-Log (T 'CHECK MODE: plan shown above; no changes will be made' 'DENETİM MODU: plan yukarıda gösterildi; değişiklik yapılmayacak') 'INFO'
    exit $(if ($script:OverallFailed) { 1 } else { 0 })
}

# ============================================================
# PHASE 2: EXECUTION — Apply updates and build RESULTS
# ============================================================
# Only claim an execution phase when there is something to apply.
# With an empty plan the closing total below is the whole phase.
$plannedCount = @($script:Plan | Where-Object { $_.Action -eq $script:StateUpdateAvailable }).Count
if ($plannedCount -gt 0) {
    Write-Log (T '2/2 Applying...' '2/2 Uygulanıyor...') 'STEP'
}

$script:OverallFailed = $false

# --- Python runtime ---
$pyRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.PythonRuntime }
if ($pyRow.Action -eq $script:StateUpdateAvailable) {
    if ($script:PyUpdateVia -eq $script:PythonManagerCommand) {
        Write-Log (T ('Updating Python runtime via pymanager ({0})...' -f $script:PyManagerTag) ('Python çalışma zamanı pymanager ile güncelleniyor ({0})...' -f $script:PyManagerTag)) 'STEP'
        $pyDescription = (T $script:Components.PythonRuntime 'Python çalışma zamanı') + " ($($script:PyManagerTag))"
        $pyUpgrade = Run-Command $script:PythonManagerCommand @('install', '--update', $script:PyManagerTag) $pyDescription
    } else {
        $pyExecId = if ($pyWingetId) { $pyWingetId } else { $script:PythonWingetIdFamily }
        Write-Log (T ('Updating Python runtime via winget ({0})...' -f $pyExecId) ('Python çalışma zamanı winget ile güncelleniyor ({0})...' -f $pyExecId)) 'STEP'
        $pyDescription = (T $script:Components.PythonRuntime 'Python çalışma zamanı') + " ($pyExecId)"
        $pyUpgrade = Run-Command $script:WingetCommand @('upgrade', '--id', $pyExecId, '--exact', '--accept-source-agreements', '--accept-package-agreements') $pyDescription
    }
    $pyAfter = Get-PythonVersion
    if ($pyUpgrade -eq 0) {
        $status = if ($pyCurrent -eq $pyAfter) { $script:StateUpToDate } else { $script:StateUpdated }
        if ($script:PyUpdateVia -eq $script:PythonManagerCommand -and $pyCurrent -eq $pyAfter) {
            Set-Result $script:Components.PythonRuntime $status $pyCurrent $pyAfter (T 'runtime updated; default py launcher still reports the previous version' 'çalışma zamanı güncellendi; varsayılan py başlatıcısı önceki sürümü bildiriyor')
        } else {
            Set-Result $script:Components.PythonRuntime $status $pyCurrent $pyAfter
        }
    } else {
        Set-Result $script:Components.PythonRuntime $script:StateError $pyCurrent '' (T 'runtime update failed' 'çalışma zamanı güncellemesi başarısız')
        $script:OverallFailed = $true
    }
} else {
    Set-Result $script:Components.PythonRuntime $pyRow.Action $pyCurrent $pyCurrent $pyRow.Details
}

# --- pip ---
$pipRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.Pip }
if ($pipRow.Action -eq $script:StateUpdateAvailable) {
    Write-Log (T 'Upgrading pip...' 'pip yükseltiliyor...') 'STEP'
    $pipUpgrade = Run-Command $script:PythonCommand @('-m', 'pip', 'install', '--upgrade', 'pip') (T 'pip upgrade' 'pip yükseltmesi')
    $pipAfter = Get-PipVersion
    if ($pipUpgrade -eq 0) {
        $status = if ($pipCurrent -eq $pipAfter) { $script:StateUpToDate } else { $script:StateUpdated }
        Set-Result $script:Components.Pip $status $pipCurrent $pipAfter
    } else {
        Set-Result $script:Components.Pip $script:StateError $pipCurrent '' (T 'pip upgrade failed' 'pip yükseltmesi başarısız')
        $script:OverallFailed = $true
    }
} else {
    Set-Result $script:Components.Pip $pipRow.Action $pipCurrent $pipCurrent $pipRow.Details
}

# --- pip packages ---
$pipPkgRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.PipPackages }
if ($pipPkgRow.Action -eq $script:StateUpdateAvailable) {
    Write-Log (T 'Checking for outdated pip packages...' 'Güncelliği eskimiş pip paketleri denetleniyor...') 'STEP'
    $outdated = Get-PipOutdated
    if ($null -eq $outdated) {
        # The list was readable when the plan was built and is not now. An
        # empty result here would report "0 packages / Up to date" for a read
        # that failed, so the failure is named and fails the run.
        Set-Result $script:Components.PipPackages $script:StateUnknown '' '' (T 'outdated list could not be read' 'eski paket listesi okunamadı')
        $script:OverallFailed = $true
    } elseif ($outdated.Count -gt 0) {
        $pipPkgDetails = @()
        $pipPkgFailed = $false
        foreach ($pkg in $outdated) {
            $name = $pkg.name
            $fromVer = $pkg.version
            $toVer = $pkg.latest_version
            Write-Log (T ('Upgrading {0} ({1} -> {2})...' -f $name, $fromVer, $toVer) ('{0} yükseltiliyor ({1} -> {2})...' -f $name, $fromVer, $toVer)) 'STEP'
            $commandExit = Run-Command $script:PythonCommand @('-m', 'pip', 'install', '--upgrade', $name) ((T 'pip upgrade' 'pip yükseltmesi') + " $name")
            if ($commandExit -eq 0) {
                $pipPkgDetails += "$name $fromVer -> $toVer"
            } else {
                $pipPkgDetails += ('{0} {1}' -f $name, (T 'FAILED' 'BAŞARISIZ'))
                $pipPkgFailed = $true
                $script:OverallFailed = $true
            }
        }
        # A finished upgrade is not evidence that the environment still reads.
        # pip's uninstall renames files before deleting them, so a file locked
        # on Windows can leave a dist-info with no METADATA behind; every later
        # metadata read then fails, which is what hid the 12 December damage.
        $metadataOk = Test-PipMetadataHealth
        if (-not $metadataOk) { $script:OverallFailed = $true }
        $status = if (-not $metadataOk) { $script:StateError } elseif ($pipPkgFailed) { $script:StatePartiallyUpdated } else { $script:StateUpdated }
        $beforeLabel = T ('{0} package(s)' -f $outdated.Count) ('{0} paket' -f $outdated.Count)
        $afterLabel = T ('{0} processed' -f $pipPkgDetails.Count) ('{0} işlendi' -f $pipPkgDetails.Count)
        $detailsText = $pipPkgDetails -join ', '
        if (-not $metadataOk) {
            $detailsText = (T 'pip metadata is unreadable after the upgrade' 'yükseltmeden sonra pip metadata okunamıyor') + '; ' + $detailsText
        }
        Set-Result $script:Components.PipPackages $status $beforeLabel $afterLabel $detailsText
    } else {
        $zeroLabel = T '0 packages' '0 paket'
        Set-Result $script:Components.PipPackages $script:StateUpToDate $zeroLabel $zeroLabel
    }
} else {
    Set-Result $script:Components.PipPackages $pipPkgRow.Action "$($pipPkgRow.Current)" "$($pipPkgRow.Target)" $pipPkgRow.Details
}

# --- pipx ---
# pipx is upgraded by the manager that installed it. A pipx-managed pipx uses
# "pipx upgrade pipx"; the documented "py -m pip install pipx" setup is upgraded
# by pip. The pip packages step runs first and may already have upgraded pipx,
# so the installed version is re-read before any command runs.
$pipxRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.Pipx }
if ($pipxRow.Action -eq $script:StateUpdateAvailable) {
    $pipxInstalledNow = Get-PipxVersion
    $pipxUpgrade = Resolve-PipxUpgradePlan -Installed $pipxInstalledNow -Target $pipxRow.Target -Mode (Get-PipxInstallMode)
    if ($pipxUpgrade.Kind -eq 'done') {
        # The pip packages step reached the target; no second command is needed
        # and the finished update is reported once.
        Set-Result $script:Components.Pipx $script:StateUpdated $pipxRow.Current $pipxInstalledNow
    } elseif ($pipxUpgrade.Kind -eq 'unknown') {
        Set-Result $script:Components.Pipx $script:StateSkipped $pipxRow.Current '' (T 'pipx install mode not determined; upgrade it manually' 'pipx kurulum biçimi belirlenemedi; elle yükseltilmeli')
        $script:OverallFailed = $true
    } else {
        Write-Log (T ('Upgrading pipx {0} -> {1}...' -f $pipxRow.Current, $pipxRow.Target) ('pipx yükseltiliyor {0} -> {1}...' -f $pipxRow.Current, $pipxRow.Target)) 'STEP'
        $pipxDescription = if ($pipxUpgrade.Kind -eq 'pip') { T 'pipx upgrade (pip package)' 'pipx yükseltmesi (pip paketi)' } else { T 'pipx self-upgrade' 'pipx kendini yükseltme' }
        $commandExit = Run-Command $script:PythonCommand $pipxUpgrade.Arguments $pipxDescription
        $pipxAfter = Get-PipxVersion
        if ($commandExit -eq 0 -and $pipxAfter -eq $pipxRow.Target) {
            Set-Result $script:Components.Pipx $script:StateUpdated $pipxRow.Current $pipxAfter
        } elseif ($commandExit -eq 0) {
            # A command that reports success without moving the version proves
            # nothing; the target version is the evidence.
            Set-Result $script:Components.Pipx $script:StateError $pipxRow.Current $pipxAfter (T ('upgrade finished without reaching {0}' -f $pipxRow.Target) ('yükseltme {0} sürümüne ulaşmadan bitti' -f $pipxRow.Target))
            $script:OverallFailed = $true
        } else {
            Set-Result $script:Components.Pipx $script:StateError $pipxRow.Current '' (T 'pipx upgrade failed' 'pipx yükseltmesi başarısız')
            $script:OverallFailed = $true
        }
    }
} else {
    Set-Result $script:Components.Pipx $pipxRow.Action $pipxRow.Current $pipxRow.Target $pipxRow.Details
}

# --- pipx packages ---
$pipxPkgRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.PipxPackages }
if ($pipxPkgRow.Action -eq $script:StateUpdateAvailable) {
    # Each package is upgraded on its own so a failure names the package it
    # belongs to and the successful ones stay applied.
    $pipxPkgDetails = @()
    $pipxPkgFailed = $false
    foreach ($pkg in @($pipxOutdatedPkgs)) {
        Write-Log (T ('Upgrading {0} ({1} -> {2})...' -f $pkg.name, $pkg.version, $pkg.latest) ('{0} yükseltiliyor ({1} -> {2})...' -f $pkg.name, $pkg.version, $pkg.latest)) 'STEP'
        $commandExit = Run-Command $script:PythonCommand @('-m', 'pipx', 'upgrade', $pkg.name) ((T 'pipx upgrade' 'pipx yükseltmesi') + " $($pkg.name)")
        if ($commandExit -eq 0) {
            $pipxPkgDetails += "$($pkg.name) $($pkg.version) -> $($pkg.latest)"
        } else {
            $pipxPkgDetails += ('{0} {1} ({2} -> {3})' -f $pkg.name, (T 'FAILED' 'BAŞARISIZ'), $pkg.version, $pkg.latest)
            $pipxPkgFailed = $true
            $script:OverallFailed = $true
        }
    }
    if ($pipxPkgDetails.Count -eq 0) {
        Set-Result $script:Components.PipxPackages $script:StateUpToDate
    } else {
        $status = if ($pipxPkgFailed) { $script:StatePartiallyUpdated } else { $script:StateUpdated }
        Set-Result $script:Components.PipxPackages $status '' '' ($pipxPkgDetails -join ', ')
    }
} else {
    Set-Result $script:Components.PipxPackages $pipxPkgRow.Action $pipxPkgRow.Current $pipxPkgRow.Target $pipxPkgRow.Details
}

# --- Node.js runtime ---
$nodeRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.NodeRuntime }
if ($nodeRow.Action -eq $script:StateUpdateAvailable) {
    $nodeExecId = if ($nodeWingetId) { $nodeWingetId } else { $script:NodeJsWingetId }
    Write-Log (T ('Checking for Node.js LTS update via winget ({0})...' -f $nodeExecId) ('Node.js LTS güncellemesi winget ile denetleniyor ({0})...' -f $nodeExecId)) 'STEP'
    $wingetUpgrade = Run-Command $script:WingetCommand @('upgrade', '--id', $nodeExecId, '--exact', '--accept-source-agreements', '--accept-package-agreements') (T 'Node.js LTS winget upgrade' 'Node.js LTS winget yükseltmesi')
    $nodeAfter = Get-NodeVersion
    if ($wingetUpgrade -eq 0) {
        $status = if ($nodeCurrent -eq $nodeAfter) { $script:StateUpToDate } else { $script:StateUpdated }
        Set-Result $script:Components.NodeRuntime $status $nodeCurrent $nodeAfter
    } else {
        Set-Result $script:Components.NodeRuntime $script:StateError $nodeCurrent '' (T 'winget upgrade failed' 'winget yükseltmesi başarısız')
        $script:OverallFailed = $true
    }
} else {
    Set-Result $script:Components.NodeRuntime $nodeRow.Action $nodeCurrent $nodeCurrent $nodeRow.Details
}

# --- npm ---
$npmRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.Npm }
if ($npmRow.Action -eq $script:StateUpdateAvailable) {
    Write-Log (T 'Upgrading npm...' 'npm yükseltiliyor...') 'STEP'
    $npmUpgrade = Run-Command $script:NpmCommand @('install', '--global', 'npm@latest', '--allow-scripts=npm') (T 'npm self-upgrade' 'npm kendini yükseltme')
    $npmAfter = Get-NpmVersion
    if ($npmUpgrade -eq 0) {
        $status = if ($npmCurrent -eq $npmAfter) { $script:StateUpToDate } else { $script:StateUpdated }
        Set-Result $script:Components.Npm $status $npmCurrent $npmAfter
    } else {
        Set-Result $script:Components.Npm $script:StateError $npmCurrent '' (T 'npm upgrade failed' 'npm yükseltmesi başarısız')
        $script:OverallFailed = $true
    }
} else {
    Set-Result $script:Components.Npm $npmRow.Action $npmCurrent $npmCurrent $npmRow.Details
}

# --- npm packages ---
$npmPkgRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.NpmPackages }
if ($npmPkgRow.Action -eq $script:StateUpdateAvailable) {
    Write-Log (T 'Updating global npm packages to latest...' 'Genel npm paketleri en son sürüme güncelleniyor...') 'STEP'
    $npmOutdatedNow = Get-NpmOutdatedGlobal
    $npmPkgDetails = @()
    $npmPkgFailed = $false
    if ($npmOutdatedNow -and $npmOutdatedNow.Count -gt 0) {
        foreach ($pkg in @($npmOutdatedNow)) {
            $name = [string]$pkg.name
            $fromVer = [string]$pkg.current
            $toVer = [string]$pkg.latest
            if (-not $name -or -not $toVer) { continue }
            Write-Log (T ('Upgrading {0} ({1} -> {2})...' -f $name, $fromVer, $toVer) ('{0} yükseltiliyor ({1} -> {2})...' -f $name, $fromVer, $toVer)) 'STEP'
            $commandExit = Run-Command $script:NpmCommand @('install', '--global', "$name@$toVer", "--allow-scripts=$name") ((T 'npm upgrade' 'npm yükseltmesi') + " $name")
            if ($commandExit -eq 0) { $npmPkgDetails += "$name $fromVer -> $toVer" }
            else { $npmPkgDetails += ('{0} {1}' -f $name, (T 'FAILED' 'BAŞARISIZ')); $npmPkgFailed = $true; $script:OverallFailed = $true }
        }
    }
    $npmAfterList = Get-NpmOutdatedGlobal
    $npmAfterCount = if ($npmAfterList) { @($npmAfterList).Count } else { 0 }
    $afterDetails = if ($npmAfterCount -gt 0) { ($npmAfterList | ForEach-Object { "$($_.name) $($_.current) -> $($_.latest)" }) -join ', ' } else { ($npmPkgDetails -join ', ') }
    if ($npmAfterCount -eq 0 -and -not $npmPkgFailed) {
        Set-Result $script:Components.NpmPackages $script:StateUpdated "$($npmPkgRow.Current)" (T '0 packages' '0 paket') $afterDetails
    } elseif ($npmAfterCount -gt 0) {
        Set-Result $script:Components.NpmPackages $script:StatePartiallyUpdated "$($npmPkgRow.Current)" (T ('{0} package(s) left' -f $npmAfterCount) ('{0} paket kaldı' -f $npmAfterCount)) $(if ($afterDetails) { $afterDetails } else { T 'run npm outdated -g for details' 'ayrıntılar için npm outdated -g çalıştırın' })
    } else {
        Set-Result $script:Components.NpmPackages $script:StateError "$($npmPkgRow.Current)" '' $(if ($afterDetails) { $afterDetails } else { T 'npm package upgrade failed' 'npm paket yükseltmesi başarısız' })
    }
} else {
    Set-Result $script:Components.NpmPackages $npmPkgRow.Action "$($npmPkgRow.Current)" "$($npmPkgRow.Target)" $npmPkgRow.Details
}

# --- Host tools (winget upgrade to latest) ---
foreach ($tool in @($script:HostTools + $script:Components.PowerShell)) {
    $hRow = $script:Plan | Where-Object { $_.Component -eq $tool }
    if ($hRow.Action -ne $script:StateUpdateAvailable) {
        Set-Result $tool $hRow.Action $hRow.Current $hRow.Current $hRow.Details
        continue
    }
    $hid = if ($tool -eq $script:Components.PowerShell) { $script:PowerShellWingetId } else { $script:HostToolWingetIds[$tool] }
    Write-Log (T ('Upgrading {0} via winget ({1})...' -f $tool, $hid) ('{0} winget ile yükseltiliyor ({1})...' -f $tool, $hid)) 'STEP'
    $hUpgrade = Run-Command $script:WingetCommand @('upgrade', '--id', $hid, '--exact', '--accept-source-agreements', '--accept-package-agreements') (T ('{0} winget upgrade' -f $tool) ('{0} winget yükseltmesi' -f $tool))
    if ($hUpgrade -eq 0) {
        Set-Result $tool $script:StateUpdated $hRow.Current $hRow.Target
    } else {
        Set-Result $tool $script:StateError $hRow.Current '' (T 'winget upgrade failed' 'winget yükseltmesi başarısız')
        $script:OverallFailed = $true
    }
}

# --- Pester (Update-Module to latest) ---
$pesterRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.Pester }
if ($pesterRow.Action -eq $script:StateUpdateAvailable) {
    Write-Log (T 'Updating Pester to latest from PSGallery...' 'Pester PSGallery üzerinden en son sürüme güncelleniyor...') 'STEP'
    $pesterUpgrade = Run-Command $script:PwshCommand @('-NoProfile', '-Command', 'Update-Module Pester -Force -ErrorAction Stop') 'Pester Update-Module'
    if ($pesterUpgrade -eq 0) {
        Set-Result $script:Components.Pester $script:StateUpdated $pesterRow.Current $pesterRow.Target
    } else {
        Set-Result $script:Components.Pester $script:StateError $pesterRow.Current '' (T 'Update-Module failed' 'Update-Module başarısız')
        $script:OverallFailed = $true
    }
} else {
    Set-Result $script:Components.Pester $pesterRow.Action $pesterRow.Current $pesterRow.Current $pesterRow.Details
}

# --- PSScriptAnalyzer (Update-Module to latest) ---
$scriptAnalyzerRow = $script:Plan | Where-Object { $_.Component -eq $script:Components.PSScriptAnalyzer }
if ($scriptAnalyzerRow.Action -eq $script:StateUpdateAvailable) {
    Write-Log (T 'Updating PSScriptAnalyzer to latest from PSGallery...' 'PSScriptAnalyzer PSGallery üzerinden en son sürüme güncelleniyor...') 'STEP'
    $scriptAnalyzerUpgrade = Run-Command $script:PwshCommand @('-NoProfile', '-Command', 'Update-Module PSScriptAnalyzer -Force -ErrorAction Stop') 'PSScriptAnalyzer Update-Module'
    if ($scriptAnalyzerUpgrade -eq 0) {
        Set-Result $script:Components.PSScriptAnalyzer $script:StateUpdated $scriptAnalyzerRow.Current $scriptAnalyzerRow.Target
    } else {
        Set-Result $script:Components.PSScriptAnalyzer $script:StateError $scriptAnalyzerRow.Current '' (T 'Update-Module failed' 'Update-Module başarısız')
        $script:OverallFailed = $true
    }
} else {
    Set-Result $script:Components.PSScriptAnalyzer $scriptAnalyzerRow.Action $scriptAnalyzerRow.Current $scriptAnalyzerRow.Current $scriptAnalyzerRow.Details
}

# ============================================================
# FINAL: closing count; per-component lines were already streamed.
# ============================================================
Assert-ResultCollector -Where 'final'
if ($plannedCount -gt 0) { Write-Log "" }
Show-PhaseTotals -PlanRows $script:Plan -ResultRows $script:Result

# A component whose target version could not be determined was not checked.
# That is a gap in the run, not a success, so the report and the exit code carry
# it instead of a quiet "all successful" line.
$uncheckedRows = @($script:Result | Where-Object { $_.Status -eq $script:StateUnknown })
if ($uncheckedRows.Count -gt 0) {
    $uncheckedNames = ($uncheckedRows | ForEach-Object { Get-ComponentLabel $_.Component }) -join ', '
    Write-Log (T ('{0} component(s) could not be checked: {1}' -f $uncheckedRows.Count, $uncheckedNames) ('{0} bileşen denetlenemedi: {1}' -f $uncheckedRows.Count, $uncheckedNames)) 'WARN'
    $script:OverallFailed = $true
}

Write-Log ""

Write-UpdateComponentsReport -ExecutionCompleted:$true | Out-Null

Write-Log (T 'Summary' 'Özet') 'STEP'
if ($script:OverallFailed) {
    Write-Log (T 'Some operations failed or were skipped; review the log above' 'Bazı işlemler başarısız oldu veya atlandı; yukarıdaki günlüğü inceleyin') 'WARN'
    exit 1
} else {
    # An empty plan has no updates to report, so describe the run itself.
    Write-Log (T 'All operations completed successfully' 'Tüm işlemler başarıyla tamamlandı') 'OK'
    exit 0
}

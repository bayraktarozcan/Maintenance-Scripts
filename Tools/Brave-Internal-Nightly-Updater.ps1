<#
.SYNOPSIS
    User-triggered updater for Brave Internal Nightly (Windows x64).

.DESCRIPTION
    This script works only when the user runs it. It never creates a service,
    scheduled task, or background loop.

    Flow:
      1. Detects the installed Brave Nightly installation read-only.
      2. Reads the Internal Nightly version from versions.brave.com.
      3. Compares versions numerically; it installs neither the same version
         nor an older one (no rollback).
      4. Verifies the full release record and the full installer on GitHub.
      5. Downloads the package and verifies SHA-256 and Authenticode.
      6. Never installs without user consent.
      7. If Brave Nightly is running, asks for explicit consent to close it
         for this run, closes it gracefully first, and reopens it after the
         operation when it was running at the start.
      8. Re-verifies version, path, product, and profile after installation.

    It does not write to Omaha records, the registry, the hosts file, or the
    user profile. It never self-elevates. It never closes the browser without
    explicit consent for that run; that consent covers only the current
    invocation and grants no standing termination authority.

.PARAMETER Check
    Dry-run mode: compares installed and Internal versions, inspects the
    GitHub release, and shows the plan; downloads nothing and installs nothing.

.PARAMETER LogPath
    Log file opened by the launcher. When omitted, the script creates its own
    log under Logs\Brave-Internal-Nightly-Updater.

.EXAMPLE
    powershell -NoProfile -File Tools\Brave-Internal-Nightly-Updater.ps1 -Check

.EXAMPLE
    powershell -NoProfile -File Tools\Brave-Internal-Nightly-Updater.ps1

.NOTES
    Exit codes:
      0  Success, already current, or check completed
      1  Environment error (log, cache, missing environment variable)
      2  User cancelled, the browser stayed open, or it could not be closed
      3  Network, version source, or version parse error
      4  GitHub release, asset, or download URL error
      5  Integrity or Authenticode verification error
      6  Installer start error
      7  Post-install verification error
      8  Installed Nightly missing, ambiguous, or not x64
      9  Rollback attempt blocked
#>

#Requires -Version 5.1

[CmdletBinding()]
param(
    [switch]$Check,
    [string]$LogPath
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Changeable values are named once here and used by name below: paths, file
# and folder names, product executables, registry roots, and formats.
$script:ScriptName = 'Brave-Internal-Nightly-Updater'
$script:ProjectTextRelativePath = 'Get-ProjectText.ps1'
$script:LogFolderName = 'Logs'
$script:LogIndexFileName = 'index.txt'
$script:SkippedReportFileName = '_Updater-SkippedFiles.txt'

$script:ToolDataFolderName = 'BraveInternalNightlyUpdater'
$script:CacheFolderName = 'Cache'
$script:FullBackupFolderName = 'Full-Backup'
$script:TempBackupFolderName = 'Temp-Backup'
$script:BackupFolderPrefix = 'UserData_'
$script:BackupFolderPattern = '^' + [regex]::Escape($script:BackupFolderPrefix) + '\d{8}_\d{6}(_\d+)?$'
$script:PartialDownloadSuffix = '.part'

$script:BraveInstallFolder = 'BraveSoftware\Brave-Browser-Nightly'
$script:BraveExeName = 'brave.exe'
$script:BraveExeRelativePath = 'Application\brave.exe'
$script:BraveProcessName = 'brave'
$script:BraveUserDataFolder = 'User Data'
$script:BraveDefaultProfileFolder = 'Default'
$script:CrashpadExeName = 'brave_crashpad_handler.exe'
$script:CrashpadProcessName = 'brave_crashpad_handler'
$script:UninstallRegistryRoots = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
)

$script:AutoModeConfigKey = 'BraveAutoMode'
$script:ProcessClassName = 'Win32_Process'
$script:RequiredArchitecture = 'x64'
$script:BrowserGracefulCloseSeconds = 3
$script:BrowserProcessPollMilliseconds = 200
$script:TimestampFormat = 'yyyyMMdd_HHmmss'
$script:DisplayTimestampFormat = 'yyyy-MM-dd HH:mm:ss.fff'
$script:ChromiumTypeSwitch = '--type='
$script:UserDataDirSwitch = '--user-data-dir='
$script:CrashpadTypeArgument = $script:ChromiumTypeSwitch + 'crashpad-handler'
$script:Utf8Bom = [byte[]](0xEF, 0xBB, 0xBF)

$script:GitHubRepo = 'brave/brave-browser'
$script:TagPrefix = 'v'
$script:Sha256DigestPrefix = 'sha256:'
$script:VersionUrl = 'https://versions.brave.com/latest/internal/nightly-windows-x64.version'
$script:GitHubApiBase = 'https://api.github.com/repos/' + $script:GitHubRepo + '/releases/tags/'
$script:GitHubDownloadPath = '/' + $script:GitHubRepo + '/releases/download/'
$script:AssetName = 'BraveBrowserStandaloneNightlySetup.exe'
$script:AssetBaseName = [IO.Path]::GetFileNameWithoutExtension($script:AssetName)
$script:MainThumbprintUrl = 'https://brave-browser-downloads.s3.brave.com/latest/main-windows-authenticode-cert-thumbprint.txt'
$script:AltThumbprintUrl = 'https://brave-browser-downloads.s3.brave.com/latest/alt-windows-authenticode-cert-thumbprint.txt'

# Product messages default to English; Scripts/Config.ini with Language=TR
# switches them to Turkish through the shared resolver. A missing language
# entry is confirmed at startup: an interactive console is asked once and the
# answer is saved to the file.
. (Join-Path $PSScriptRoot $script:ProjectTextRelativePath)
$null = Initialize-ProjectLanguageConfig
Write-ProjectStartupHint -Parameters '-Check, -LogPath <path>'

# Windows PowerShell 5.1 can pick legacy TLS versions by default.
# Enable TLS 1.2 at process level only; do not touch system settings.
try {
    $currentProtocol = [Net.ServicePointManager]::SecurityProtocol
    if (($currentProtocol -band [Net.SecurityProtocolType]::Tls12) -eq 0) {
        [Net.ServicePointManager]::SecurityProtocol = $currentProtocol -bor [Net.SecurityProtocolType]::Tls12
    }
} catch {
    # PowerShell 7 ignores this setting; failure is not critical.
}

$script:LogFile = $null
$script:OwnLogDirectory = $null
$script:LogWriteFailed = $false
$script:NightlyAutoMode = $false
$script:NightlyAutoModeStartup = $false
$script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
$script:CacheRoot = $null
$script:StartedAt = Get-Date

$script:ExitSuccess = 0
$script:ExitEnvironment = 1
$script:ExitCancelled = 2
$script:ExitNetwork = 3
$script:ExitRelease = 4
$script:ExitIntegrity = 5
$script:ExitInstall = 6
$script:ExitPostInstall = 7
$script:ExitDetection = 8
$script:ExitRollback = 9

function Get-ConsoleWidth {
    # Wrapping is a console concern only: a redirected stream (pipe, CI) has
    # no window to measure and its reader does its own wrapping.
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
    # a continuation lost the indent of the line it belongs to. The
    # continuation now resumes under the message it continues: the caller's
    # prefix plus the message's own leading spaces.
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

function Format-ConsoleSegments {
    # Colored counterpart of Format-ConsoleLine: one record may mix colors, so
    # the console renders a segment list while the log keeps the plain text.
    # A segment stays whole when it fits on a line; a continuation resumes
    # under the message, and a segment wider than the line is split.
    param(
        [object[]]$Segments,
        [string]$Prefix,
        [string]$PrefixColor,
        [int]$Width
    )

    $limit = if ($Width -gt 0) { $Width - 1 } else { 0 }
    $indent = $Prefix.Length
    # Below this a hanging indent leaves too little text per line; the host
    # wraps the line instead (the same floor as Format-ConsoleLine). Without
    # it a very narrow window made the wrapping loop throw or spin.
    if ($limit -gt 0 -and $limit -le ($indent + 8)) { $limit = 0 }
    $lines = New-Object System.Collections.Generic.List[object]
    $current = New-Object System.Collections.Generic.List[object]
    $current.Add([pscustomobject]@{ Text = $Prefix; Color = $PrefixColor })
    $column = $Prefix.Length

    foreach ($segment in @($Segments)) {
        $piece = [string]$segment.Text
        if ($piece.Length -eq 0) { continue }
        $color = if ($segment.Color) { [string]$segment.Color } else { $PrefixColor }

        if ($limit -gt 0 -and $column -gt $indent -and (($column + $piece.Length) -gt $limit)) {
            $lines.Add($current)
            $current = New-Object System.Collections.Generic.List[object]
            $current.Add([pscustomobject]@{ Text = (' ' * $indent); Color = $PrefixColor })
            $column = $indent
        }
        while ($limit -gt 0 -and (($column + $piece.Length) -gt $limit)) {
            $space = $limit - $column
            if ($space -le 0) {
                $lines.Add($current)
                $current = New-Object System.Collections.Generic.List[object]
                $current.Add([pscustomobject]@{ Text = (' ' * $indent); Color = $PrefixColor })
                $column = $indent
                $space = $limit - $column
            }
            $current.Add([pscustomobject]@{ Text = $piece.Substring(0, $space); Color = $color })
            $piece = $piece.Substring($space)
            $lines.Add($current)
            $current = New-Object System.Collections.Generic.List[object]
            $current.Add([pscustomobject]@{ Text = (' ' * $indent); Color = $PrefixColor })
            $column = $indent
        }
        if ($piece.Length -gt 0) {
            $current.Add([pscustomobject]@{ Text = $piece; Color = $color })
            $column += $piece.Length
        }
    }
    $lines.Add($current)
    return $lines.ToArray()
}

function Write-NightlyConsoleLine {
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

function Write-NightlyPrompt {
    # The prompt starts at column 0, so every continuation resumes at column
    # 0 under the prompt it continues. Pre-wrapping through the same
    # formatter keeps each break at a word boundary (with the one-cell slack
    # the formatter reserves) instead of the host splitting whatever reaches
    # the edge; the last chunk stays open for the typed answer.
    param([string]$Prompt)

    $lines = @(Format-ConsoleLine -Prefix '' -Message $Prompt -Width (Get-ConsoleWidth))
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($i -eq $lines.Count - 1) { Write-Host $lines[$i] -NoNewline }
        else { Write-Host $lines[$i] }
    }
}

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'STEP', 'OK', 'WARN', 'ERROR', 'DEBUG')]
        [string]$Level = 'INFO',
        # Optional colored rendering for the console; the log always keeps the
        # plain $Message as one record.
        [object[]]$Segments
    )

    $timestamp = Get-Date -Format 'HH:mm:ss'
    $tagged = ($Level -eq 'WARN' -or $Level -eq 'ERROR')
    $prefix = if ($tagged) { "[$timestamp] [$Level] " } else { "[$timestamp] " }
    # A segmented record with no message still has text: the log keeps the
    # joined segments instead of an empty line.
    $segmentText = if ($Segments) { (@($Segments | ForEach-Object { [string]$_.Text }) -join '') } else { '' }
    $effectiveMessage = if ([string]::IsNullOrWhiteSpace($Message)) { $segmentText } else { $Message }
    $blank = [string]::IsNullOrWhiteSpace($effectiveMessage)
    $line = if ($blank) { '' } else { $prefix + $effectiveMessage }

    $color = switch ($Level) {
        'STEP'  { 'Cyan' }
        'OK'    { 'Green' }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red' }
        'DEBUG' { 'DarkGray' }
        default { 'Gray' }
    }

    if ($Segments) {
        foreach ($renderedLine in @(Format-ConsoleSegments -Segments $Segments -Prefix $prefix -PrefixColor $color -Width (Get-ConsoleWidth))) {
            foreach ($piece in $renderedLine) {
                $pieceText = [string]$piece.Text
                if ($pieceText.Length -eq 0) { continue }
                Write-Host $pieceText -ForegroundColor ([string]$piece.Color) -NoNewline
            }
            Write-Host ''
        }
    } else {
        # The console shows a wrapped line with a hanging indent; the log keeps
        # one record per line, because a fixed wrap width in a file would be
        # another reader's problem, not a repair.
        $consoleLines = if ($blank) { @('') } else { @(Format-ConsoleLine -Prefix $prefix -Message $Message -Width (Get-ConsoleWidth)) }
        foreach ($consoleLine in $consoleLines) {
            Write-Host $consoleLine -ForegroundColor $color
        }
    }

    if ($script:LogFile) {
        try {
            [IO.File]::AppendAllText(
                $script:LogFile,
                ($line + [Environment]::NewLine),
                $script:LogEncoding
            )
        } catch {
            $script:LogWriteFailed = $true
            Write-NightlyConsoleLine -Prefix '[WARN] ' -Message (T "Log write failed: $($_.Exception.Message)" "Günlüğe yazılamadı: $($_.Exception.Message)") -ForegroundColor Yellow
        }
    }
}

function Initialize-NightlyLog {
    param([string]$RequestedLogPath)

    if ($RequestedLogPath) {
        try {
            $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($RequestedLogPath)
            $directory = [IO.Path]::GetDirectoryName($resolved)
            if ($directory -and -not (Test-Path -LiteralPath $directory)) {
                $null = New-Item -ItemType Directory -Path $directory -Force
            }
            if (-not (Test-Path -LiteralPath $resolved)) {
                [IO.File]::WriteAllBytes($resolved, $script:Utf8Bom)
            }
            $script:LogFile = $resolved
            return
        } catch {
            Write-NightlyConsoleLine -Prefix '[ERROR] ' -Message (T "Log file could not be opened: $($_.Exception.Message)" "Günlük dosyası açılamadı: $($_.Exception.Message)") -ForegroundColor Red
            exit $script:ExitEnvironment
        }
    }

    $projectRoot = Split-Path -Parent $PSScriptRoot
    $logDirectory = Join-Path $projectRoot (Join-Path $script:LogFolderName $script:ScriptName)
    $stamp = Get-Date -Format $script:TimestampFormat
    $logFile = Join-Path $logDirectory ("{0}_{1}.txt" -f $script:ScriptName, $stamp)

    try {
        if (-not (Test-Path -LiteralPath $logDirectory)) {
            $null = New-Item -ItemType Directory -Path $logDirectory -Force
        }
        if (Test-Path -LiteralPath $logFile) {
            $logFile = Join-Path $logDirectory ("{0}_{1}_{2}.txt" -f $script:ScriptName, $stamp, $PID)
        }
        [IO.File]::WriteAllBytes($logFile, $script:Utf8Bom)

        $indexPath = Join-Path $logDirectory $script:LogIndexFileName
        if (-not (Test-Path -LiteralPath $indexPath)) {
            [IO.File]::WriteAllText(
                $indexPath,
                ("Script: {0} - Dir: {1} - Created: {2}{3}" -f $script:ScriptName, $logDirectory, $stamp, [Environment]::NewLine),
                $script:LogEncoding
            )
        }
        [IO.File]::AppendAllText(
            $indexPath,
            ("{0} {1}{2}" -f $stamp, $logFile, [Environment]::NewLine),
            $script:LogEncoding
        )

        $script:LogFile = $logFile
        $script:OwnLogDirectory = $logDirectory
    } catch {
        Write-NightlyConsoleLine -Prefix '[ERROR] ' -Message (T "Log folder could not be created: $($_.Exception.Message)" "Günlük klasörü oluşturulamadı: $($_.Exception.Message)") -ForegroundColor Red
        exit $script:ExitEnvironment
    }
}

function Stop-Nightly {
    param(
        [string]$Message,
        [int]$Code = 1
    )

    $exception = New-Object System.Exception($Message)
    $exception.Data['NightlyExitCode'] = $Code
    throw $exception
}

function Get-NightlyLocalAppData {
    $value = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($value)) {
        $value = [Environment]::GetFolderPath('LocalApplicationData')
    }
    if ([string]::IsNullOrWhiteSpace($value)) { return $null }
    return $value
}

function ConvertTo-BraveVersion {
    param([string]$Version)

    if ([string]::IsNullOrWhiteSpace($Version)) { return $null }
    $value = $Version.Trim()
    if ($value -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$') { return $null }

    try {
        $parts = @($value.Split('.') | ForEach-Object { [int]$_ })
    } catch {
        return $null
    }

    # Brave prefixes the Windows file version with the Chromium major version:
    # 159.1.103.9 -> Brave 1.103.9. The first component is the Chromium prefix when greater than 1.
    if ($parts.Count -eq 4) {
        if ($parts[0] -gt 1) {
            return ('{0}.{1}.{2}' -f $parts[1], $parts[2], $parts[3])
        }
        if ($parts[3] -eq 0) {
            return ('{0}.{1}.{2}' -f $parts[0], $parts[1], $parts[2])
        }
    }

    return ($parts -join '.')
}

function ConvertTo-NightlyVersionParts {
    param([string]$Version)

    $normalized = ConvertTo-BraveVersion -Version $Version
    if (-not $normalized) { return $null }

    try {
        $parts = @($normalized.Split('.') | ForEach-Object { [int]$_ })
    } catch {
        return $null
    }
    while ($parts.Count -lt 4) { $parts += 0 }
    return ,$parts
}

function Compare-NightlyVersion {
    param(
        [string]$Left,
        [string]$Right
    )

    $leftParts = ConvertTo-NightlyVersionParts -Version $Left
    $rightParts = ConvertTo-NightlyVersionParts -Version $Right
    if ($null -eq $leftParts -or $null -eq $rightParts) { return $null }

    for ($i = 0; $i -lt 4; $i++) {
        if ($leftParts[$i] -lt $rightParts[$i]) { return -1 }
        if ($leftParts[$i] -gt $rightParts[$i]) { return 1 }
    }
    return 0
}

function Get-NightlyAction {
    param(
        [string]$Installed,
        [string]$Available
    )

    $comparison = Compare-NightlyVersion -Left $Available -Right $Installed
    if ($null -eq $comparison) { return 'Unknown' }
    if ($comparison -gt 0) { return 'Update' }
    if ($comparison -eq 0) { return 'Current' }
    return 'Rollback'
}

function Get-NightlyVersionFromText {
    param([string]$Text)

    if ($null -eq $Text) { return $null }
    $value = $Text.TrimStart([char]0xFEFF).Trim()
    if ($value -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$') { return $null }
    return (ConvertTo-BraveVersion -Version $value)
}

function Get-NightlyVersionPrefix {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $match = [regex]::Match($Text, '^\s*(\d+\.\d+\.\d+(?:\.\d+)?)')
    if (-not $match.Success) { return $null }
    return (ConvertTo-BraveVersion -Version $match.Groups[1].Value)
}

function Test-BraveNightlyProductName {
    param([string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($Name -notmatch '(?i)\bBrave\b') { return $false }
    if ($Name -notmatch '(?i)\bNightly\b') { return $false }
    if ($Name -match '(?i)\bOrigin\b') { return $false }
    if ($Name -match '(?i)\b(Beta|Dev|Developer|Stable|Release)\b') { return $false }
    return $true
}

function Test-BravePublisher {
    param([string]$CompanyName)

    if ([string]::IsNullOrWhiteSpace($CompanyName)) { return $false }
    return ($CompanyName -match '(?i)Brave\s+Software')
}

function Get-WindowsPathParent {
    # Parent directory of a Windows-style path by string position, not by
    # [IO.Path]: on a Linux CI runner the backslash is an ordinary character
    # and the .NET APIs would return the whole string unchanged.
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $trimmed = $Path.TrimEnd('\')
    $idx = $trimmed.LastIndexOf('\')
    if ($idx -lt 0) { return $null }
    return $trimmed.Substring(0, $idx)
}

function Test-SameWindowsPath {
    # Windows-path equality by string comparison with forward slashes folded
    # to backslashes. [IO.Path]::GetFullPath is deliberately avoided: its
    # separator handling follows the host OS, and the updater must make the
    # same decision on a Linux CI runner as it does on Windows.
    param(
        [string]$Left,
        [string]$Right
    )

    if ([string]::IsNullOrWhiteSpace($Left) -or [string]::IsNullOrWhiteSpace($Right)) { return $false }
    $normalizedLeft = ($Left.Trim() -replace '/', '\').TrimEnd('\')
    $normalizedRight = ($Right.Trim() -replace '/', '\').TrimEnd('\')
    return [string]::Equals($normalizedLeft, $normalizedRight, [StringComparison]::OrdinalIgnoreCase)
}

function Get-PeArchitecture {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'Missing' }

    $stream = $null
    $reader = $null
    try {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        if ($stream.Length -lt 0x40) { return 'Unknown' }

        $reader = New-Object IO.BinaryReader($stream)
        $stream.Position = 0x3C
        $peOffset = $reader.ReadInt32()
        if ($peOffset -lt 0 -or ($peOffset + 6) -gt $stream.Length) { return 'Unknown' }

        $stream.Position = $peOffset
        $signature = $reader.ReadUInt32()
        if ($signature -ne 0x00004550) { return 'Unknown' }

        $machine = $reader.ReadUInt16()
        switch ($machine) {
            0x014c { return 'x86' }
            0x8664 { return 'x64' }
            0xAA64 { return 'ARM64' }
            0x01c4 { return 'ARM' }
            default { return 'Unknown' }
        }
    } catch {
        return 'Unknown'
    } finally {
        if ($reader) { $reader.Dispose() }
        elseif ($stream) { $stream.Dispose() }
    }
}

function Get-Sha256FromDigest {
    param([string]$Digest)

    if ([string]::IsNullOrWhiteSpace($Digest)) { return $null }
    $match = [regex]::Match($Digest.Trim(), '^' + [regex]::Escape($script:Sha256DigestPrefix) + '([0-9a-fA-F]{64})$')
    if (-not $match.Success) { return $null }
    return $match.Groups[1].Value.ToLowerInvariant()
}

function ConvertFrom-Sha256Sidecar {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $match = [regex]::Match($Text.Trim(), '^([0-9a-fA-F]{64})[ \t]+\*?([^\r\n]+)$')
    if (-not $match.Success) { return $null }

    $fileName = [IO.Path]::GetFileName($match.Groups[2].Value.Trim())
    if ($fileName -cnotmatch ('^' + [regex]::Escape($script:AssetBaseName) + '(?:_\d+(?:_\d+)*)?\.exe$')) { return $null }

    return [pscustomobject]@{
        Hash     = $match.Groups[1].Value.ToLowerInvariant()
        FileName = $fileName
    }
}

function Test-NightlyInstallerUrl {
    param(
        [string]$Url,
        [string]$Version,
        [string]$AssetName
    )

    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    try {
        $uri = [Uri]$Url
    } catch {
        return $false
    }

    if (-not $uri.IsAbsoluteUri) { return $false }
    if ($uri.Scheme -cne 'https') { return $false }
    if ($uri.Host -cne 'github.com') { return $false }
    if ($uri.Port -ne 443) { return $false }
    if ($uri.UserInfo) { return $false }

    $expectedPath = $script:GitHubDownloadPath + $script:TagPrefix + $Version + '/' + $AssetName
    if ($uri.AbsolutePath -cne $expectedPath) { return $false }
    if ($uri.Query -or $uri.Fragment) { return $false }

    return $true
}

function ConvertTo-BraveThumbprint {
    param([string]$Value)

    # The values Brave publishes are 40-character SHA-1 thumbprints;
    # the same algorithm as Get-AuthenticodeSignature.SignerCertificate.Thumbprint.
    # 32-character MD5 values are never compared against this field.
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $thumbprint = $Value.TrimStart([char]0xFEFF).Trim().ToUpperInvariant()
    if ($thumbprint -notmatch '^[0-9A-F]{40}$') { return $null }
    return $thumbprint
}

function Get-HttpStatusCode {
    param($ErrorRecord)

    if ($null -eq $ErrorRecord -or $null -eq $ErrorRecord.Exception) { return $null }
    $response = $null
    try { $response = $ErrorRecord.Exception.Response } catch { return $null }
    if ($null -eq $response) { return $null }

    try {
        if ($response.StatusCode -is [int]) { return [int]$response.StatusCode }
        return [int]$response.StatusCode.value__
    } catch {
        return $null
    }
}

function Invoke-NightlyRequest {
    param(
        [string]$Uri,
        [int]$TimeoutSec = 30,
        [int]$MaxAttempts = 3,
        [hashtable]$Headers = @{}
    )

    try {
        $parsed = [Uri]$Uri
        if ($parsed.Scheme -cne 'https') {
            throw (T "Only HTTPS requests are supported: $Uri" "Yalnızca HTTPS istekleri desteklenir: $Uri")
        }
    } catch {
        throw
    }

    $attempt = 0
    while ($attempt -lt $MaxAttempts) {
        $attempt++
        try {
            $response = Invoke-WebRequest `
                -Uri $Uri `
                -UseBasicParsing `
                -TimeoutSec $TimeoutSec `
                -Headers $Headers `
                -Method Get `
                -ErrorAction Stop

            $content = $response.Content
            if ($content -is [byte[]]) {
                $content = [Text.Encoding]::UTF8.GetString($content)
            }

            return [pscustomobject]@{
                StatusCode = [int]$response.StatusCode
                Content    = [string]$content
                Headers    = $response.Headers
            }
        } catch {
            $status = Get-HttpStatusCode -ErrorRecord $_
            $retryable = $false
            if ($null -eq $status) { $retryable = $true }
            elseif ($status -in @(408, 429, 500, 502, 503, 504)) { $retryable = $true }

            if (-not $retryable -or $attempt -ge $MaxAttempts) {
                $statusText = if ($null -eq $status) { (T 'none' 'yok') } else { [string]$status }
                $exception = New-Object System.Exception(
                    (T ("HTTP request failed: {0} (status: {1})" -f $_.Exception.Message, $statusText) ("HTTP isteği başarısız: {0} (durum: {1})" -f $_.Exception.Message, $statusText))
                )
                $exception.Data['HttpStatus'] = $status
                throw $exception
            }

            $delay = 2 * $attempt
            if ($status -eq 429) {
                $retryAfter = $null
                try {
                    $value = $_.Exception.Response.Headers['Retry-After']
                    if ($value) { $retryAfter = [int]$value }
                } catch {
                    $retryAfter = $null
                }
                if ($retryAfter -and $retryAfter -gt 0 -and $retryAfter -le 10) { $delay = $retryAfter }
            }

            $statusValue = if ($null -eq $status) { (T 'none' 'yok') } else { $status }
            Write-Log (T `
                ('Transient network error (status: {0}); retrying in {1} seconds.' -f $statusValue, $delay) `
                ('Geçici ağ hatası (durum: {0}); {1} saniye sonra yeniden denenecek.' -f $statusValue, $delay)) 'WARN'
            Start-Sleep -Seconds $delay
        }
    }
}

function Get-InternalNightlyVersion {
    try {
        $response = Invoke-NightlyRequest -Uri $script:VersionUrl -TimeoutSec 30 -MaxAttempts 3 -Headers @{
            'Cache-Control' = 'no-cache'
            'Pragma'        = 'no-cache'
        }
    } catch {
        Stop-Nightly (T ("Internal version source could not be reached: " + $_.Exception.Message) ("Internal sürüm kaynağına ulaşılamadı: " + $_.Exception.Message)) $script:ExitNetwork
    }

    $version = Get-NightlyVersionFromText -Text $response.Content
    if (-not $version) {
        $preview = ([string]$response.Content).Trim()
        if ($preview.Length -gt 120) { $preview = $preview.Substring(0, 120) + '...' }
        Stop-Nightly (T ("Internal version response is invalid: '" + $preview + "'") ("Internal sürüm cevabı geçersiz: '" + $preview + "'")) $script:ExitNetwork
    }

    return $version
}

function Get-NightlyRelease {
    param([string]$Version)

    $uri = $script:GitHubApiBase + $script:TagPrefix + [Uri]::EscapeDataString($Version)
    $headers = @{
        Accept                 = 'application/vnd.github+json'
        'User-Agent'           = 'Maintenance-Scripts-Brave-Update'
        'X-GitHub-Api-Version' = '2026-03-10'
    }

    try {
        $response = Invoke-NightlyRequest -Uri $uri -TimeoutSec 30 -MaxAttempts 3 -Headers $headers
    } catch {
        $status = $null
        if ($_.Exception.Data.Contains('HttpStatus')) { $status = $_.Exception.Data['HttpStatus'] }
        if ($status -eq 403 -or $status -eq 429) {
            Stop-Nightly (T 'GitHub API rate limit reached or the request was rejected. Try again later.' 'GitHub API erişim sınırına ulaşıldı veya istek reddedildi. Daha sonra yeniden deneyin.') $script:ExitRelease
        }
        if ($status -eq 404) {
            Stop-Nightly (T ("No release tagged v" + $Version + " was found on GitHub.") ("GitHub üzerinde v" + $Version + " etiketli sürüm bulunamadı.")) $script:ExitRelease
        }
        Stop-Nightly (T ("GitHub release record could not be reached: " + $_.Exception.Message) ("GitHub sürüm kaydına ulaşılamadı: " + $_.Exception.Message)) $script:ExitRelease
    }

    try {
        return ($response.Content | ConvertFrom-Json)
    } catch {
        Stop-Nightly (T ("GitHub release response could not be read as JSON: " + $_.Exception.Message) ("GitHub sürüm cevabı JSON olarak okunamadı: " + $_.Exception.Message)) $script:ExitRelease
    }
}

function Select-NightlyInstallerAsset {
    param(
        $Release,
        [string]$Version,
        [string]$AssetName
    )

    if ($null -eq $Release) { Stop-Nightly (T 'GitHub release record is empty.' 'GitHub sürüm kaydı boş.') $script:ExitRelease }

    $expectedTag = $script:TagPrefix + $Version
    if ([string]$Release.tag_name -cne $expectedTag) {
        Stop-Nightly (T ("GitHub tag mismatch. Expected: {0}; got: {1}" -f $expectedTag, $Release.tag_name) ("GitHub etiketi uyuşmuyor. Beklenen: {0}; gelen: {1}" -f $expectedTag, $Release.tag_name)) $script:ExitRelease
    }
    if ($Release.draft -ne $false) {
        Stop-Nightly (T 'The GitHub release is a draft; installation is not allowed.' 'GitHub sürümü taslak (draft) durumunda; kuruluma izin verilmez.') $script:ExitRelease
    }
    # The pre-release flag is not required: Brave marks some Nightly releases
    # as pre-release and others not, while the tag, the Nightly release name
    # and the exact full-installer asset below remain the same. Verification
    # therefore relies on those fields, never on the flag.

    $namePattern = '^Nightly\s+v?' + [regex]::Escape($Version) + '(?=\s|\(|$)'
    if ([string]$Release.name -notmatch $namePattern) {
        Stop-Nightly (T ("GitHub release name does not match the Nightly expectation: '" + [string]$Release.name + "'") ("GitHub sürüm adı Nightly beklentisiyle uyuşmuyor: '" + [string]$Release.name + "'")) $script:ExitRelease
    }

    $assets = @($Release.assets)
    $nameMatches = @($assets | Where-Object { [string]$_.name -ceq $AssetName })
    if ($nameMatches.Count -ne 1) {
        $similar = @(
            $assets |
                Where-Object { [string]$_.name -match '(?i)Standalone.*Nightly.*Setup\.exe$' } |
                ForEach-Object { [string]$_.name }
        )
        $similarText = if ($similar.Count -gt 0) { (T ' Similar files: ' ' Benzer dosyalar: ') + ($similar -join ', ') } else { '' }
        Stop-Nightly (T `
            ("The full installer '{0}' had to appear exactly once; found: {1}.{2}" -f $AssetName, $nameMatches.Count, $similarText) `
            ("Tam kurulum paketi '{0}' tam olarak bir kez bulunmalıydı; bulunan: {1}.{2}" -f $AssetName, $nameMatches.Count, $similarText)) $script:ExitRelease
    }

    $asset = $nameMatches[0]
    if ([string]$asset.name -cmatch '(?i)silent') {
        Stop-Nightly (T ("A silent installer was offered ('{0}'); silent setups are never used because they can skip the interactive consent. Only the full interactive installer is accepted." -f [string]$asset.name) ("Sessiz (silent) bir kurulum paketi sunuldu ('{0}'); etkileşimli onayı atlayabildiği için sessiz kurulumlar asla kullanılmaz. Yalnızca tam etkileşimli kurulum paketi kabul edilir." -f [string]$asset.name)) $script:ExitRelease
    }
    if ([string]$asset.state -cne 'uploaded') {
        Stop-Nightly (T ("The installer has not finished uploading (state: " + [string]$asset.state + ").") ("Kurulum paketi henüz tam yüklenmemiş (state: " + [string]$asset.state + ").")) $script:ExitRelease
    }
    if ([long]$asset.size -le 0) {
        Stop-Nightly (T 'The installer size is invalid.' 'Kurulum paketi boyutu geçersiz.') $script:ExitRelease
    }
    if (-not (Test-NightlyInstallerUrl -Url ([string]$asset.browser_download_url) -Version $Version -AssetName $AssetName)) {
        Stop-Nightly (T ("The installer download URL does not belong to the official GitHub release: " + [string]$asset.browser_download_url) ("Kurulum paketi indirme adresi resmî GitHub sürümüne ait değil: " + [string]$asset.browser_download_url)) $script:ExitRelease
    }

    return $asset
}

function Get-NightlyExpectedHash {
    param(
        $Release,
        $Asset,
        [string]$Version
    )

    $digestText = [string]$Asset.digest
    $apiHash = $null
    if (-not [string]::IsNullOrWhiteSpace($digestText)) {
        $apiHash = Get-Sha256FromDigest -Digest $digestText
        if (-not $apiHash) {
            Stop-Nightly (T ("The GitHub API digest field is not in the expected sha256:<64 hex> form: '" + $digestText + "'") ("GitHub API digest alanı beklenen sha256:<64 hex> biçiminde değil: '" + $digestText + "'")) $script:ExitIntegrity
        }
    }

    $sidecarName = $script:AssetName + '.sha256'
    $sidecarMatches = @($Release.assets | Where-Object { [string]$_.name -ceq $sidecarName })
    $sidecarHash = $null

    if ($sidecarMatches.Count -gt 1) {
        Stop-Nightly (T 'More than one .sha256 sidecar exists for the same version.' 'Aynı sürümde birden fazla .sha256 yan dosyası var.') $script:ExitIntegrity
    }
    if ($sidecarMatches.Count -eq 1) {
        $sidecar = $sidecarMatches[0]
        if ([string]$sidecar.state -cne 'uploaded') {
            Stop-Nightly (T 'The SHA-256 sidecar has not finished uploading.' 'SHA-256 yan dosyası henüz tam yüklenmemiş.') $script:ExitIntegrity
        }
        if ([long]$sidecar.size -le 0) {
            Stop-Nightly (T 'The SHA-256 sidecar size is invalid.' 'SHA-256 yan dosyası boyutu geçersiz.') $script:ExitIntegrity
        }
        if (-not (Test-NightlyInstallerUrl -Url ([string]$sidecar.browser_download_url) -Version $Version -AssetName $sidecarName)) {
            Stop-Nightly (T 'The SHA-256 sidecar download URL does not belong to the official GitHub release.' 'SHA-256 yan dosyasının indirme adresi resmî GitHub sürümüne ait değil.') $script:ExitIntegrity
        }

        try {
            $sidecarResponse = Invoke-NightlyRequest -Uri ([string]$sidecar.browser_download_url) -TimeoutSec 30 -MaxAttempts 3
        } catch {
            Stop-Nightly (T ("The SHA-256 sidecar could not be downloaded: " + $_.Exception.Message) ("SHA-256 yan dosyası indirilemedi: " + $_.Exception.Message)) $script:ExitIntegrity
        }

        $parsed = ConvertFrom-Sha256Sidecar -Text $sidecarResponse.Content
        if ($null -eq $parsed) {
            Stop-Nightly (T 'The SHA-256 sidecar is malformed or belongs to a different file.' 'SHA-256 yan dosyası beklenen biçimde değil veya yanlış dosyaya ait.') $script:ExitIntegrity
        }
        $sidecarHash = $parsed.Hash
    }

    if ($apiHash -and $sidecarHash -and $apiHash -cne $sidecarHash) {
        Stop-Nightly (T 'The GitHub API digest and the .sha256 sidecar do not match.' 'GitHub API digest değeri ile .sha256 yan dosyası uyuşmuyor.') $script:ExitIntegrity
    }

    $expected = $apiHash
    if (-not $expected) { $expected = $sidecarHash }
    if (-not $expected) {
        Stop-Nightly (T 'No SHA-256 verification was found for the installer; installation is not allowed.' 'Kurulum paketi için SHA-256 doğrulaması bulunamadı; kuruluma izin verilmez.') $script:ExitIntegrity
    }

    return [pscustomobject]@{
        Hash           = $expected
        ApiHash        = $apiHash
        SidecarHash    = $sidecarHash
        SidecarPresent = ($sidecarMatches.Count -eq 1)
    }
}

function Get-BraveThumbprints {
    $values = @()
    $errors = @()

    foreach ($uri in @($script:MainThumbprintUrl, $script:AltThumbprintUrl)) {
        try {
            $response = Invoke-NightlyRequest -Uri $uri -TimeoutSec 30 -MaxAttempts 2
            $values += $response.Content
        } catch {
            $errors += ("{0}: {1}" -f $uri, $_.Exception.Message)
        }
    }

    $thumbprints = @()
    foreach ($value in $values) {
        $thumbprint = ConvertTo-BraveThumbprint -Value $value
        if (-not $thumbprint) {
            Stop-Nightly (T ("The Brave signature thumbprint source is not in the expected 40-character SHA-1 form: '" + ([string]$value).Trim() + "'") ("Brave imza parmak izi kaynağı beklenen 40 karakterlik SHA-1 biçiminde değil: '" + ([string]$value).Trim() + "'")) $script:ExitIntegrity
        }
        $thumbprints += $thumbprint
    }

    $thumbprints = @($thumbprints | Sort-Object -Unique)
    if ($thumbprints.Count -eq 0) {
        $detail = if ($errors.Count -gt 0) { (T ' Detail: ' ' Ayrıntı: ') + ($errors -join ' | ') } else { '' }
        Stop-Nightly ((T 'Brave official signature thumbprints could not be retrieved.' 'Brave resmî imza parmak izleri alınamadı.') + $detail) $script:ExitIntegrity
    }

    return $thumbprints
}

function Get-BraveSignatureEvidence {
    param(
        [string]$Path,
        [string[]]$Thumbprints
    )

    try {
        $signature = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
    } catch {
        return [pscustomobject]@{
            Valid      = $false
            Status     = 'Error'
            Thumbprint = ''
            Subject    = ''
            Message    = $_.Exception.Message
        }
    }

    $thumbprint = ''
    $subject = ''
    if ($signature.SignerCertificate) {
        if ($signature.SignerCertificate.Thumbprint) {
            $thumbprint = $signature.SignerCertificate.Thumbprint.ToUpperInvariant()
        }
        $subject = [string]$signature.SignerCertificate.Subject
    }

    $thumbprintMatches = ($Thumbprints -contains $thumbprint)
    $valid = ($signature.Status -eq 'Valid') -and $thumbprintMatches

    $message = if ($signature.Status -ne 'Valid') {
        (T ('Signature status: ' + [string]$signature.Status) ('İmza durumu: ' + [string]$signature.Status))
    } elseif (-not $thumbprintMatches) {
        (T 'The signature certificate does not match the official Brave thumbprints.' 'İmza sertifikası Brave resmî parmak izleriyle eşleşmiyor.')
    } else {
        (T 'The signature is valid and matches the official Brave certificate.' 'İmza geçerli ve Brave resmî sertifikasıyla eşleşiyor.')
    }

    return [pscustomobject]@{
        Valid      = $valid
        Status     = [string]$signature.Status
        Thumbprint = $thumbprint
        Subject    = $subject
        Message    = $message
    }
}

function Get-FileSha256 {
    param([string]$Path)

    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}

function Test-NightlyInstallerFile {
    param(
        [string]$Path,
        [long]$Size,
        [string]$Sha256,
        [string[]]$Thumbprints
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [pscustomobject]@{ Valid = $false; Reason = (T 'File not found.' 'Dosya bulunamadı.'); Signature = $null }
    }

    $item = Get-Item -LiteralPath $Path
    if ($item.Length -ne $Size) {
        return [pscustomobject]@{ Valid = $false; Reason = (T ("Size mismatch: {0} / {1}" -f $item.Length, $Size) ("Boyut uyuşmuyor: {0} / {1}" -f $item.Length, $Size)); Signature = $null }
    }

    try {
        $actualHash = Get-FileSha256 -Path $Path
    } catch {
        return [pscustomobject]@{ Valid = $false; Reason = ((T 'SHA-256 could not be computed: ' 'SHA-256 hesaplanamadı: ') + $_.Exception.Message); Signature = $null }
    }

    if ($actualHash -cne $Sha256) {
        return [pscustomobject]@{ Valid = $false; Reason = (T 'SHA-256 mismatch.' 'SHA-256 uyuşmuyor.'); Signature = $null }
    }

    $signature = Get-BraveSignatureEvidence -Path $Path -Thumbprints $Thumbprints
    if (-not $signature.Valid) {
        return [pscustomobject]@{ Valid = $false; Reason = $signature.Message; Signature = $signature }
    }

    return [pscustomobject]@{ Valid = $true; Reason = (T 'File size, SHA-256, and Authenticode verified.' 'Dosya boyutu, SHA-256 ve Authenticode doğrulandı.'); Signature = $signature }
}

function Get-NightlyInstaller {
    param(
        $Asset,
        [string]$Version,
        [string]$Sha256,
        [string[]]$Thumbprints
    )

    $localAppData = Get-NightlyLocalAppData
    if (-not $localAppData) {
        Stop-Nightly (T 'LOCALAPPDATA was not found; the cache location cannot be determined.' 'LOCALAPPDATA bulunamadı; önbellek konumu belirlenemiyor.') $script:ExitEnvironment
    }

    $script:CacheRoot = $localAppData.TrimEnd('\') + '\' + $script:ToolDataFolderName + '\' + $script:CacheFolderName
    try {
        if (-not (Test-Path -LiteralPath $script:CacheRoot)) {
            $null = New-Item -ItemType Directory -Path $script:CacheRoot -Force
        }
    } catch {
        Stop-Nightly (T ("The cache folder could not be created: " + $_.Exception.Message) ("Önbellek klasörü oluşturulamadı: " + $_.Exception.Message)) $script:ExitEnvironment
    }

    $fileName = $script:AssetBaseName + '_' + $Version + '.exe'
    $finalPath = Join-Path $script:CacheRoot $fileName
    $partialPath = $finalPath + $script:PartialDownloadSuffix

    if (Test-Path -LiteralPath $partialPath) {
        Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
    }

    if (Test-Path -LiteralPath $finalPath) {
        $cached = Test-NightlyInstallerFile -Path $finalPath -Size ([long]$Asset.size) -Sha256 $Sha256 -Thumbprints $Thumbprints
        if ($cached.Valid) {
            Write-Log ((T 'Cached package re-verified: ' 'Önbellekteki paket yeniden doğrulandı: ') + $finalPath) 'OK'
            return $finalPath
        }
        Write-Log ((T 'Cached package is invalid (' 'Önbellekteki paket geçersiz (') + $cached.Reason + (T '); deleting.' '); siliniyor.')) 'WARN'
        Remove-Item -LiteralPath $finalPath -Force -ErrorAction SilentlyContinue
    }

    Write-Log ((T 'Downloading: ' 'İndiriliyor: ') + $fileName) 'STEP'
    Write-Log ((T 'URL: ' 'Adres: ') + [string]$Asset.browser_download_url) 'DEBUG'

    $downloadError = $null
    try {
        Invoke-WebRequest `
            -Uri ([string]$Asset.browser_download_url) `
            -OutFile $partialPath `
            -UseBasicParsing `
            -TimeoutSec 1800 `
            -ErrorAction Stop
    } catch {
        $downloadError = $_
    }

    if ($downloadError) {
        if (Test-Path -LiteralPath $partialPath) {
            Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
        }
        Stop-Nightly (T ("The package could not be downloaded: " + $downloadError.Exception.Message) ("Paket indirilemedi: " + $downloadError.Exception.Message)) $script:ExitNetwork
    }

    if (-not (Test-Path -LiteralPath $partialPath -PathType Leaf)) {
        Stop-Nightly (T 'The download produced no file.' 'İndirme işlemi bir dosya oluşturmadı.') $script:ExitNetwork
    }

    $downloaded = Test-NightlyInstallerFile -Path $partialPath -Size ([long]$Asset.size) -Sha256 $Sha256 -Thumbprints $Thumbprints
    if (-not $downloaded.Valid) {
        Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
        Stop-Nightly (T ("The downloaded package could not be verified: " + $downloaded.Reason) ("İndirilen paket doğrulanamadı: " + $downloaded.Reason)) $script:ExitIntegrity
    }

    try {
        Move-Item -LiteralPath $partialPath -Destination $finalPath -Force
    } catch {
        Remove-Item -LiteralPath $partialPath -Force -ErrorAction SilentlyContinue
        Stop-Nightly (T ("The verified package could not be moved into the cache: " + $_.Exception.Message) ("Doğrulanmış paket önbelleğe taşınamadı: " + $_.Exception.Message)) $script:ExitIntegrity
    }

    Write-Log (T 'Package downloaded and all integrity checks passed.' 'Paket indirildi ve bütünlük kontrolleri geçti.') 'OK'
    return $finalPath
}

function Clear-NightlyCache {
    # The job is done: the verified installer is no longer needed. Only the
    # contents of the updater's own cache folder are removed; the folder
    # itself stays so a failed later run can still reuse it.
    if (-not $script:CacheRoot) { return }
    if (-not (Test-Path -LiteralPath $script:CacheRoot -PathType Container)) { return }

    $cleared = $true
    foreach ($child in @(Get-ChildItem -LiteralPath $script:CacheRoot -Force -ErrorAction SilentlyContinue)) {
        try {
            Remove-Item -LiteralPath $child.FullName -Recurse -Force -ErrorAction Stop
        } catch {
            $cleared = $false
            Write-Log ((T 'A cached file could not be removed: ' 'Önbellekteki bir dosya kaldırılamadı: ') + $_.Exception.Message) 'WARN'
        }
    }
    if ($cleared) {
        Write-Log ((T 'Cache cleared after the completed run: ' 'Koşu tamamlandıktan sonra önbellek temizlendi: ') + $script:CacheRoot) 'OK'
    }
}

function Get-BraveNightlyRegistryEntries {
    $roots = $script:UninstallRegistryRoots

    $entries = @()
    foreach ($root in $roots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($key in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $properties = $null
            try {
                $properties = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction Stop
            } catch {
                continue
            }

            if (-not (Test-BraveNightlyProductName -Name ([string]$properties.DisplayName))) { continue }

            $entries += [pscustomobject]@{
                DisplayName     = [string]$properties.DisplayName
                DisplayVersion  = [string]$properties.DisplayVersion
                Publisher       = [string]$properties.Publisher
                InstallLocation = [string]$properties.InstallLocation
                DisplayIcon     = [string]$properties.DisplayIcon
                KeyPath         = [string]$key.PSPath
            }
        }
    }

    return $entries
}

function Get-ExecutableFromDisplayIcon {
    param([string]$DisplayIcon)

    if ([string]::IsNullOrWhiteSpace($DisplayIcon)) { return $null }
    $value = $DisplayIcon.Trim()

    if ($value.StartsWith('"')) {
        $end = $value.IndexOf('"', 1)
        if ($end -gt 1) { return $value.Substring(1, $end - 1) }
    }

    $comma = $value.LastIndexOf(',')
    if ($comma -gt 0) { $value = $value.Substring(0, $comma) }
    return $value.Trim()
}

function Get-NightlyFileVersionInfo {
    param([string]$Path)

    return [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
}

function Read-BraveNightlyExecutable {
    param(
        [string]$Path,
        [string]$RegistryDisplayName,
        [string]$RegistryVersion,
        [string]$RegistryPublisher
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }

    $info = $null
    try {
        $info = Get-NightlyFileVersionInfo -Path $Path
    } catch {
        return $null
    }

    $productName = [string]$info.ProductName
    $fileDescription = [string]$info.FileDescription
    $companyName = [string]$info.CompanyName
    $productVersion = Get-NightlyVersionPrefix -Text ([string]$info.ProductVersion)
    $fileVersion = Get-NightlyVersionPrefix -Text ([string]$info.FileVersion)

    if (-not (Test-BravePublisher -CompanyName $companyName)) { return $null }
    if ($RegistryPublisher -and -not (Test-BravePublisher -CompanyName $RegistryPublisher)) { return $null }

    # The registry name alone is not treated as evidence; the product and file
    # description must be Nightly. This way a Stable/Beta/Dev installation that
    # happens to match a Nightly record is still not accepted as the target.
    $nightlyEvidence = (Test-BraveNightlyProductName -Name $productName) -or
        (Test-BraveNightlyProductName -Name $fileDescription)

    if (-not $nightlyEvidence) { return $null }

    if ($productVersion -and $fileVersion) {
        if ((Compare-NightlyVersion -Left $productVersion -Right $fileVersion) -ne 0) {
            Stop-Nightly (T ("brave.exe version information conflicts: ProductVersion={0}, FileVersion={1}" -f $productVersion, $fileVersion) ("brave.exe sürüm bilgileri çelişiyor: ProductVersion={0}, FileVersion={1}" -f $productVersion, $fileVersion)) $script:ExitDetection
        }
    }

    $version = $null
    if ($productVersion) {
        $version = $productVersion
    } elseif ($fileVersion) {
        $version = $fileVersion
    }

    if (-not $version) {
        Stop-Nightly (T ("brave.exe version could not be read: " + $Path) ("brave.exe sürümü okunamadı: " + $Path)) $script:ExitDetection
    }

    if ($RegistryVersion) {
        $registryNumeric = Get-NightlyVersionPrefix -Text $RegistryVersion
        if ($registryNumeric -and (Compare-NightlyVersion -Left $registryNumeric -Right $version) -ne 0) {
            Stop-Nightly (T ("Registry version ({0}) does not match brave.exe version ({1})." -f $registryNumeric, $version) ("Kayıt defteri sürümü ({0}) ile brave.exe sürümü ({1}) uyuşmuyor." -f $registryNumeric, $version)) $script:ExitDetection
        }
    }

    $architecture = Get-PeArchitecture -Path $Path
    if ($architecture -ne $script:RequiredArchitecture) {
        Stop-Nightly (T ("Brave Nightly is not x64 (architecture: " + $architecture + "); installation stopped.") ("Brave Nightly x64 değil (mimari: " + $architecture + "); kurulum durduruldu.")) $script:ExitDetection
    }

    # Windows-style path by string, not [IO.Path] (see Get-WindowsPathParent):
    # separator handling must not depend on the host OS of the runner.
    $normalizedPath = ($Path.Trim() -replace '/', '\').TrimEnd('\')

    return [pscustomobject]@{
        ExePath      = $normalizedPath
        InstallDir   = Get-WindowsPathParent $normalizedPath
        Version      = $version
        ProductName  = $productName
        CompanyName  = $companyName
        Architecture = $architecture
        DisplayName  = $RegistryDisplayName
        Publisher    = $companyName
    }
}

function Split-NightlyCommandLine {
    param([string]$CommandLine)

    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return @() }

    $tokens = New-Object System.Collections.ArrayList
    $current = New-Object System.Text.StringBuilder
    $inQuotes = $false
    $started = $false

    foreach ($character in $CommandLine.ToCharArray()) {
        if ($character -eq '"') {
            $inQuotes = -not $inQuotes
            $started = $true
            continue
        }
        if (-not $inQuotes -and [char]::IsWhiteSpace($character)) {
            if ($started) {
                $null = $tokens.Add($current.ToString())
                $null = $current.Clear()
                $started = $false
            }
            continue
        }
        $null = $current.Append($character)
        $started = $true
    }

    if ($started) { $null = $tokens.Add($current.ToString()) }
    return @($tokens.ToArray())
}

function Get-NightlyUserDataDirArgument {
    param([string]$CommandLine)

    $isHelperProcess = $false
    $value = $null

    foreach ($token in @(Split-NightlyCommandLine -CommandLine $CommandLine)) {
        if ($token.StartsWith($script:ChromiumTypeSwitch, [StringComparison]::OrdinalIgnoreCase)) {
            $isHelperProcess = $true
            continue
        }
        if ($token.StartsWith($script:UserDataDirSwitch, [StringComparison]::OrdinalIgnoreCase)) {
            $candidate = $token.Substring($script:UserDataDirSwitch.Length).Trim()
            if (-not [string]::IsNullOrWhiteSpace($candidate)) { $value = $candidate }
        }
    }

    # Helper processes (crashpad, renderer, gpu-process, utility) inherit the
    # browser switch, so only the main process may define the profile path.
    if ($isHelperProcess) { return $null }
    return $value
}

function Get-BraveNightlyProfilePath {
    param([string]$ExePath)

    $defaultPath = $null
    $localAppData = Get-NightlyLocalAppData
    if ($localAppData) {
        # Backslash-joined by hand: Join-Path would use the host separator,
        # and this string must match a Windows profile path on any runner.
        $defaultPath = $localAppData.TrimEnd('\') + '\' + $script:BraveInstallFolder + '\' + $script:BraveUserDataFolder
    }

    $customPaths = @()
    try {
        $processes = @(Get-CimInstance -ClassName $script:ProcessClassName -Filter ("Name = '{0}'" -f $script:BraveExeName) -ErrorAction Stop)
        foreach ($process in $processes) {
            if (-not (Test-SameWindowsPath -Left ([string]$process.ExecutablePath) -Right $ExePath)) { continue }
            $value = Get-NightlyUserDataDirArgument -CommandLine ([string]$process.CommandLine)
            if (-not [string]::IsNullOrWhiteSpace($value)) { $customPaths += $value }
        }
    } catch {
        # When process information cannot be read, the default profile path is used.
    }

    $unique = @()
    foreach ($path in $customPaths) {
        $known = $false
        foreach ($existing in $unique) {
            if (Test-SameWindowsPath -Left $existing -Right $path) {
                $known = $true
                break
            }
        }
        if (-not $known) { $unique += $path }
    }

    if ($unique.Count -gt 1) {
        Stop-Nightly (T 'More than one --user-data-dir path was found; the profile location is ambiguous.' 'Birden fazla --user-data-dir yolu bulundu; profil konumu belirsiz.') $script:ExitDetection
    }
    if ($unique.Count -eq 1) {
        return $unique[0]
    }
    return $defaultPath
}

function Get-NightlyFullBackupRoot {
    $localAppData = Get-NightlyLocalAppData
    if (-not $localAppData) { return $null }
    return (Join-Path (Join-Path $localAppData.TrimEnd('\', '/') $script:ToolDataFolderName) $script:FullBackupFolderName)
}

function Get-BraveNightlyBackupPath {
    param(
        [string]$ProfilePath,
        [datetime]$Timestamp
    )

    if ([string]::IsNullOrWhiteSpace($ProfilePath)) { return $null }
    $backupRoot = Get-NightlyFullBackupRoot
    if (-not $backupRoot) { return $null }

    $baseName = $script:BackupFolderPrefix + $Timestamp.ToString($script:TimestampFormat)
    $candidate = Join-Path $backupRoot $baseName
    $suffix = 1
    while (Test-Path -LiteralPath $candidate) {
        $suffix++
        $candidate = Join-Path $backupRoot ($baseName + '_' + $suffix)
        if ($suffix -gt 100) { return $null }
    }
    return $candidate
}

function Measure-NightlyTree {
    param([string]$Path)

    $files = @(Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction Stop)
    $bytes = [long]0
    foreach ($file in $files) { $bytes += $file.Length }
    return [pscustomobject]@{
        FileCount  = $files.Count
        TotalBytes = $bytes
    }
}

function Get-NightlyBackupFileHash {
    param([string]$Path)

    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $hash = $sha.ComputeHash($stream)
        return (([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant())
    } finally {
        if ($stream) { $stream.Dispose() }
        $sha.Dispose()
    }
}

function Copy-BraveNightlyProfileBackup {
    param(
        [string]$ProfilePath,
        [string]$Destination,
        [int]$MaxAttempts = 3,
        [int]$RetryDelayMilliseconds = 250,
        [int]$ProgressEvery = 500
    )

    if (-not (Test-Path -LiteralPath $ProfilePath -PathType Container)) {
        return [pscustomobject]@{ Created = $false; Partial = $false; Message = (T 'Profile folder not found.' 'Profil klasörü bulunamadı.'); Destination = $Destination; FileCount = 0; TotalBytes = [long]0; Skipped = @(); SkippedCount = 0; SkippedReport = $null }
    }
    if (Test-Path -LiteralPath $Destination) {
        return [pscustomobject]@{ Created = $false; Partial = $false; Message = (T 'The backup destination already exists; nothing was overwritten.' 'Yedek hedefi zaten var; üzerine yazılmadı.'); Destination = $Destination; FileCount = 0; TotalBytes = [long]0; Skipped = @(); SkippedCount = 0; SkippedReport = $null }
    }

    try {
        # Walking the source tree explicitly lets each file succeed or fail on
        # its own. A single locked file (for example a leftover Sessions\Tabs_*
        # handle after the browser closed) used to abort the whole copy and
        # delete every byte already copied.
        $root = [System.IO.Path]::GetFullPath($ProfilePath).TrimEnd('\', '/')
        $sourceFiles = New-Object System.Collections.Generic.List[object]
        $sourceDirs = New-Object System.Collections.Generic.List[string]
        $sourceLinks = New-Object System.Collections.Generic.List[object]
        $pending = New-Object System.Collections.Generic.Stack[string]
        $pending.Push($root)
        while ($pending.Count -gt 0) {
            $dir = $pending.Pop()
            foreach ($sub in @([System.IO.Directory]::GetDirectories($dir))) {
                $relativeDir = $sub.Substring($root.Length).TrimStart('\', '/')
                # A junction or symbolic link can lead outside the profile or
                # back into it, so it is never followed: following it would
                # copy foreign data into the backup or loop until the path
                # length fails. It is reported as skipped instead.
                $subAttributes = [System.IO.File]::GetAttributes($sub)
                if (($subAttributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    $sourceLinks.Add([pscustomobject]@{
                        RelativePath = $relativeDir + '\'
                        Reason       = (T 'reparse point (junction or symbolic link) was not followed' 'yeniden ayrıştırma noktası (junction veya sembolik bağ) izlenmedi')
                    })
                    continue
                }
                if ($relativeDir) { $sourceDirs.Add($relativeDir) }
                $pending.Push($sub)
            }
            foreach ($file in @([System.IO.Directory]::GetFiles($dir))) {
                $relativeFile = $file.Substring($root.Length).TrimStart('\', '/')
                $sourceFiles.Add([pscustomobject]@{ SourcePath = $file; RelativePath = $relativeFile })
            }
        }

        $null = New-Item -ItemType Directory -Path $Destination -Force -ErrorAction Stop
        foreach ($relativeDir in $sourceDirs) {
            $null = New-Item -ItemType Directory -Path (Join-Path $Destination $relativeDir) -Force -ErrorAction Stop
        }

        $attempts = [Math]::Max(1, $MaxAttempts)
        $skipped = New-Object System.Collections.Generic.List[object]
        foreach ($link in $sourceLinks) { $skipped.Add($link) }
        $verifiedCount = 0
        $verifiedBytes = [long]0
        # A copy that runs for minutes without a line is indistinguishable from
        # a hang and leaves no evidence of how far it got, so report progress at
        # a fixed interval; 0 disables the reports.
        $progressEvery = [Math]::Max(0, $ProgressEvery)
        $nextProgressAt = if ($progressEvery -gt 0) { $progressEvery } else { [int]::MaxValue }

        foreach ($entry in $sourceFiles) {
            # Progress is reported from the counters so both the copied and the
            # skipped path reach it without a second copy of the check.
            $processed = $verifiedCount + $skipped.Count
            if ($processed -ge $nextProgressAt) {
                Write-Log (T ("Backing up: {0} of {1} files processed ({2:N1} MB verified)." -f $processed, $sourceFiles.Count, ($verifiedBytes / 1MB)) ("Yedekleniyor: {1} dosyadan {0} dosya işlendi ({2:N1} MB doğrulandı)." -f $processed, $sourceFiles.Count, ($verifiedBytes / 1MB))) 'INFO'
                $nextProgressAt = $processed + $progressEvery
            }

            $destPath = Join-Path $Destination $entry.RelativePath
            $copied = $false
            $copyError = $null
            for ($attempt = 1; $attempt -le $attempts; $attempt++) {
                try {
                    $destDir = [System.IO.Path]::GetDirectoryName($destPath)
                    if ($destDir) { $null = [System.IO.Directory]::CreateDirectory($destDir) }
                    [System.IO.File]::Copy($entry.SourcePath, $destPath, $true)
                    $copied = $true
                    break
                } catch {
                    $failure = $_.Exception
                    while ($failure -and ($failure -is [System.Management.Automation.MethodInvocationException]) -and $failure.InnerException) {
                        $failure = $failure.InnerException
                    }
                    $copyError = $failure
                    try {
                        if (Test-Path -LiteralPath $destPath -PathType Leaf) {
                            Remove-Item -LiteralPath $destPath -Force -ErrorAction SilentlyContinue
                        }
                    } catch {
                        # A partial destination file is cleaned up again on the next attempt.
                    }
                    $retryable = ($failure -is [System.IO.IOException]) -and
                        -not ($failure -is [System.IO.FileNotFoundException]) -and
                        -not ($failure -is [System.IO.DirectoryNotFoundException])
                    if (-not $retryable -or $attempt -ge $attempts) { break }
                    if ($RetryDelayMilliseconds -gt 0) {
                        Start-Sleep -Milliseconds ($RetryDelayMilliseconds * $attempt)
                    }
                }
            }

            if (-not $copied) {
                $reason = if ($copyError -and $copyError.Message) { [string]$copyError.Message } else { 'copy failed' }
                $skipped.Add([pscustomobject]@{ RelativePath = $entry.RelativePath; Reason = $reason })
                continue
            }

            try {
                $sourceHash = Get-NightlyBackupFileHash -Path $entry.SourcePath
                $destHash = Get-NightlyBackupFileHash -Path $destPath
                if (-not [string]::Equals($sourceHash, $destHash, [StringComparison]::OrdinalIgnoreCase)) {
                    throw (New-Object System.IO.IOException (T 'SHA-256 verification failed.' 'SHA-256 doğrulaması başarısız oldu.'))
                }
                $verifiedCount++
                $verifiedBytes += (New-Object System.IO.FileInfo $entry.SourcePath).Length
            } catch {
                $failure = $_.Exception
                while ($failure -and ($failure -is [System.Management.Automation.MethodInvocationException]) -and $failure.InnerException) {
                    $failure = $failure.InnerException
                }
                $reason = if ($failure -and $failure.Message) { [string]$failure.Message } else { [string]$failure }
                try {
                    if (Test-Path -LiteralPath $destPath -PathType Leaf) {
                        Remove-Item -LiteralPath $destPath -Force -ErrorAction SilentlyContinue
                    }
                } catch {
                    # The unverified destination file is not counted as copied.
                }
                $skipped.Add([pscustomobject]@{ RelativePath = $entry.RelativePath; Reason = $reason })
            }
        }

        if ($sourceFiles.Count -gt 0 -and $verifiedCount -eq 0) {
            if (Test-Path -LiteralPath $Destination) {
                Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
            }
            $first = $skipped[0]
            $message = T ("No profile file could be copied and verified; {0} file(s) were skipped. First error: {1} ({2})" -f $skipped.Count, $first.RelativePath, $first.Reason) ("Hiçbir profil dosyası kopyalanıp doğrulanamadı; {0} dosya atlandı. İlk hata: {1} ({2})" -f $skipped.Count, $first.RelativePath, $first.Reason)
            return [pscustomobject]@{
                Created       = $false
                Partial       = $false
                Message       = $message
                Destination   = $Destination
                FileCount     = 0
                TotalBytes    = [long]0
                Skipped       = $skipped.ToArray()
                SkippedCount  = $skipped.Count
                SkippedReport = $null
            }
        }

        $skippedReport = $null
        if ($skipped.Count -gt 0) {
            $skippedReport = Join-Path $Destination $script:SkippedReportFileName
            try {
                $reportLines = New-Object System.Collections.Generic.List[string]
                $reportLines.Add((T 'Skipped profile files (path | reason):' 'Atlanan profil dosyaları (yol | neden):'))
                foreach ($skip in $skipped) {
                    $reportLines.Add($skip.RelativePath + ' | ' + ((($skip.Reason) -replace "`r?`n", ' ')))
                }
                [System.IO.File]::WriteAllLines($skippedReport, $reportLines.ToArray(), (New-Object System.Text.UTF8Encoding -ArgumentList $false))
            } catch {
                $skippedReport = $null
            }
            $message = T ("Backup partial: {0} of {1} files verified ({2} bytes); {3} file(s) were skipped." -f $verifiedCount, $sourceFiles.Count, $verifiedBytes, $skipped.Count) ("Yedek kısmi: {1} dosyadan {0} dosya doğrulandı ({2} bayt); {3} dosya atlandı." -f $verifiedCount, $sourceFiles.Count, $verifiedBytes, $skipped.Count)
            return [pscustomobject]@{
                Created       = $true
                Partial       = $true
                Message       = $message
                Destination   = $Destination
                FileCount     = $verifiedCount
                TotalBytes    = $verifiedBytes
                Skipped       = $skipped.ToArray()
                SkippedCount  = $skipped.Count
                SkippedReport = $skippedReport
            }
        }

        $message = T ("Backup verified: {0} files / {1} bytes." -f $verifiedCount, $verifiedBytes) ("Yedek doğrulandı: {0} dosya / {1} bayt." -f $verifiedCount, $verifiedBytes)
        return [pscustomobject]@{
            Created       = $true
            Partial       = $false
            Message       = $message
            Destination   = $Destination
            FileCount     = $verifiedCount
            TotalBytes    = $verifiedBytes
            Skipped       = @()
            SkippedCount  = 0
            SkippedReport = $null
        }
    } catch {
        if (Test-Path -LiteralPath $Destination) {
            Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction SilentlyContinue
        }
        return [pscustomobject]@{ Created = $false; Partial = $false; Message = $_.Exception.Message; Destination = $Destination; FileCount = 0; TotalBytes = [long]0; Skipped = @(); SkippedCount = 0; SkippedReport = $null }
    }
}

function Remove-OldNightlyBackups {
    param(
        [string]$BackupRoot,
        [string]$CurrentDestination
    )

    # Controlled rotation: only timestamped UserData_* folders that sit
    # directly inside the Full-Backup root and are not the freshly created
    # backup are removed. Anything else inside that folder is left untouched.
    if ([string]::IsNullOrWhiteSpace($BackupRoot)) { return }
    if (-not (Test-Path -LiteralPath $BackupRoot -PathType Container)) { return }
    # Rotation must never run without knowing which backup to keep: an empty
    # current destination would match every timestamped folder and delete the
    # whole set, so the call is refused instead.
    if ([string]::IsNullOrWhiteSpace($CurrentDestination)) { return }

    $currentFullPath = $CurrentDestination
    try { $currentFullPath = [IO.Path]::GetFullPath($CurrentDestination).TrimEnd('\') } catch { }

    foreach ($child in @(Get-ChildItem -LiteralPath $BackupRoot -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($child.Name -cnotmatch $script:BackupFolderPattern) { continue }
        $childFullPath = $child.FullName
        try { $childFullPath = [IO.Path]::GetFullPath($child.FullName).TrimEnd('\') } catch { }
        if ([string]::Equals($childFullPath, $currentFullPath, [StringComparison]::OrdinalIgnoreCase)) { continue }
        try {
            Remove-Item -LiteralPath $child.FullName -Recurse -Force -ErrorAction Stop
            Write-Log ((T 'Previous full backup removed: ' 'Önceki tam yedek kaldırıldı: ') + $child.FullName) 'INFO'
        } catch {
            Write-Log ((T 'The previous full backup could not be removed: ' 'Önceki tam yedek kaldırılamadı: ') + $_.Exception.Message) 'WARN'
        }
    }
}

function Remove-NightlyFullBackup {
    param([string]$Destination)

    # Permanent deletion is limited to the timestamped folder this run created,
    # sitting directly inside the tool's own Full-Backup root. A foreign name, a
    # nested path, another root or a reparse point is refused without deleting.
    $refused = [pscustomobject]@{
        Removed = $false
        Message = (T 'The path is not a full backup created by this run.' 'Bu yol bu koşunun oluşturduğu bir tam yedek değil.')
    }
    if ([string]::IsNullOrWhiteSpace($Destination)) { return $refused }

    $root = Get-NightlyFullBackupRoot
    if (-not $root) {
        $refused.Message = (T 'The full backup root could not be resolved.' 'Tam yedek kökü çözümlenemedi.')
        return $refused
    }

    $targetPath = $Destination
    $rootPath = $root
    try {
        $targetPath = [IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')
        $rootPath = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
    } catch {
        $refused.Message = (T 'The full backup path could not be resolved.' 'Tam yedek yolu çözümlenemedi.')
        return $refused
    }

    $parentPath = $null
    try { $parentPath = [IO.Path]::GetDirectoryName($targetPath) } catch { }
    # Fold both separators to '\' for the comparison only: GetFullPath does
    # not fold '\' on Linux, so a root or destination written with the other
    # platform's separator would otherwise never match its parent.
    $rootKey = $rootPath.Replace('/', '\')
    $parentKey = if ($null -ne $parentPath) { $parentPath.Replace('/', '\') } else { $parentPath }
    if (-not [string]::Equals($parentKey, $rootKey, [StringComparison]::OrdinalIgnoreCase)) {
        return $refused
    }
    if ([IO.Path]::GetFileName($targetPath) -cnotmatch $script:BackupFolderPattern) {
        return $refused
    }
    if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) {
        $refused.Message = (T 'The full backup folder was not found.' 'Tam yedek klasörü bulunamadı.')
        return $refused
    }

    try {
        $item = Get-Item -LiteralPath $targetPath -Force -ErrorAction Stop
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            return [pscustomobject]@{
                Removed = $false
                Message = (T 'The full backup folder is a reparse point; nothing was deleted.' 'Tam yedek klasörü bir yeniden ayrıştırma noktası; hiçbir şey silinmedi.')
            }
        }
        Remove-Item -LiteralPath $targetPath -Recurse -Force -ErrorAction Stop
    } catch {
        return [pscustomobject]@{ Removed = $false; Message = $_.Exception.Message }
    }

    if (Test-Path -LiteralPath $targetPath) {
        return [pscustomobject]@{
            Removed = $false
            Message = (T 'The full backup folder still exists after the deletion attempt.' 'Tam yedek klasörü silme denemesinden sonra hâlâ var.')
        }
    }
    return [pscustomobject]@{
        Removed = $true
        Message = (T 'The full backup was deleted permanently.' 'Tam yedek kalıcı olarak silindi.')
    }
}

function Get-NightlyCriticalFileNames {
    # The installer must never touch these profile files; they are copied out
    # before installation and compared by SHA-256 afterwards.
    return @(
        'Bookmarks',
        'Bookmarks.bak',
        'Favicons',
        'Favicons-journal',
        'Preferences',
        'Secure Preferences'
    )
}

function Get-NightlyCriticalBackupRoot {
    $localAppData = Get-NightlyLocalAppData
    if (-not $localAppData) { return $null }
    return ($localAppData.TrimEnd('\') + '\' + $script:ToolDataFolderName + '\' + $script:TempBackupFolderName)
}

function Copy-NightlyCriticalFiles {
    param([string]$ProfilePath)

    $root = Get-NightlyCriticalBackupRoot
    if (-not $root) {
        Write-Log (T 'LOCALAPPDATA was not found; the critical-file backup could not be created.' 'LOCALAPPDATA bulunamadı; mühim dosya yedeği oluşturulamadı.') 'WARN'
        return $null
    }

    $sourceDir = Join-Path $ProfilePath $script:BraveDefaultProfileFolder
    if (-not (Test-Path -LiteralPath $sourceDir -PathType Container)) {
        Write-Log ((T 'The Default profile folder was not found; no critical files were copied: ' 'Default profil klasörü bulunamadı; mühim dosyalar kopyalanmadı: ') + $sourceDir) 'WARN'
        return $null
    }

    # The Temp-Backup folder belongs to this tool alone, so a fresh run starts
    # from a clean folder instead of mixing copies from different runs.
    try {
        if (Test-Path -LiteralPath $root) {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
        }
        $null = New-Item -ItemType Directory -Path $root -Force -ErrorAction Stop
    } catch {
        Write-Log ((T 'The critical-file backup folder could not be prepared: ' 'Mühim dosya yedeği klasörü hazırlanamadı: ') + $_.Exception.Message) 'WARN'
        return $null
    }

    Write-Log ((T 'Backing up critical profile files to: ' 'Mühim profil dosyaları yedekleniyor: ') + $root) 'STEP'
    $manifest = @()
    foreach ($name in (Get-NightlyCriticalFileNames)) {
        $sourcePath = Join-Path $sourceDir $name
        $entry = [pscustomobject]@{
            Name          = $name
            SourcePath    = $sourcePath
            ExistedBefore = $false
            Sha256        = $null
            Size          = [long]0
            LastWriteTime = $null
            BackupPath    = $null
            Note          = $null
        }
        if (Test-Path -LiteralPath $sourcePath -PathType Leaf) {
            $entry.ExistedBefore = $true
            $entry.BackupPath = (Join-Path $root $name)
            try {
                # Record the metadata and hash the source first, then prove the
                # copy carries the same content: a hash taken after the copy
                # could describe a source that changed in between, and the
                # post-install comparison would then report a false difference.
                $sourceInfo = Get-Item -LiteralPath $sourcePath -ErrorAction Stop
                $entry.Size = [long]$sourceInfo.Length
                $entry.LastWriteTime = $sourceInfo.LastWriteTime
                $entry.Sha256 = (Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256 -ErrorAction Stop).Hash
                Copy-Item -LiteralPath $sourcePath -Destination $entry.BackupPath -Force -ErrorAction Stop
                $copiedHash = (Get-FileHash -LiteralPath $entry.BackupPath -Algorithm SHA256 -ErrorAction Stop).Hash
                if (-not [string]::Equals($copiedHash, $entry.Sha256, [StringComparison]::OrdinalIgnoreCase)) {
                    Remove-Item -LiteralPath $entry.BackupPath -Force -ErrorAction SilentlyContinue
                    throw (New-Object System.IO.IOException (T 'The critical-file copy does not match the source SHA-256.' 'Mühim dosya kopyası kaynak SHA-256 değeriyle eşleşmiyor.'))
                }
            } catch {
                $entry.Note = (T ("could not be copied or hashed: " + $_.Exception.Message) ("kopyalanamadı veya özeti alınamadı: " + $_.Exception.Message))
                Write-Log ((T "Critical file '" 'Mühim dosya ''') + $name + (T "' could not be backed up: " "' yedeklenemedi: ") + $_.Exception.Message) 'WARN'
            }
        }
        $manifest += $entry
    }

    $present = @($manifest | Where-Object { $_.ExistedBefore -and -not $_.Note }).Count
    $absent = @($manifest | Where-Object { -not $_.ExistedBefore }).Count
    Write-Log ((T 'Critical profile files recorded with SHA-256: ' 'Mühim profil dosyaları SHA-256 ile kaydedildi: ') + $present + (T ' present, ' ' mevcut, ') + $absent + (T ' absent.' ' yok.')) 'OK'
    return $manifest
}

function Test-NightlyCriticalFilesUnchanged {
    param($Manifest)

    $problems = @()
    $details = @()
    foreach ($entry in @($Manifest)) {
        $detail = [pscustomobject]@{
            Name           = $entry.Name
            Status         = 'absent'
            SizeBefore     = $entry.Size
            SizeAfter      = $null
            ModifiedBefore = $entry.LastWriteTime
            ModifiedAfter  = $null
            Reason         = $null
        }

        if (-not $entry.ExistedBefore) {
            if (Test-Path -LiteralPath $entry.SourcePath -PathType Leaf) {
                $detail.Status = 'appeared'
                try {
                    $info = Get-Item -LiteralPath $entry.SourcePath -ErrorAction Stop
                    $detail.SizeAfter = [long]$info.Length
                    $detail.ModifiedAfter = $info.LastWriteTime
                } catch { }
                $problems += ((T "Critical file '" "Mühim dosya '") + $entry.Name + (T "' did not exist before installation but exists now." "' kurulumdan önce yoktu ama şimdi var."))
            }
            $details += $detail
            continue
        }
        if ($entry.Note) {
            $detail.Status = 'unverified'
            $detail.Reason = [string]$entry.Note
            $problems += ((T "Critical file '" "Mühim dosya '") + $entry.Name + (T "' " "' ") + $entry.Note)
            $details += $detail
            continue
        }
        if (-not (Test-Path -LiteralPath $entry.SourcePath -PathType Leaf)) {
            $detail.Status = 'missing'
            $problems += ((T "Critical file '" "Mühim dosya '") + $entry.Name + (T "' existed before installation but is missing now." "' kurulumdan önce vardı ama şimdi yok."))
            $details += $detail
            continue
        }
        try {
            $info = Get-Item -LiteralPath $entry.SourcePath -ErrorAction Stop
            $detail.SizeAfter = [long]$info.Length
            $detail.ModifiedAfter = $info.LastWriteTime
            # Shared read: a running browser may hold the file open, and even
            # then the hash is evidence of what is on disk right now.
            $currentHash = Get-NightlyBackupFileHash -Path $entry.SourcePath
        } catch {
            # Windows PowerShell 5.1 wraps .NET method failures; the inner I/O
            # reason is what the log should show, as in the backup copy.
            $failure = $_.Exception
            while ($failure -and ($failure -is [System.Management.Automation.MethodInvocationException]) -and $failure.InnerException) {
                $failure = $failure.InnerException
            }
            $detail.Status = 'unreadable'
            $detail.Reason = if ($failure -and $failure.Message) { [string]$failure.Message } else { [string]$failure }
            $problems += ((T "Critical file '" "Mühim dosya '") + $entry.Name + (T "' could not be verified: " "' doğrulanamadı: ") + $detail.Reason)
            $details += $detail
            continue
        }
        if ([string]::Equals($currentHash, $entry.Sha256, [StringComparison]::OrdinalIgnoreCase)) {
            $detail.Status = 'unchanged'
        } else {
            $detail.Status = 'changed'
            $problems += ((T "Critical file '" "Mühim dosya '") + $entry.Name + (T "' changed during installation (SHA-256 mismatch)." "' kurulum sırasında değişti (SHA-256 uyuşmazlığı)."))
        }
        $details += $detail
    }

    return [pscustomobject]@{
        Verified = ($problems.Count -eq 0)
        Problems = $problems
        Entries  = $details
    }
}

function Remove-NightlyCriticalBackup {
    param([string]$Root)

    if ([string]::IsNullOrWhiteSpace($Root)) { return }
    if (-not (Test-Path -LiteralPath $Root)) { return }
    try {
        Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction Stop
        Write-Log ((T 'Critical profile files verified unchanged by SHA-256 after installation; the temporary copy was removed: ' 'Mühim profil dosyaları kurulumdan sonra SHA-256 ile değişmeden doğrulandı; geçici kopya kaldırıldı: ') + $Root) 'OK'
    } catch {
        Write-Log ((T 'The verified critical-file backup could not be removed: ' 'Doğrulanmış mühim dosya yedeği kaldırılamadı: ') + $_.Exception.Message) 'WARN'
    }
}

function Complete-NightlyPostInstallVerification {
    param(
        [string]$ExePath,
        $Manifest
    )

    if (-not $Manifest) { return }

    # The Brave installer starts the browser after a per-user install, and this
    # machine-wide install was observed launching it the same way (a root
    # brave.exe with --from-installer, parent setup.exe). A running browser
    # used to skip the comparison entirely, which left the temporary backup
    # unchecked on every real update. The comparison now always runs: the files
    # are read with a shared mode, and the summary shows what is proven
    # unchanged and what differs. This runs only after the installer process
    # has returned (Start-Process -Wait), so every value describes the
    # post-install state.
    $browserRunning = -not (Wait-NightlyProcessesExit -ExePath $ExePath -TimeoutSeconds 3)

    $criticalCheck = Test-NightlyCriticalFilesUnchanged -Manifest $Manifest

    $entries = @($criticalCheck.Entries | Where-Object { $null -ne $_ })
    $provenCount = @($entries | Where-Object { $_.Status -eq 'unchanged' -or $_.Status -eq 'absent' }).Count
    $totalCount = $entries.Count
    Write-Log (T ('Critical profile file summary ({0} of {1} proven unchanged):' -f $provenCount, $totalCount) ('Mühim profil dosyası özeti ({1} dosyadan {0} tanesi değişmedi olarak delillendirildi):' -f $provenCount, $totalCount)) 'STEP'

    foreach ($entry in $entries) {
        $beforeTime = if ($entry.ModifiedBefore) { ([datetime]$entry.ModifiedBefore).ToString($script:DisplayTimestampFormat) } else { '-' }
        $afterTime = if ($entry.ModifiedAfter) { ([datetime]$entry.ModifiedAfter).ToString($script:DisplayTimestampFormat) } else { '-' }
        $beforeSize = if ($null -ne $entry.SizeBefore) { [long]$entry.SizeBefore } else { 0 }
        $afterSize = if ($null -ne $entry.SizeAfter) { [long]$entry.SizeAfter } else { 0 }

        # Each fact is its own segment so the console can show what matches in
        # green and what differs in red or yellow; the log keeps the joined
        # plain text as one record.
        $level = 'INFO'
        $statusText = ''
        $statusColor = 'Green'
        $facts = @()
        switch ($entry.Status) {
            'unchanged' {
                $statusText = T 'unchanged' 'değişmedi'
                $facts += [pscustomobject]@{ Text = (T 'SHA-256 matches' 'SHA-256 eşleşiyor'); Color = 'Green' }
                $facts += [pscustomobject]@{ Text = (T ('{0:N0} bytes' -f $afterSize) ('{0:N0} bayt' -f $afterSize)); Color = 'Green' }
                $facts += [pscustomobject]@{ Text = (T ('modified {0}' -f $afterTime) ('değişiklik {0}' -f $afterTime)); Color = 'Green' }
            }
            'absent' {
                $statusText = T 'absent' 'yok'
                $statusColor = 'DarkGray'
            }
            'changed' {
                $level = 'WARN'
                $statusText = T 'CHANGED' 'DEĞİŞTİ'
                $statusColor = 'Red'
                $facts += [pscustomobject]@{ Text = (T 'SHA-256 differs' 'SHA-256 uyuşmuyor'); Color = 'Red' }
                if ($beforeSize -eq $afterSize) {
                    $facts += [pscustomobject]@{ Text = (T ('{0:N0} bytes (unchanged)' -f $afterSize) ('{0:N0} bayt (değişmedi)' -f $afterSize)); Color = 'Green' }
                } else {
                    $facts += [pscustomobject]@{ Text = (T ('{0:N0} -> {1:N0} bytes' -f $beforeSize, $afterSize) ('{0:N0} -> {1:N0} bayt' -f $beforeSize, $afterSize)); Color = 'Yellow' }
                }
                if ($beforeTime -eq $afterTime) {
                    $facts += [pscustomobject]@{ Text = (T ('modified {0} (unchanged)' -f $afterTime) ('değişiklik {0} (değişmedi)' -f $afterTime)); Color = 'Green' }
                } else {
                    $facts += [pscustomobject]@{ Text = (T ('modified {0} -> {1}' -f $beforeTime, $afterTime) ('değişiklik {0} -> {1}' -f $beforeTime, $afterTime)); Color = 'Yellow' }
                }
            }
            'missing' {
                $level = 'WARN'
                $statusText = T 'MISSING' 'YOK'
                $statusColor = 'Red'
                $facts += [pscustomobject]@{ Text = (T ('existed before ({0:N0} bytes, modified {1})' -f $beforeSize, $beforeTime) ('kurulumdan önce vardı ({0:N0} bayt, değişiklik {1})' -f $beforeSize, $beforeTime)); Color = 'Red' }
            }
            'appeared' {
                $level = 'WARN'
                $statusText = T 'APPEARED' 'BELİRDİ'
                $statusColor = 'Yellow'
                $facts += [pscustomobject]@{ Text = (T ('did not exist before | {0:N0} bytes | modified {1}' -f $afterSize, $afterTime) ('kurulumdan önce yoktu | {0:N0} bayt | değişiklik {1}' -f $afterSize, $afterTime)); Color = 'Yellow' }
            }
            'unreadable' {
                $level = 'WARN'
                $statusText = T 'UNREADABLE' 'OKUNAMADI'
                $statusColor = 'Red'
                $facts += [pscustomobject]@{ Text = (T ('reason: {0}' -f [string]$entry.Reason) ('neden: {0}' -f [string]$entry.Reason)); Color = 'Red' }
            }
            'unverified' {
                $level = 'WARN'
                $statusText = T 'NOT VERIFIED' 'DOĞRULANMADI'
                $statusColor = 'Yellow'
                $facts += [pscustomobject]@{ Text = (T ('reason: {0}' -f [string]$entry.Reason) ('neden: {0}' -f [string]$entry.Reason)); Color = 'Yellow' }
            }
            default {
                $level = 'WARN'
                $statusText = [string]$entry.Status
                $statusColor = 'Yellow'
            }
        }

        $segments = @(
            [pscustomobject]@{ Text = ('  {0}: ' -f $entry.Name); Color = $statusColor },
            [pscustomobject]@{ Text = $statusText; Color = $statusColor }
        )
        foreach ($fact in $facts) {
            $segments += [pscustomobject]@{ Text = ' | '; Color = 'DarkGray' }
            $segments += $fact
        }
        Write-Log ((@($segments | ForEach-Object { $_.Text }) -join '')) $level -Segments $segments
    }

    if ($criticalCheck.Verified) {
        if ($browserRunning) {
            # The browser can still rewrite a critical file after this
            # point-in-time proof, so the copy stays as a safety net while it
            # runs; the next run clears it.
            Write-Log (T 'Brave Nightly is running (the installer starts it); every recorded critical file still matched its SHA-256, size and timestamp. The temporary copy was kept while the browser runs.' 'Brave Nightly çalışıyor (yükleyici başlattı); kaydedilen her mühim dosya SHA-256, boyut ve zaman damgasıyla hâlâ eşleşiyor. Tarayıcı çalıştığı için geçici kopya tutuldu.') 'INFO'
            return
        }
        Remove-NightlyCriticalBackup -Root (Get-NightlyCriticalBackupRoot)
        return
    }

    if ($browserRunning) {
        Write-Log (T 'Brave Nightly is running after the install, which the installer starts by itself. A difference above may come from the installer or from the browser it started; the timestamps help tell them apart.' 'Kurulumdan sonra Brave Nightly çalışıyor; yükleyici tarayıcıyı kendisi başlatır. Yukarıdaki bir fark yükleyiciden de onun başlattığı tarayıcıdan da gelmiş olabilir; zaman damgaları ikisini ayırmaya yardımcı olur.') 'WARN'
    }
    Write-Log ((T 'The critical profile files could not be proven unchanged; the temporary backup was kept for manual comparison at: ' 'Mühim profil dosyalarının değişmediği delillendirilemedi; geçici yedek elle karşılaştırma için şu konumda tutuldu: ') + (Get-NightlyCriticalBackupRoot)) 'WARN'
}

function Resolve-BraveNightlyInstallation {
    $paths = @()
    $registryByPath = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)

    $entries = @(Get-BraveNightlyRegistryEntries)
    foreach ($entry in $entries) {
        $candidatePaths = @()
        if (-not [string]::IsNullOrWhiteSpace($entry.InstallLocation)) {
            $location = $entry.InstallLocation.Trim().Trim('"')
            $candidatePaths += (Join-Path $location $script:BraveExeRelativePath)
            $candidatePaths += (Join-Path $location $script:BraveExeName)
        }
        $icon = Get-ExecutableFromDisplayIcon -DisplayIcon $entry.DisplayIcon
        if ($icon) { $candidatePaths += $icon }

        foreach ($candidate in $candidatePaths) {
            if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
            $full = [IO.Path]::GetFullPath($candidate)
            if ($registryByPath.ContainsKey($full)) {
                $existing = $registryByPath[$full]
                if (-not [string]::Equals([string]$existing.DisplayVersion, [string]$entry.DisplayVersion, [StringComparison]::OrdinalIgnoreCase)) {
                    Stop-Nightly (T ("Conflicting registry versions for the same install path: {0} / {1}" -f $existing.DisplayVersion, $entry.DisplayVersion) ("Aynı kurulum yolu için çelişkili kayıt defteri sürümleri: {0} / {1}" -f $existing.DisplayVersion, $entry.DisplayVersion)) $script:ExitDetection
                }
            } else {
                $registryByPath[$full] = $entry
            }
            $paths += $full
        }
    }

    $standardPaths = @()
    $localAppData = Get-NightlyLocalAppData
    if ($localAppData) {
        $standardPaths += (Join-Path $localAppData ($script:BraveInstallFolder + '\' + $script:BraveExeRelativePath))
    }
    if ($env:ProgramFiles) {
        $standardPaths += (Join-Path $env:ProgramFiles ($script:BraveInstallFolder + '\' + $script:BraveExeRelativePath))
    }
    $programFilesX86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ($programFilesX86) {
        $standardPaths += (Join-Path $programFilesX86 ($script:BraveInstallFolder + '\' + $script:BraveExeRelativePath))
    }

    foreach ($candidate in $standardPaths) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $paths += [IO.Path]::GetFullPath($candidate)
        }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $installations = @()
    foreach ($path in $paths) {
        if (-not $seen.Add($path)) { continue }

        $registryName = ''
        $registryVersion = ''
        $registryPublisher = ''
        if ($registryByPath.ContainsKey($path)) {
            $registryName = [string]$registryByPath[$path].DisplayName
            $registryVersion = [string]$registryByPath[$path].DisplayVersion
            $registryPublisher = [string]$registryByPath[$path].Publisher
        }

        $installation = Read-BraveNightlyExecutable `
            -Path $path `
            -RegistryDisplayName $registryName `
            -RegistryVersion $registryVersion `
            -RegistryPublisher $registryPublisher
        if ($installation) { $installations += $installation }
    }

    if ($installations.Count -eq 0) {
        Stop-Nightly (T 'No installed Brave Nightly (Windows x64) was found. This tool only updates an existing Nightly installation.' 'Kurulu Brave Nightly (Windows x64) bulunamadı. Bu araç yalnızca mevcut bir Nightly kurulumunu günceller.') $script:ExitDetection
    }
    if ($installations.Count -gt 1) {
        $list = ($installations | ForEach-Object { $_.ExePath }) -join ' | '
        Stop-Nightly ((T 'Multiple Brave Nightly installations were found; the target is ambiguous: ' 'Birden fazla Brave Nightly kurulumu bulundu; hedef belirsiz: ') + $list) $script:ExitDetection
    }

    $installation = $installations[0]
    $profilePath = Get-BraveNightlyProfilePath -ExePath $installation.ExePath
    $profileExisted = $false
    if ($profilePath) {
        $profileExisted = Test-Path -LiteralPath $profilePath -PathType Container
    }
    $installation | Add-Member -MemberType NoteProperty -Name ProfilePath -Value $profilePath
    $installation | Add-Member -MemberType NoteProperty -Name ProfileExisted -Value $profileExisted
    return $installation
}

function Get-BraveNightlyProcesses {
    param([string]$ExePath)

    $installDir = Get-WindowsPathParent $ExePath
    $installPrefix = if ($installDir) { $installDir.TrimEnd('\') + '\' } else { $null }
    $found = @()

    try {
        $processes = @(Get-CimInstance -ClassName $script:ProcessClassName -Filter ("Name = '{0}' OR Name = '{1}'" -f $script:BraveExeName, $script:CrashpadExeName) -ErrorAction Stop)
        foreach ($process in $processes) {
            $path = [string]$process.ExecutablePath
            if ([string]::IsNullOrWhiteSpace($path)) {
                # A process that exited between the CIM snapshot and the path
                # read reports an empty path. It is no longer a target; only a
                # live process whose path cannot be read stays on the safe side.
                $processId = Get-NightlyProcessId -Process $process
                if ($processId -gt 0 -and -not (Get-Process -Id $processId -ErrorAction SilentlyContinue)) { continue }
                Write-Log (T 'The path of a Brave process could not be read; staying on the safe side and counting it as a target process.' 'Bir Brave sürecinin yolu okunamadı; güvenli tarafta kalınıp hedef süreç sayılıyor.') 'WARN'
                $found += $process
                continue
            }
            if (Test-SameWindowsPath -Left $path -Right $ExePath) {
                $found += $process
                continue
            }
            if ($installPrefix -and $path.StartsWith($installPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $found += $process
            }
        }
    } catch {
        foreach ($process in @(Get-Process -Name $script:BraveProcessName, $script:CrashpadProcessName -ErrorAction SilentlyContinue)) {
            $path = $null
            try { $path = [string]$process.Path } catch { $path = $null }
            if ([string]::IsNullOrWhiteSpace($path)) { continue }
            if (Test-SameWindowsPath -Left $path -Right $ExePath) {
                $found += $process
                continue
            }
            if ($installPrefix -and $path.StartsWith($installPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                $found += $process
            }
        }
    }
    return $found
}

function Test-BraveNightlyRunning {
    param([string]$ExePath)

    return (@(Get-BraveNightlyProcesses -ExePath $ExePath).Count -gt 0)
}

function Wait-NightlyProcessesExit {
    param(
        [string]$ExePath,
        [int]$TimeoutSeconds = 10
    )

    # Bounded wait: after a forced termination the remaining processes may
    # take a moment to disappear, so the caller gives them a deadline
    # instead of guessing.
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (-not (Test-BraveNightlyRunning -ExePath $ExePath)) { return $true }
        Start-Sleep -Milliseconds $script:BrowserProcessPollMilliseconds
    }
    return (-not (Test-BraveNightlyRunning -ExePath $ExePath))
}

function Assert-NightlyProcessesExited {
    param(
        [string]$ExePath,
        [int]$TimeoutSeconds = 10
    )

    if (-not (Wait-NightlyProcessesExit -ExePath $ExePath -TimeoutSeconds $TimeoutSeconds)) {
        Write-Log (T 'Brave Nightly processes are still running; the profile backup and the install require them to be closed.' 'Brave Nightly süreçleri hâlâ çalışıyor; profil yedeği ve kurulum için kapalı olması gerekir.') 'ERROR'
        return $false
    }
    return $true
}

function Get-NightlyProcessId {
    param($Process)

    if ($null -eq $Process) { return 0 }
    if ($Process.PSObject.Properties['ProcessId']) { return [int]$Process.ProcessId }
    if ($Process.PSObject.Properties['Id']) { return [int]$Process.Id }
    return 0
}

function Get-NightlyProcessTreeOrder {
    # Returns the given process ids with the browser root first. Windows
    # PowerShell 5.1 exposes only Process.Kill(); the entire-tree overload
    # needs .NET Core, so the tree is derived from Win32_Process.ParentProcessId
    # and the caller terminates the whole set in one batch.
    param(
        [object[]]$Processes,
        [int[]]$ProcessIds
    )

    $ids = @($ProcessIds)
    if ($ids.Count -le 1) { return $ids }

    $parentById = @{}
    foreach ($process in @($Processes)) {
        $processId = Get-NightlyProcessId -Process $process
        if ($processId -le 0) { continue }
        if (-not $process.PSObject.Properties['ParentProcessId']) { continue }
        $parentId = [int]$process.ParentProcessId
        if ($parentId -gt 0) { $parentById[$processId] = $parentId }
    }

    $ordered = @()
    foreach ($processId in $ids) {
        $parentId = 0
        if ($parentById.ContainsKey($processId)) { $parentId = $parentById[$processId] }
        if ($parentId -le 0 -or $ids -notcontains $parentId) { $ordered += $processId }
    }
    foreach ($processId in $ids) {
        if ($ordered -notcontains $processId) { $ordered += $processId }
    }
    return $ordered
}

function Test-NightlyCrashpadProcess {
    param($Process)

    # Crashpad is a helper, not the browser. Real Brave builds run crashpad
    # as a brave.exe child process whose command line carries
    # --type=crashpad-handler; the standalone brave_crashpad_handler.exe
    # name is the alternative shape.
    if ($null -eq $Process) { return $false }

    $commandLine = ''
    if ($Process.PSObject.Properties['CommandLine']) { $commandLine = [string]$Process.CommandLine }
    if ([regex]::IsMatch($commandLine, '(?i)' + [regex]::Escape($script:CrashpadTypeArgument))) { return $true }

    foreach ($propertyName in @('Name', 'ExecutablePath')) {
        if (-not $Process.PSObject.Properties[$propertyName]) { continue }
        $value = [string]$Process.$propertyName
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        $leaf = $value.Trim()
        $separator = [Math]::Max($leaf.LastIndexOf('\'), $leaf.LastIndexOf('/'))
        if ($separator -ge 0) { $leaf = $leaf.Substring($separator + 1) }
        if ([string]::Equals($leaf, $script:CrashpadExeName, [StringComparison]::OrdinalIgnoreCase) -or
            [string]::Equals($leaf, $script:CrashpadProcessName, [StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Test-NightlyBrowserRootProcess {
    param(
        $Process,
        [string]$ExePath
    )

    # Chromium helper processes carry --type=<kind> on their command line; the
    # browser root does not. When the command line is unavailable (the Get-Process
    # fallback has no CommandLine property), the process stays a root target so
    # the fallback keeps the old termination guarantee instead of dropping it.
    if ($null -eq $Process) { return $false }
    if (Test-NightlyCrashpadProcess -Process $Process) { return $false }

    $processPath = $null
    foreach ($propertyName in @('ExecutablePath', 'Path')) {
        if (-not $Process.PSObject.Properties[$propertyName]) { continue }
        $value = [string]$Process.$propertyName
        if (-not [string]::IsNullOrWhiteSpace($value)) { $processPath = $value; break }
    }
    if (-not [string]::IsNullOrWhiteSpace($processPath) -and -not [string]::IsNullOrWhiteSpace($ExePath)) {
        if (-not (Test-SameWindowsPath -Left $processPath -Right $ExePath)) { return $false }
    }

    $commandLine = ''
    if ($Process.PSObject.Properties['CommandLine']) { $commandLine = [string]$Process.CommandLine }
    if (-not [string]::IsNullOrWhiteSpace($commandLine)) {
        if ([regex]::IsMatch($commandLine, '(?i)(?:^|\s)--type(?:=|\s|$)')) { return $false }
    }
    return $true
}

function Get-NightlyBrowserRootIds {
    param(
        [object[]]$Processes,
        [int[]]$ProcessIds,
        [string]$ExePath
    )

    $byId = @{}
    foreach ($process in @($Processes)) {
        $knownId = Get-NightlyProcessId -Process $process
        if ($knownId -gt 0 -and -not $byId.ContainsKey($knownId)) { $byId[$knownId] = $process }
    }

    $roots = @()
    foreach ($processId in @($ProcessIds)) {
        if ($processId -le 0 -or $roots -contains $processId) { continue }
        if ($byId.ContainsKey($processId)) {
            if (Test-NightlyBrowserRootProcess -Process $byId[$processId] -ExePath $ExePath) { $roots += $processId }
        } else {
            # No metadata was found for this id; keep it on the safe side.
            $roots += $processId
        }
    }
    return $roots
}

function Stop-BraveNightlyProcesses {
    param(
        [string]$ExePath,
        [int]$GracefulTimeoutSeconds = $script:BrowserGracefulCloseSeconds,
        [int]$ForceTimeoutSeconds = 10
    )

    $targets = @(Get-BraveNightlyProcesses -ExePath $ExePath)
    if ($targets.Count -eq 0) {
        return [pscustomobject]@{ Stopped = $true; AlreadyStopped = $true; Forced = $false }
    }

    $processIds = @()
    foreach ($target in $targets) {
        $processId = Get-NightlyProcessId -Process $target
        if ($processId -gt 0 -and $processIds -notcontains $processId) { $processIds += $processId }
    }
    if ($processIds.Count -eq 0) {
        return [pscustomobject]@{ Stopped = $false; AlreadyStopped = $false; Forced = $false }
    }

    $rootIds = @(Get-NightlyBrowserRootIds -Processes $targets -ProcessIds $processIds -ExePath $ExePath)

    # Prefer an orderly close: CloseMainWindow sends the same close request as
    # the window's X button and lets the browser save its state. This is not a
    # forced kill. Only the browser root owns a window; helpers exit with it or
    # are handled by the force stage when only they remain.
    $closeRequests = 0
    foreach ($processId in $rootIds) {
        try {
            $process = Get-Process -Id $processId -ErrorAction Stop
            if ($null -ne $process -and $process.CloseMainWindow()) { $closeRequests++ }
        } catch {
            # The force stage below handles processes that cannot be asked.
        }
    }

    if ($closeRequests -gt 0) {
        $deadline = (Get-Date).AddSeconds($GracefulTimeoutSeconds)
        do {
            $remaining = @()
            foreach ($processId in $processIds) {
                if (Get-Process -Id $processId -ErrorAction SilentlyContinue) { $remaining += $processId }
            }
            if ($remaining.Count -eq 0) {
                return [pscustomobject]@{ Stopped = $true; AlreadyStopped = $false; Forced = $false }
            }
            if ((Get-Date) -ge $deadline) { break }
            Start-Sleep -Milliseconds $script:BrowserProcessPollMilliseconds
        } while ($true)
    } else {
        $remaining = @()
        foreach ($processId in $processIds) {
            if (Get-Process -Id $processId -ErrorAction SilentlyContinue) { $remaining += $processId }
        }
        if ($remaining.Count -eq 0) {
            return [pscustomobject]@{ Stopped = $true; AlreadyStopped = $false; Forced = $false }
        }
    }

    # When the browser root is still alive, terminate only the root: renderer
    # and utility children follow it down instead of being swept in the same
    # forced batch. When the root is already gone and only helpers remain (for
    # example a crashpad handler after a normal close), terminate those helpers
    # in one batch so no lingering process blocks the backup or install.
    $rootRemaining = @(Get-NightlyBrowserRootIds -Processes $targets -ProcessIds $remaining -ExePath $ExePath)
    if ($rootRemaining.Count -gt 0) {
        Write-Log (T 'Brave Nightly did not close through a normal window close; terminating the main browser process after the approved request.' 'Brave Nightly normal pencere kapatmasıyla kapanmadı; onaylanan istek sonrasında ana tarayıcı süreci sonlandırılıyor.') 'WARN'
        $forceIds = @($rootRemaining)
    } else {
        Write-Log (T 'Brave Nightly closed but helper processes remained; terminating the remaining Nightly helper processes after the approved request.' 'Brave Nightly kapandı ancak yardımcı süreçler kaldı; onaylanan istek sonrasında kalan Nightly yardımcı süreçleri sonlandırılıyor.') 'WARN'
        $forceIds = @($remaining)
    }

    # One call for the selected set, root first when present: the browser root
    # owns the window, so it goes down before any helper. A process that exits
    # between the liveness check above and this call is expected browser
    # shutdown, not a failure, so the error stream is discarded and the
    # verification loop below is the evidence.
    $orderedIds = @(Get-NightlyProcessTreeOrder -Processes $targets -ProcessIds $forceIds)
    Write-Log ((T 'Terminating the selected Nightly process(es) in one batch: ' 'Seçilen Nightly süreçleri tek seferde sonlandırılıyor: ') + $orderedIds.Count) 'INFO'
    Stop-Process -Id $orderedIds -Force -ErrorAction SilentlyContinue

    $forceDeadline = (Get-Date).AddSeconds($ForceTimeoutSeconds)
    do {
        $stillRunning = @(Get-BraveNightlyProcesses -ExePath $ExePath)
        if ($stillRunning.Count -eq 0) {
            return [pscustomobject]@{ Stopped = $true; AlreadyStopped = $false; Forced = $true }
        }
        if ((Get-Date) -ge $forceDeadline) { break }
        Start-Sleep -Milliseconds $script:BrowserProcessPollMilliseconds
    } while ($true)

    return [pscustomobject]@{ Stopped = $false; AlreadyStopped = $false; Forced = $true }
}

function Start-BraveNightly {
    param(
        [string]$ExePath,
        [string]$ProfilePath
    )

    if (Test-BraveNightlyRunning -ExePath $ExePath) {
        # The caller owns the narrative: it reports the reopened state once, so
        # this helper stays silent instead of printing a duplicate line.
        return $false
    }

    try {
        if ($ProfilePath) {
            # Start-Process joins an array with spaces, so one quoted argument
            # is the reliable form for a path that may contain spaces. A
            # trailing separator is trimmed first: a backslash right before
            # the closing quote escapes it for the Windows argument parser
            # (measured with CommandLineToArgvW), which would reopen the
            # browser on a mangled profile path.
            $quotedProfile = $ProfilePath.TrimEnd('\')
            $arguments = $script:UserDataDirSwitch + '"' + $quotedProfile + '"'
            $null = Start-Process -FilePath $ExePath -ArgumentList $arguments -ErrorAction Stop
        } else {
            $null = Start-Process -FilePath $ExePath -ErrorAction Stop
        }
        return $true
    } catch {
        Write-Log ((T 'Brave Nightly could not be reopened: ' 'Brave Nightly yeniden açılamadı: ') + $_.Exception.Message) 'WARN'
        return $false
    }
}

function Test-NightlyInteractiveSession {
    return [Environment]::UserInteractive
}

function Resolve-NightlyChoice {
    param([ConsoleKeyInfo]$Key)

    if ($Key.Key -eq [ConsoleKey]::Enter) { return $true }
    if ($Key.Key -eq [ConsoleKey]::Backspace) { return $false }

    $character = [char]::ToUpperInvariant($Key.KeyChar)
    if ($character -eq [char]'Y' -or $character -eq [char]'E') { return $true }
    if ($character -eq [char]'N' -or $character -eq [char]'H') { return $false }
    return $null
}

function Read-NightlyKey {
    return [Console]::ReadKey($true)
}

function Test-NightlyConsentAnswer {
    param([string]$Answer)

    if ([string]::IsNullOrWhiteSpace($Answer)) { return $false }
    $normalized = $Answer.Trim().ToUpperInvariant()
    return ($normalized -in @('E', 'EVET', 'Y', 'YES'))
}

function Clear-NightlyKeyBuffer {
    # Discard keystrokes typed ahead of the decision (held-key auto-repeat or
    # a word typed at the previous prompt) so the console buffer cannot be
    # mistaken for answers at the next prompt. Best effort: when input is
    # redirected there is no buffer to clear.
    try {
        while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) }
    } catch { }
}

function Read-NightlyChoice {
    param([string]$Prompt)

    if (-not (Test-NightlyInteractiveSession)) {
        Stop-Nightly (T 'No interactive session; user consent cannot be obtained.' 'Etkileşimli oturum yok; kullanıcı onayı alınamaz.') $script:ExitCancelled
    }

    # The prompt is printed once. An unrecognized key only earns the hint
    # line (once); reprinting the prompt for every stray keystroke (arrow
    # keys, held-key repeats, letters typed ahead of the previous prompt)
    # listed the same question again and again before one answer counted.
    Write-NightlyPrompt -Prompt $Prompt
    $hintShown = $false
    while ($true) {
        try {
            $key = Read-NightlyKey
        } catch {
            # Console input can be redirected or unavailable in host applications.
            # Fall back to a text answer; an empty line means Enter, which is Yes.
            Write-Host ''
            $answer = Read-Host
            if ([string]::IsNullOrEmpty($answer)) { return $true }
            return (Test-NightlyConsentAnswer -Answer $answer)
        }

        $decision = Resolve-NightlyChoice -Key $key
        if ($null -ne $decision) {
            Clear-NightlyKeyBuffer
            # The prompt is left open on the line, so the answer starts with
            # ': ' instead of running into the question text.
            if ($decision) {
                Write-Host (': ' + (T 'Yes' 'Evet')) -ForegroundColor Green
            } else {
                Write-Host (': ' + (T 'No' 'Hayır')) -ForegroundColor Yellow
            }
            return $decision
        }

        if (-not $hintShown) {
            Write-Host ''
            Write-Log (T 'Press Y or Enter for yes, N or Backspace for no.' 'Evet için E veya Enter, hayır için H veya Backspace tuşuna basın.') 'WARN'
            $hintShown = $true
        }
    }
}

function Read-NightlyYesNo {
    param([string]$Prompt)

    if ($script:NightlyAutoMode) {
        Write-NightlyPrompt -Prompt $Prompt
        Write-Host (': ' + (T 'Yes (Auto mode)' 'Evet (Otomatik kip)')) -ForegroundColor Green
        Write-Log ((T 'Auto mode accepted the default answer for: ' 'Otomatik kip varsayılan cevabı kabul etti: ') + $Prompt) 'INFO'
        return $true
    }
    return (Read-NightlyChoice -Prompt $Prompt)
}

function Read-NightlyCloseConsent {
    Write-Host ''
    Write-Log (T 'Brave Nightly is open or a related background process is running.' 'Brave Nightly açık veya ilgili arka plan işlemi çalışıyor.') 'WARN'
    Write-Log (T 'The updater needs it closed for the profile backup and installation.' 'Güncelleyici, profil yedeği ve kurulum için kapatılmasını gerektiriyor.') 'WARN'
    Write-Log (T 'Other Brave channels (Stable, Beta, Dev, Origin) are not touched.' 'Diğer Brave kanallarına (Stable, Beta, Dev, Origin) dokunulmaz.') 'WARN'
    return (Read-NightlyYesNo -Prompt (T `
        'May I close Brave Nightly for this update? [Y/N] (Enter=Yes, Backspace=No)' `
        'Brave Nightly bu güncelleme için kapatılsın mı? [E/H] (Enter=Evet, Backspace=Hayır)'))
}

function Read-NightlyConsent {
    return (Read-NightlyYesNo -Prompt (T `
        'Do you want to install this update now? [Y/N] (Enter=Yes, Backspace=No)' `
        'Bu güncellemeyi şimdi kurmak istiyor musunuz? [E/H] (Enter=Evet, Backspace=Hayır)'))
}

function Get-NightlyAutoModePreference {
    # $null: no saved choice (absent, empty, or unrecognized); otherwise the
    # saved Yes/No.
    $value = Get-ProjectConfigValue -Key $script:AutoModeConfigKey
    if ([string]::IsNullOrWhiteSpace($value)) { return $null }
    $normalized = $value.Trim().ToUpperInvariant()
    if ($normalized -in @('YES', 'Y', 'TRUE', '1', 'ON', 'ALWAYS')) { return $true }
    if ($normalized -in @('NO', 'N', 'FALSE', '0', 'OFF', 'NEVER')) { return $false }
    return $null
}

function Save-NightlyAutoModePreference {
    param([bool]$Enabled)

    $value = if ($Enabled) { 'Yes' } else { 'No' }
    # The setting covers this tool only, so the comment names it, and the
    # comment is written in the language configured right now.
    $comment = T `
        'Brave updater preference. Applies to: Brave-Internal-Nightly-Updater.' `
        'Brave güncelleyici tercihi. Uygulandığı betik: Brave-Internal-Nightly-Updater.'
    return (Set-ProjectConfigValue -Key $script:AutoModeConfigKey -Value $value -Comment $comment)
}

function Initialize-NightlyAutoModeStartup {
    # Resolves the saved preference at the start of a real update run so the
    # mode is visible before the first stage. It never asks or saves anything;
    # a noninteractive session is left to the consent gate, which cancels
    # before the preference is read or saved.
    param([switch]$CheckMode)

    $script:NightlyAutoMode = $false
    $script:NightlyAutoModeStartup = $false
    if ($CheckMode.IsPresent) { return $false }
    if (-not (Test-NightlyInteractiveSession)) { return $false }
    if ((Get-NightlyAutoModePreference) -ne $true) { return $false }
    $script:NightlyAutoMode = $true
    $script:NightlyAutoModeStartup = $true
    return $true
}

function Write-NightlyAutoModeAnnouncement {
    $configPath = Get-ProjectConfigPath
    Write-Log ((T 'Auto mode is enabled by the saved preference in ' 'Otomatik kip ') + $configPath + (T '; every later question in this run uses its default answer (Yes).' ' dosyasındaki kayıtlı tercihle etkin; bu koşudaki sonraki tüm sorular varsayılan cevabını (Evet) kullanır.')) 'INFO'
    Write-Log ((T 'To change it, set BraveAutoMode=No in ' 'Değiştirmek için ') + $configPath + (T '.' ' dosyasında BraveAutoMode=No yazın.')) 'INFO'
}

function Get-NightlyAutoModeTag {
    if ($script:NightlyAutoMode) { return ' ' + (T '(Auto mode)' '(Otomatik kip)') }
    return ''
}

function Read-NightlyAutoModeConsent {
    $startupResolved = $script:NightlyAutoModeStartup
    $script:NightlyAutoMode = $false
    $script:NightlyAutoModeStartup = $false
    if (-not (Test-NightlyInteractiveSession)) {
        Stop-Nightly (T 'No interactive session; Auto mode consent cannot be obtained.' 'Etkileşimli oturum yok; Otomatik kip onayı alınamaz.') $script:ExitCancelled
    }
    if ($startupResolved) {
        $script:NightlyAutoMode = $true
        return $true
    }
    Write-Host ''

    $preference = Get-NightlyAutoModePreference
    if ($preference -eq $true) {
        $script:NightlyAutoMode = $true
        Write-NightlyAutoModeAnnouncement
        return $true
    }

    if ($null -eq $preference) {
        Write-Log (T 'No saved Auto mode preference was found for this tool.' 'Bu araç için kayıtlı Otomatik kip tercihi bulunamadı.') 'INFO'
        $configPath = Get-ProjectConfigPath
        $persistent = Read-NightlyYesNo -Prompt ((T `
            'Should Auto mode always be used for this tool from now on? The answer is saved to ' `
            'Bundan sonra bu araç için her zaman Otomatik kip kullanılsın mı? Cevap ') + $configPath + (T `
            '. [Y/N] (Enter=Yes, Backspace=No)' `
            ' dosyasına kaydedilir. [E/H] (Enter=Evet, Backspace=Hayır)'))
        if (Save-NightlyAutoModePreference -Enabled $persistent) {
            Write-Log ((T 'The Auto mode preference was saved: ' 'Otomatik kip tercihi kaydedildi: ') + (Get-ProjectConfigPath)) 'OK'
        } else {
            Write-Log (T 'The Auto mode preference could not be saved; the answer applies to this run only.' 'Otomatik kip tercihi kaydedilemedi; cevap yalnızca bu koşu için geçerli.') 'WARN'
        }
        if ($persistent) {
            $script:NightlyAutoMode = $true
            return $true
        }
        # The permanent offer was just declined; the same thing is not asked
        # again as a one-off question in this run.
        return $false
    }

    Write-Log (T `
        'Auto mode answers every later question from this tool in this run with its default (Enter = Yes), including installing the update and closing Brave Nightly. In Auto mode the full profile backup is skipped and only the critical profile files are saved. Auto mode cannot answer a Windows administrator (UAC) prompt: if the installer shows one during installation, you must approve it yourself.' `
        'Otomatik kip bu aracın bu çalışmadaki sonraki tüm sorularını varsayılan cevabıyla (Enter = Evet) cevaplar; güncellemeyi kurma ve Brave Nightly uygulamasını kapatma dahil. Otomatik kipte tam profil yedeği atlanır ve yalnızca mühim profil dosyaları kaydedilir. Otomatik kip bir Windows yönetici (UAC) istemini cevaplayamaz: kurulum programı kurulum sırasında bir tane gösterirse onayı kendiniz vermelisiniz.') 'STEP'
    $enabled = Read-NightlyYesNo -Prompt (T `
        'Enable Auto mode for this run? [Y/N] (Enter=Yes, Backspace=No)' `
        'Bu çalışma için Otomatik kip etkinleştirilsin mi? [E/H] (Enter=Evet, Backspace=Hayır)')
    if ($enabled) {
        $script:NightlyAutoMode = $true
        Write-Log (T 'Auto mode enabled: every later question from this tool in this run uses the default answer (Yes).' 'Otomatik kip etkin: bu aracın bu çalışmadaki sonraki tüm soruları varsayılan cevabı (Evet) kullanır.') 'INFO'
        return $true
    }
    Write-Log (T 'Auto mode was declined; every later question is asked separately.' 'Otomatik kip reddedildi; sonraki tüm sorular ayrı ayrı sorulur.') 'INFO'
    return $false
}

function Read-NightlyBackupConsent {
    param([string]$BackupPath)

    Write-Host ''
    Write-Log (T 'A dated copy of your user profile can be saved before installation.' 'Kurulumdan önce kullanıcı profilinizin tarihli bir kopyası kaydedilebilir.') 'STEP'
    if ($script:NightlyAutoMode) {
        Write-Log (T 'Auto mode skips the full profile backup; the critical profile files are still saved.' 'Otomatik kip tam profil yedeğini atlar; mühim profil dosyaları yine de kaydedilir.') 'INFO'
        return $false
    }
    # A full backup reads every profile file in a short time. Behavior-
    # monitoring security software can mistake that bulk read for suspicious
    # activity and raise a false alarm; the backup only reads, never changes
    # or sends the files.
    Write-Log (T 'Note: a full backup reads every profile file in a short time. Security software that monitors program behavior may treat this bulk read as suspicious and show a false-positive warning. The backup only reads the files; it does not change them or send them anywhere.' 'Not: tam yedek, profil dosyalarının tamamını kısa sürede okur. Program davranışını izleyen güvenlik yazılımları bu toplu okumayı şüpheli bulup yanlış pozitif bir uyarı gösterebilir. Yedekleme yalnızca dosyaları okur; onları değiştirmez ve hiçbir yere göndermez.') 'INFO'
    return (Read-NightlyYesNo -Prompt (T `
        ('Create this backup at {0} before installation? [Y/N] (Enter=Yes, Backspace=No)' -f $BackupPath) `
        ('Kurulumdan önce bu yedeği {0} konumuna almak ister misiniz? [E/H] (Enter=Evet, Backspace=Hayır)' -f $BackupPath)))
}

function Read-NightlyContinueWithoutBackup {
    return (Read-NightlyYesNo -Prompt (T `
        'The backup could not be created. Do you want to continue without a backup? [Y/N] (Enter=Yes, Backspace=No)' `
        'Yedek alınamadı. Yedek olmadan devam etmek istiyor musunuz? [E/H] (Enter=Evet, Backspace=Hayır)'))
}


function Read-NightlyBackupRemovalConsent {
    param([string]$BackupPath)

    # The update already succeeded, so an unattended console must never turn a
    # finished update into a failure; the backup is simply kept.
    if (-not (Test-NightlyInteractiveSession)) {
        Write-Log (T 'No interactive session; the full backup was kept.' 'Etkileşimli oturum yok; tam yedek tutuldu.') 'INFO'
        return $false
    }

    Write-Host ''
    Write-Log (T 'The update is complete and the installed version was verified.' 'Güncelleme tamamlandı ve kurulu sürüm doğrulandı.') 'STEP'
    Write-Log (T ('The full profile backup from this run is still on disk: {0}' -f $BackupPath) ('Bu koşuda alınan tam profil yedeği hâlâ diskte: {0}' -f $BackupPath))
    Write-Log (T 'Deleting it is permanent: the pre-update profile copy cannot be restored afterwards.' 'Silme kalıcıdır: güncelleme öncesi profil kopyası sonrasında geri getirilemez.') 'WARN'
    return (Read-NightlyYesNo -Prompt (T `
        'Delete this full backup permanently? [Y/N] (Enter=Yes, Backspace=No)' `
        'Bu tam yedek kalıcı olarak silinsin mi? [E/H] (Enter=Evet, Backspace=Hayır)'))
}

function Get-NightlyInstallScope {
    param([string]$InstallDir)

    if ([string]::IsNullOrWhiteSpace($InstallDir)) { return (T 'Unknown' 'Bilinmiyor') }
    $programFiles = [Environment]::GetFolderPath('ProgramFiles')
    $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
    if ($programFiles -and $InstallDir.StartsWith($programFiles, [StringComparison]::OrdinalIgnoreCase)) {
        return (T 'Machine-wide (administrator approval may be required)' 'Makine genelinde (yönetici onayı gerekebilir)')
    }
    if ($programFilesX86 -and $InstallDir.StartsWith($programFilesX86, [StringComparison]::OrdinalIgnoreCase)) {
        return (T 'Machine-wide (administrator approval may be required)' 'Makine genelinde (yönetici onayı gerekebilir)')
    }
    return (T 'Per-user' 'Kullanıcıya özel')
}

function Show-NightlyPlan {
    param(
        $Installed,
        [string]$Available,
        $Asset,
        $HashInfo,
        $Signature,
        [switch]$CheckMode
    )

    Write-Host ''
    Write-Log ((T 'Installed version : ' 'Kurulu sürüm      : ') + $Installed.Version)
    Write-Log ((T 'Target version    : ' 'Hedef sürüm       : ') + $Available)
    Write-Log ((T 'Install location  : ' 'Kurulum konumu    : ') + $Installed.InstallDir)
    Write-Log ((T 'Install scope     : ' 'Kurulum kapsamı   : ') + (Get-NightlyInstallScope -InstallDir $Installed.InstallDir))
    Write-Log ((T 'Profile location  : ' 'Profil konumu     : ') + $Installed.ProfilePath)
    Write-Log ((T 'Package size      : ' 'Paket boyutu      : ') + (T ('{0:N0} bytes' -f [long]$Asset.size) ('{0:N0} bayt' -f [long]$Asset.size)))
    Write-Log (T 'Installer type    : Full interactive; silent packages are rejected' 'Paket türü        : Tam etkileşimli; sessiz paketler reddedilir')

    if ($CheckMode) {
        if ($HashInfo -and $HashInfo.ApiHash) {
            Write-Log ((T 'SHA-256 (API)     : ' 'SHA-256 (API)     : ') + $HashInfo.ApiHash)
        } else {
            Write-Log (T 'SHA-256 (API)     : not found' 'SHA-256 (API)     : bulunamadı')
        }
        Write-Log (T 'SHA-256           : no download in check mode' 'SHA-256           : kontrol modunda indirme yapılmadı')
        Write-Log (T 'Authenticode      : no download in check mode' 'Authenticode      : kontrol modunda indirme yapılmadı')
    } else {
        Write-Log ((T 'SHA-256           : VERIFIED (' 'SHA-256           : DOĞRULANDI (') + $HashInfo.Hash + ')')
        Write-Log ((T 'Authenticode      : VERIFIED (' 'Authenticode      : DOĞRULANDI (') + $Signature.Thumbprint + ')')
    }

    Write-Log (T 'User data         : This tool does not write to the profile folder; the installer updates program files, and the profile folder is checked after installation.' 'Kullanıcı verileri: Bu araç profil klasörüne yazmaz; kurulum program dosyalarını günceller ve profil klasörünün varlığı kurulum sonrası denetlenir.')
    Write-Log (T 'Omaha             : Automatic update records are not modified. Internal Nightly is not pinned to a permanent channel; a newer Public Nightly can be installed through Omaha.' 'Omaha             : Otomatik güncelleme kayıtları değiştirilmez. Internal Nightly kalıcı bir kanala sabitlenmez; daha yeni bir Public Nightly Omaha üzerinden kurulabilir.')
}

function Wait-NightlyInstalledVersion {
    param(
        [string]$TargetVersion,
        [int]$TimeoutSeconds = 90
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        try {
            $current = Resolve-BraveNightlyInstallation
            if ((Compare-NightlyVersion -Left $current.Version -Right $TargetVersion) -eq 0) {
                return $current
            }
        } catch {
            # Transient detection errors are ignored until the installation completes.
        }

        if ((Get-Date) -ge $deadline) { break }
        Start-Sleep -Seconds 2
    } while ($true)

    return $null
}

function Install-NightlyPackage {
    param(
        [string]$InstallerPath,
        $Installed,
        [string]$TargetVersion
    )

    Write-Log ((T 'Installing: ' 'Kurulum başlatılıyor: ') + $InstallerPath) 'STEP'
    Write-Log (T 'The installer is a full interactive package; no silent parameters are used.' 'Kurulum programı etkileşimli tam pakettir; sessiz parametre kullanılmaz.') 'DEBUG'
    Write-Log (T 'This script does not request administrator rights itself; Windows may prompt if the installer requires it.' 'Bu betik kendiliğinden yönetici yetkisi istemez; yükleyici gerekirse Windows onayı gösterebilir.') 'INFO'

    $profileBefore = $null
    if ($Installed.ProfileExisted -and $Installed.ProfilePath) {
        try {
            $profileBefore = Measure-NightlyTree -Path $Installed.ProfilePath
        } catch {
            Write-Log ((T 'Pre-install profile measurement failed: ' 'Kurulum öncesi profil ölçümü alınamadı: ') + $_.Exception.Message) 'DEBUG'
        }
    }

    try {
        $process = Start-Process `
            -FilePath $InstallerPath `
            -WorkingDirectory $script:CacheRoot `
            -PassThru `
            -Wait `
            -ErrorAction Stop
    } catch {
        Stop-Nightly (T ("The installer could not be started: " + $_.Exception.Message) ("Kurulum programı başlatılamadı: " + $_.Exception.Message)) $script:ExitInstall
    }

    if ($null -eq $process) {
        Stop-Nightly (T 'The installation process could not be started.' 'Kurulum süreci başlatılamadı.') $script:ExitInstall
    }

    $installerExitCode = [int]$process.ExitCode
    Write-Log ((T 'Installer exit code: ' 'Kurulum çıkış kodu: ') + $installerExitCode) 'INFO'

    $after = Wait-NightlyInstalledVersion -TargetVersion $TargetVersion -TimeoutSeconds 90
    if ($null -eq $after) {
        Stop-Nightly ((T 'The target version could not be verified after installation. Expected: ' 'Kurulum sonrası hedef sürüm doğrulanamadı. Beklenen: ') + $TargetVersion) $script:ExitPostInstall
    }

    if (-not (Test-SameWindowsPath -Left $after.InstallDir -Right $Installed.InstallDir)) {
        Stop-Nightly (T ('Installation path changed. Before: {0}; after: {1}' -f $Installed.InstallDir, $after.InstallDir) ('Kurulum yolu değişti. Önce: {0}; sonra: {1}' -f $Installed.InstallDir, $after.InstallDir)) $script:ExitPostInstall
    }

    if ($after.Architecture -ne $script:RequiredArchitecture) {
        Stop-Nightly ((T 'Post-install architecture is not x64: ' 'Kurulum sonrası mimari x64 değil: ') + $after.Architecture) $script:ExitPostInstall
    }

    if ($Installed.ProfilePath) {
        if (-not (Test-Path -LiteralPath $Installed.ProfilePath -PathType Container)) {
            if ($Installed.ProfileExisted) {
                Stop-Nightly (T 'The user profile folder was not found after installation.' 'Kullanıcı profil klasörü kurulum sonrası bulunamadı.') $script:ExitPostInstall
            }
            Write-Log ((T 'The profile folder did not exist before installation and was not created: ' 'Kurulum öncesi profil klasörü yoktu; oluşturulmadı: ') + $Installed.ProfilePath) 'WARN'
        } else {
            Write-Log ((T 'The user profile folder still exists: ' 'Kullanıcı profil klasörü hâlâ mevcut: ') + $Installed.ProfilePath) 'OK'
            if ($profileBefore) {
                try {
                    $profileAfter = Measure-NightlyTree -Path $Installed.ProfilePath
                    if ($profileBefore.FileCount -ne $profileAfter.FileCount -or $profileBefore.TotalBytes -ne $profileAfter.TotalBytes) {
                        Write-Log (T `
                            ('Profile file count or size changed. Before: {0} files / {1} bytes; after: {2} files / {3} bytes. Content immutability could not be verified.' -f `
                                $profileBefore.FileCount, $profileBefore.TotalBytes, $profileAfter.FileCount, $profileAfter.TotalBytes) `
                            ('Profil dosya sayısı veya boyutu değişti. Önce: {0} dosya / {1} bayt; sonra: {2} dosya / {3} bayt. İçerik değişmezliği doğrulanamadı.' -f `
                                $profileBefore.FileCount, $profileBefore.TotalBytes, $profileAfter.FileCount, $profileAfter.TotalBytes)) 'WARN'
                    } else {
                        Write-Log (T 'Profile file count and size did not change.' 'Profil dosya sayısı ve boyutu değişmedi.') 'OK'
                    }
                } catch {
                    Write-Log ((T 'Post-install profile measurement failed: ' 'Kurulum sonrası profil ölçümü alınamadı: ') + $_.Exception.Message) 'WARN'
                }
            }
            Write-Log (T 'The immutability of the profile content cannot be fully proven; this tool did not write to the profile folder.' 'Profil içeriğinin değişmezliği tam olarak delillendirilemez; bu araç profil klasörüne yazmadı.') 'INFO'
        }
    }

    Write-Log ((T 'Post-install version verified: ' 'Kurulum sonrası sürüm doğrulandı: ') + $after.Version) 'OK'
    if ($installerExitCode -ne 0) {
        Write-Log (T 'The installer reported a non-zero exit code, but the target version is installed. The result rests on version verification.' 'Kurulum sıfır dışı çıkış kodu bildirdi, ancak hedef sürüm kurulu. Sonuç sürüm doğrulamasına dayanır.') 'WARN'
    }

    return [pscustomobject]@{
        InstallerExitCode = $installerExitCode
        Installed         = $after
    }
}

function Invoke-BraveInternalNightlyUpdate {
    param([switch]$CheckMode)

    $startupAutoMode = Initialize-NightlyAutoModeStartup -CheckMode:$CheckMode
    Write-Log '========================================'
    Write-Log (T 'Brave Internal Nightly Updater' 'Brave Internal Nightly Güncelleyici')
    Write-Log '========================================'
    Write-Log ((T 'Mode: ' 'Mod: ') + $(if ($CheckMode) { (T 'Check (no download or install)' 'Kontrol (indirme ve kurulum yok)') } elseif ($script:NightlyAutoMode) { (T 'Update (Auto mode)' 'Güncelleme (Otomatik kip)') } else { (T 'Update' 'Güncelleme') }))
    if ($startupAutoMode) {
        Write-NightlyAutoModeAnnouncement
    }

    try {
        Write-Log ((T '[1/5] Checking the installed Brave Nightly...' '[1/5] Kurulu Brave Nightly denetleniyor...') + (Get-NightlyAutoModeTag)) 'STEP'
        $installed = Resolve-BraveNightlyInstallation
        Write-Log ((T 'Installed version: ' 'Kurulu sürüm: ') + $installed.Version) 'OK'
        Write-Log ((T 'Install path: ' 'Kurulum yolu: ') + $installed.ExePath)
        Write-Log ((T 'Profile path: ' 'Profil yolu: ') + $installed.ProfilePath)

        $braveWasRunningAtStart = Test-BraveNightlyRunning -ExePath $installed.ExePath
        if ($braveWasRunningAtStart) {
            if ($script:NightlyAutoMode) {
                Write-Log (T 'Brave Nightly is running; Auto mode will close it for this update and reopen it afterwards.' 'Brave Nightly çalışıyor; Otomatik kip bu güncelleme için kapatacak ve sonrasında yeniden açacak.') 'INFO'
            } else {
                Write-Log (T 'Brave Nightly is running; the close prompt will ask before closing it, and it will be reopened afterwards.' 'Brave Nightly çalışıyor; kapatmadan önce kapatma istemi sorulacak ve sonrasında yeniden açılacak.') 'INFO'
            }
        }

        Write-Log ((T '[2/5] Checking the Internal version...' '[2/5] Internal sürümü kontrol ediliyor...') + (Get-NightlyAutoModeTag)) 'STEP'
        $available = Get-InternalNightlyVersion
        Write-Log ((T 'Internal version: ' 'Internal sürüm: ') + $available) 'OK'

        $action = Get-NightlyAction -Installed $installed.Version -Available $available
        if ($action -eq 'Unknown') {
            Stop-Nightly (T 'Version comparison could not be performed.' 'Sürüm karşılaştırması yapılamadı.') $script:ExitNetwork
        }
        if ($action -eq 'Current') {
            Write-Log ((T 'Installed Brave Nightly is current: ' 'Kurulu Brave Nightly güncel: ') + $installed.Version) 'OK'
            return $script:ExitSuccess
        }
        if ($action -eq 'Rollback') {
            Write-Log (T ('Target version ({0}) is older than the installed version ({1}). The rollback path was blocked; nothing was installed.' -f $available, $installed.Version) ('Hedef sürüm ({0}) kurulu sürümden ({1}) eski. Geri alma girişi engellendi; hiçbir kurulum yapılmadı.' -f $available, $installed.Version)) 'ERROR'
            return $script:ExitRollback
        }

        Write-Log ((T '[3/5] Verifying the GitHub release and installer...' '[3/5] GitHub sürüm ve kurulum paketi doğrulanıyor...') + (Get-NightlyAutoModeTag)) 'STEP'
        $release = Get-NightlyRelease -Version $available
        $asset = Select-NightlyInstallerAsset -Release $release -Version $available -AssetName $script:AssetName
        Write-Log ((T 'GitHub release verified: ' 'GitHub sürümü doğrulandı: ') + $release.tag_name) 'OK'
        $sizeText = '{0:N0}' -f [long]$asset.size
        Write-Log ((T 'Installer: ' 'Kurulum paketi: ') + $asset.name + ' (' + $sizeText + (T ' bytes)' ' bayt)'))
        Write-Log (T 'Installer type: full interactive package; silent installers are rejected and never run.' 'Kurulum paketi türü: tam etkileşimli paket; sessiz (silent) kurulumlar reddedilir ve asla çalıştırılmaz.') 'OK'

        $apiHash = Get-Sha256FromDigest -Digest ([string]$asset.digest)
        $hashInfo = [pscustomobject]@{
            Hash           = $apiHash
            ApiHash        = $apiHash
            SidecarHash    = $null
            SidecarPresent = $false
        }

        if ($CheckMode) {
            Show-NightlyPlan -Installed $installed -Available $available -Asset $asset -HashInfo $hashInfo -CheckMode
            Write-Log (T 'Check completed; no package was downloaded and no installation was started.' 'Kontrol tamamlandı; hiçbir paket indirilmedi ve kurulum başlatılmadı.') 'OK'
            return $script:ExitSuccess
        }

        $null = Read-NightlyAutoModeConsent

        Write-Log ((T '[4/5] Downloading and verifying the package...' '[4/5] Paket indiriliyor ve doğrulanıyor...') + (Get-NightlyAutoModeTag)) 'STEP'
        $hashInfo = Get-NightlyExpectedHash -Release $release -Asset $asset -Version $available
        Write-Log ((T 'SHA-256 source verified: ' 'SHA-256 kaynağı doğrulandı: ') + $hashInfo.Hash) 'OK'
        if ($hashInfo.SidecarPresent) {
            Write-Log (T 'The GitHub API digest was compared with the .sha256 sidecar.' 'GitHub API digest değeri ile .sha256 yan dosyası karşılaştırıldı.') 'OK'
        }

        $thumbprints = Get-BraveThumbprints
        Write-Log ((T 'Brave signature thumbprint count: ' 'Brave imza parmak izi sayısı: ') + $thumbprints.Count) 'OK'

        $installerPath = Get-NightlyInstaller -Asset $asset -Version $available -Sha256 $hashInfo.Hash -Thumbprints $thumbprints
        $verifiedSignature = Get-BraveSignatureEvidence -Path $installerPath -Thumbprints $thumbprints
        if (-not $verifiedSignature.Valid) {
            Stop-Nightly ((T 'Final signature check failed: ' 'Son imza kontrolü başarısız: ') + $verifiedSignature.Message) $script:ExitIntegrity
        }

        Show-NightlyPlan -Installed $installed -Available $available -Asset $asset -HashInfo $hashInfo -Signature $verifiedSignature

        Write-Log ((T '[5/5] Confirming the installation...' '[5/5] Kurulum onayı alınıyor...') + (Get-NightlyAutoModeTag)) 'STEP'

        if (-not (Read-NightlyConsent)) {
            Write-Log (T 'The user cancelled the operation; nothing was installed. The verified package was kept in the cache.' 'Kullanıcı işlemi iptal etti; hiçbir kurulum yapılmadı. Doğrulanmış paket önbellekte tutuldu.') 'WARN'
            return $script:ExitCancelled
        }

        $braveWasTerminated = $false
        $criticalManifest = $null
        $fullBackupDestination = $null
        try {
            if (Test-BraveNightlyRunning -ExePath $installed.ExePath) {
                Write-Log (T 'Brave Nightly is open; it must be closed for the profile backup and installation.' 'Brave Nightly açık; profil yedeği ve kurulum için kapatılması gerekiyor.') 'WARN'
                if (-not (Read-NightlyCloseConsent)) {
                    Write-Log (T 'The user declined to close Brave Nightly; nothing was installed and no process was terminated.' 'Kullanıcı Brave Nightly uygulamasını kapatmayı reddetti; hiçbir kurulum yapılmadı ve hiçbir süreç sonlandırılmadı.') 'WARN'
                    return $script:ExitCancelled
                }

                Write-Log (T 'Closing Brave Nightly...' 'Brave Nightly kapatılıyor...') 'STEP'
                $closeResult = Stop-BraveNightlyProcesses -ExePath $installed.ExePath
                if (-not $closeResult.Stopped) {
                    Write-Log (T 'Brave Nightly could not be closed; installation was cancelled.' 'Brave Nightly kapatılamadı; kurulum iptal edildi.') 'ERROR'
                    return $script:ExitCancelled
                }
                # The finally block reopens the browser only when this run
                # closed it, so the flag records a completed termination rather
                # than the mere fact that the browser was open at the start.
                $braveWasTerminated = $true
            }

            # The profile backup and the install assume that no Nightly
            # process is running.
            if (-not (Assert-NightlyProcessesExited -ExePath $installed.ExePath)) {
                return $script:ExitCancelled
            }
            if ($braveWasTerminated) {
                if ($script:NightlyAutoMode) {
                    Write-Log (T 'Brave Nightly was closed; Auto mode accepted the close prompt for this run.' 'Brave Nightly kapatıldı; Otomatik kip bu çalışma için kapatma istemini kabul etti.') 'OK'
                } else {
                    Write-Log (T 'Brave Nightly was closed with the user approval for this run.' 'Brave Nightly bu çalışma için kullanıcı onayıyla kapatıldı.') 'OK'
                }
            }

            if ($installed.ProfileExisted) {
                Write-Log (T 'Brave Nightly must be closed for the profile backup; the backup only reads data.' 'Profil yedeği için Brave Nightly kapalı olmalıdır; yedekleme yalnızca okuma yapar.') 'INFO'
                $backupPath = Get-BraveNightlyBackupPath -ProfilePath $installed.ProfilePath -Timestamp (Get-Date)
                if (-not $backupPath) {
                    Write-Log (T 'A destination path for the profile backup could not be created.' 'Profil yedeği için hedef yol oluşturulamadı.') 'ERROR'
                    if (-not (Read-NightlyContinueWithoutBackup)) {
                        Write-Log (T 'The user refused to continue without a backup; nothing was installed.' 'Kullanıcı yedeksiz devam etmeyi reddetti; kurulum yapılmadı.') 'WARN'
                        return $script:ExitCancelled
                    }
                } elseif (Read-NightlyBackupConsent -BackupPath $backupPath) {
                    Write-Log ((T 'Backing up the profile to: ' 'Profil yedeği alınıyor: ') + $backupPath) 'STEP'
                    Write-Log (T 'This can take a few minutes depending on the profile size.' 'Bu işlem profil boyutuna göre birkaç dakika sürebilir.') 'INFO'
                    $backup = Copy-BraveNightlyProfileBackup -ProfilePath $installed.ProfilePath -Destination $backupPath
                    if ($backup.Created) {
                        if ($backup.Partial) {
                            Write-Log $backup.Message 'WARN'
                            Write-Log ((T 'Partial backup location: ' 'Kısmi yedek konumu: ') + $backup.Destination) 'WARN'
                            if ($backup.SkippedReport) {
                                Write-Log ((T 'Skipped files are listed in: ' 'Atlanan dosyalar şurada listelendi: ') + $backup.SkippedReport) 'WARN'
                            }
                            $skippedItems = @($backup.Skipped)
                            foreach ($skippedItem in @($skippedItems | Select-Object -First 3)) {
                                Write-Log ((T 'Skipped file: ' 'Atlanan dosya: ') + $skippedItem.RelativePath + ': ' + $skippedItem.Reason) 'WARN'
                            }
                            if ($skippedItems.Count -gt 3) {
                                Write-Log (T ("{0} more skipped file(s); the complete list is in the report file." -f ($skippedItems.Count - 3)) ("{0} dosya daha atlandı; tam liste rapor dosyasında." -f ($skippedItems.Count - 3))) 'WARN'
                            }
                        } else {
                            Write-Log $backup.Message 'OK'
                            Write-Log ((T 'Backup location: ' 'Yedek konumu: ') + $backup.Destination) 'OK'
                            $fullBackupDestination = $backup.Destination
                            Remove-OldNightlyBackups -BackupRoot (Split-Path -Parent $backup.Destination) -CurrentDestination $backup.Destination
                        }
                    } else {
                        Write-Log ((T 'The profile backup could not be created: ' 'Profil yedeği alınamadı: ') + $backup.Message) 'ERROR'
                        if (-not (Read-NightlyContinueWithoutBackup)) {
                            Write-Log (T 'The user refused to continue without a backup; nothing was installed.' 'Kullanıcı yedeksiz devam etmeyi reddetti; kurulum yapılmadı.') 'WARN'
                            return $script:ExitCancelled
                        }
                    }
                } else {
                    # Auto mode already logged its skip inside the consent
                    # function; only a real user answer is reported here.
                    if (-not $script:NightlyAutoMode) {
                        Write-Log (T 'The user declined the profile backup.' 'Kullanıcı profil yedeği almadı.') 'INFO'
                    }
                }
                $criticalManifest = Copy-NightlyCriticalFiles -ProfilePath $installed.ProfilePath
            } else {
                Write-Log (T 'The profile folder does not exist yet; there is no user data to back up.' 'Profil klasörü henüz yok; yedeklenecek kullanıcı verisi bulunmuyor.') 'INFO'
            }

            if (Test-BraveNightlyRunning -ExePath $installed.ExePath) {
                Write-Log (T 'Brave Nightly was reopened before installation. Installation was cancelled; the verified package was kept in the cache.' 'Kurulumdan önce Brave Nightly yeniden açıldı. Kurulum iptal edildi; doğrulanmış paket önbellekte tutuldu.') 'WARN'
                return $script:ExitCancelled
            }

            $result = Install-NightlyPackage -InstallerPath $installerPath -Installed $installed -TargetVersion $available
            Write-Log ((T 'Update completed: ' 'Güncelleme tamamlandı: ') + $result.Installed.Version) 'OK'
            Write-Log (T 'Omaha records were not modified.' 'Omaha kayıtları değiştirilmedi.') 'INFO'
            Write-Log (T 'Checking post-install browser state and critical profile files.' 'Kurulum sonrası tarayıcı durumu ve mühim profil dosyaları denetleniyor.') 'STEP'
            # A browser that the installer started leaves the profile files open,
            # so the check reports what it can prove instead of cancelling a
            # successful update; see Complete-NightlyPostInstallVerification.
            Complete-NightlyPostInstallVerification -ExePath $installed.ExePath -Manifest $criticalManifest
            Clear-NightlyCache

            if ($fullBackupDestination) {
                Write-Log (T 'The update is complete; the full backup can be deleted permanently.' 'Güncelleme tamamlandı; tam yedek kalıcı olarak silinebilir.') 'STEP'
                if (Read-NightlyBackupRemovalConsent -BackupPath $fullBackupDestination) {
                    $removal = Remove-NightlyFullBackup -Destination $fullBackupDestination
                    if ($removal.Removed) {
                        Write-Log ((T 'The full backup was deleted permanently: ' 'Tam yedek kalıcı olarak silindi: ') + $fullBackupDestination) 'OK'
                    } else {
                        Write-Log ((T 'The full backup was kept because it could not be deleted: ' 'Tam yedek silinemediği için tutuldu: ') + $removal.Message) 'WARN'
                    }
                } else {
                    Write-Log ((T 'The full backup was kept: ' 'Tam yedek tutuldu: ') + $fullBackupDestination) 'INFO'
                }
            }

            return $script:ExitSuccess
        } finally {
            if ($braveWasRunningAtStart -and $braveWasTerminated) {
                Write-Log (T 'Restoring the browser state: Brave Nightly was open when this run started.' 'Tarayıcı durumu geri yükleniyor: Brave Nightly bu çalışma başladığında açıktı.') 'INFO'
                if (Start-BraveNightly -ExePath $installed.ExePath -ProfilePath $installed.ProfilePath) {
                    Write-Log (T 'Brave Nightly was reopened after the update.' 'Brave Nightly güncellemeden sonra yeniden açıldı.') 'OK'
                } elseif (Test-BraveNightlyRunning -ExePath $installed.ExePath) {
                    Write-Log (T 'Brave Nightly was already running again, so no second instance was started.' 'Brave Nightly yeniden çalışıyordu; ikinci bir örnek başlatılmadı.') 'INFO'
                } else {
                    Write-Log (T 'Brave Nightly was not reopened; start it manually if needed.' 'Brave Nightly yeniden açılmadı; gerekirse elle başlatın.') 'WARN'
                }
            }
        }
    } catch {
        $exitCode = $script:ExitEnvironment
        if ($_.Exception.Data.Contains('NightlyExitCode')) {
            $exitCode = [int]$_.Exception.Data['NightlyExitCode']
        }
        Write-Log ((T 'Operation failed: ' 'İşlem başarısız: ') + $_.Exception.Message) 'ERROR'
        return $exitCode
    } finally {
        $elapsed = (Get-Date) - $script:StartedAt
        Write-Log (T ('Total time: {0:N1} seconds' -f $elapsed.TotalSeconds) ('Toplam süre: {0:N1} saniye' -f $elapsed.TotalSeconds))
        if ($script:LogFile) {
            Write-Log ((T 'Log: ' 'Günlük: ') + $script:LogFile)
        }
    }
}

Initialize-NightlyLog -RequestedLogPath $LogPath
$exitCode = Invoke-BraveInternalNightlyUpdate -CheckMode:$Check

if ($script:LogWriteFailed -and $exitCode -eq 0) {
    $exitCode = $script:ExitEnvironment
    Write-NightlyConsoleLine -Prefix '[WARN] ' -Message (T 'The operation completed, but the log was written incompletely.' 'İşlem tamamlandı ancak günlük eksik yazıldı.') -ForegroundColor Yellow
}

# A launcher passes its own -LogPath and owns that folder's retention; a direct
# run created this log folder itself, so it keeps it bounded here.
if ($script:OwnLogDirectory) {
    try {
        & (Join-Path $PSScriptRoot 'Invoke-LogRetention.ps1') -LogDir $script:OwnLogDirectory
    } catch {
        Write-NightlyConsoleLine -Prefix '[WARN] ' -Message (T "Log retention failed: $($_.Exception.Message)" "Günlük saklama başarısız: $($_.Exception.Message)") -ForegroundColor Yellow
    }
}

exit $exitCode

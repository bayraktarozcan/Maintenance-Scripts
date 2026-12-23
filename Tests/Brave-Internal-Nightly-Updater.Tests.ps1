# Pester 5 tests for Tools/Brave-Internal-Nightly-Updater.ps1.
# Static contract plus unit tests with mocked network, registry, signature and
# process data. Never executes the engine end to end, never touches a live
# Brave installation, never launches the installer, and never makes a network
# request.

BeforeAll {
    $script:EnginePath = Join-Path $PSScriptRoot '..\Tools\Brave-Internal-Nightly-Updater.ps1'
    $script:Text = [System.IO.File]::ReadAllText($script:EnginePath) -replace "`r`n", "`n"
    $script:Ast = [System.Management.Automation.Language.Parser]::ParseFile($script:EnginePath, [ref]$null, [ref]$null)
    $script:AstErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($script:EnginePath, [ref]$null, [ref]$script:AstErrors)

    # The engine resolves product text through the shared helper. English is the
    # default; the nonexistent config below keeps every assertion on English.
    . (Join-Path $PSScriptRoot '..\Tools\Get-ProjectText.ps1')
    $script:ProjectTextConfigPath = Join-Path $PSScriptRoot 'no-such-language-config.ini'

    $script:FunctionNames = @(
        'Write-Log', 'Get-ConsoleWidth', 'Format-ConsoleLine', 'Format-ConsoleSegments', 'Write-NightlyConsoleLine', 'Write-NightlyPrompt', 'Stop-Nightly', 'Get-NightlyLocalAppData',
        'ConvertTo-BraveVersion', 'ConvertTo-NightlyVersionParts', 'Compare-NightlyVersion',
        'Get-NightlyAction', 'Get-NightlyVersionFromText', 'Get-NightlyVersionPrefix',
        'Test-BraveNightlyProductName', 'Test-BravePublisher', 'Test-SameWindowsPath',
        'Get-WindowsPathParent',
        'Get-PeArchitecture', 'Get-Sha256FromDigest', 'ConvertFrom-Sha256Sidecar',
        'Test-NightlyInstallerUrl', 'ConvertTo-BraveThumbprint', 'Get-ExecutableFromDisplayIcon',
        'Get-NightlyInstallScope', 'Select-NightlyInstallerAsset', 'Test-NightlyConsentAnswer',
        'Get-NightlyExpectedHash', 'Get-BraveThumbprints', 'Get-BraveSignatureEvidence',
        'Get-FileSha256', 'Test-NightlyInstallerFile', 'Get-NightlyFileVersionInfo',
        'Read-BraveNightlyExecutable', 'Get-BraveNightlyBackupPath', 'Measure-NightlyTree',
        'Split-NightlyCommandLine', 'Get-NightlyUserDataDirArgument', 'Get-BraveNightlyProfilePath',
        'Get-NightlyBackupFileHash', 'Copy-BraveNightlyProfileBackup', 'Get-BraveNightlyProcesses', 'Install-NightlyPackage',
        'Test-BraveNightlyRunning', 'Get-NightlyProcessId', 'Get-NightlyProcessTreeOrder',
        'Test-NightlyCrashpadProcess', 'Test-NightlyBrowserRootProcess', 'Get-NightlyBrowserRootIds',
        'Stop-BraveNightlyProcesses',
        'Start-BraveNightly', 'Test-NightlyInteractiveSession', 'Resolve-NightlyChoice',
        'Read-NightlyKey', 'Clear-NightlyKeyBuffer', 'Read-NightlyChoice', 'Read-NightlyYesNo', 'Read-NightlyConsent',
        'Read-NightlyAutoModeConsent', 'Initialize-NightlyAutoModeStartup', 'Write-NightlyAutoModeAnnouncement', 'Get-NightlyAutoModeTag',
        'Get-NightlyAutoModePreference', 'Save-NightlyAutoModePreference',
        'Read-NightlyCloseConsent', 'Read-NightlyBackupConsent',
        'Read-NightlyContinueWithoutBackup', 'Remove-OldNightlyBackups', 'Clear-NightlyCache',
        'Get-NightlyFullBackupRoot', 'Remove-NightlyFullBackup',
        'Read-NightlyBackupRemovalConsent', 'Wait-NightlyProcessesExit',
        'Assert-NightlyProcessesExited',
        'Get-NightlyCriticalFileNames', 'Get-NightlyCriticalBackupRoot',
        'Copy-NightlyCriticalFiles', 'Test-NightlyCriticalFilesUnchanged',
        'Remove-NightlyCriticalBackup', 'Complete-NightlyPostInstallVerification'
    )
    foreach ($definition in $script:Ast.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                $script:FunctionNames -contains $node.Name
            }, $true)) {
        . ([scriptblock]::Create($definition.Extent.Text))
    }

    # The extracted functions read the script-level configuration constants;
    # evaluate those top-level assignments before the function bodies run.
    foreach ($stmt in $script:Ast.EndBlock.Statements) {
        if ($stmt -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $stmt.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $stmt.Left.VariablePath.UserPath -like 'script:*') {
            Invoke-Expression $stmt.Extent.Text
        }
    }

    # Keep test output quiet; the production Write-Log contract is pinned statically.
    function Write-Log { param([string]$Message, [string]$Level = 'INFO') }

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
    $script:AssetName = 'BraveBrowserStandaloneNightlySetup.exe'
    $script:MainThumbprintUrl = 'https://brave-browser-downloads.s3.brave.com/latest/main-windows-authenticode-cert-thumbprint.txt'
    $script:AltThumbprintUrl = 'https://brave-browser-downloads.s3.brave.com/latest/alt-windows-authenticode-cert-thumbprint.txt'
    $script:LogFile = $null
    $script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
    $script:CacheRoot = $PSScriptRoot

    function New-NightlyAsset {
        param(
            [string]$Name,
            [string]$Url,
            [long]$Size = 123,
            [string]$State = 'uploaded',
            [string]$Digest = ('sha256:' + ('a' * 64))
        )
        if (-not $Url) {
            $Url = 'https://github.com/brave/brave-browser/releases/download/v1.103.9/' + $Name
        }
        [pscustomobject]@{
            name                 = $Name
            browser_download_url = $Url
            size                 = $Size
            state                = $State
            digest               = $Digest
        }
    }

    function New-NightlyRelease {
        param(
            [string]$Tag = 'v1.103.9',
            [bool]$Draft = $false,
            [bool]$Prerelease = $true,
            [string]$Name = 'Nightly v1.103.9 (Chromium 159.0.1.2)',
            $Assets
        )
        [pscustomobject]@{
            tag_name   = $Tag
            draft      = $Draft
            prerelease = $Prerelease
            name       = $Name
            assets     = $Assets
        }
    }

    function Get-NightlyExit {
        param([scriptblock]$Block)
        try {
            & $Block
            return 0
        } catch {
            if ($_.Exception.Data.Contains('NightlyExitCode')) { return [int]$_.Exception.Data['NightlyExitCode'] }
            return -1
        }
    }

    function New-ProbeDirectory {
        $path = Join-Path $PSScriptRoot ('brave-probe-' + [Guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $path -Force
        return $path
    }
}

Describe 'Brave-Internal-Nightly-Updater static hygiene' {
    It 'Parses without errors' {
        $script:AstErrors | Should -BeNullOrEmpty
    }

    It 'Never self-elevates, never bypasses the execution policy' {
        $script:Text | Should -Not -Match 'RunAs'
        $script:Text | Should -Not -Match '-Verb\s+[''"]?RunAs'
        $script:Text | Should -Not -Match 'ExecutionPolicy'
        $script:Text | Should -Not -Match '\bBypass\b'
    }

    It 'Creates no scheduled task, service or background loop' {
        $script:Text | Should -Not -Match '(?i)Register-ScheduledTask|schtasks|New-Service|sc\.exe\s+create'
        $script:Text | Should -Not -Match '(?i)while\s*\(\s*\$true\s*\)\s*\{[^}]*Start-Sleep'
    }

    It 'Never writes to the registry, Omaha, hosts or the profile' {
        $script:Text | Should -Not -Match 'Set-ItemProperty|New-ItemProperty|Remove-ItemProperty|Rename-ItemProperty'
        $script:Text | Should -Not -Match '(?i)\breg(\.exe)?\s+add\b'
        $script:Text | Should -Not -Match '(?i)New-Item[^\n]*(HKLM|HKCU):'
        $script:Text | Should -Not -Match '(?i)(Set-Content|Add-Content|Out-File|AppendAllText)[^\n]*(hosts|Omaha)'
        $script:Text | Should -Not -Match '(?i)Set-Content[^\n]*User Data|Out-File[^\n]*User Data'
    }

    It 'Terminates Brave only after explicit close consent' {
        $consentIndex = $script:Text.IndexOf('if (-not (Read-NightlyCloseConsent))')
        $stopIndex = $script:Text.IndexOf('Stop-BraveNightlyProcesses -ExePath')
        $consentIndex | Should -BeGreaterThan 0
        $stopIndex | Should -BeGreaterThan $consentIndex

        # Stop-Process exists only inside the consent-gated termination helper.
        $stopTokens = ([regex]::Matches($script:Text, 'Stop-Process')).Count
        $stopTokens | Should -Be 1
        $helperStart = $script:Text.IndexOf('function Stop-BraveNightlyProcesses')
        $helperEnd = $script:Text.IndexOf('function Start-BraveNightly')
        $helperStart | Should -BeGreaterThan 0
        $helperEnd | Should -BeGreaterThan $helperStart
        $stopIndexInside = $script:Text.IndexOf('Stop-Process', $helperStart)
        $stopIndexInside | Should -BeLessThan $helperEnd

        $script:Text | Should -Not -Match '(?i)taskkill'
        $script:Text | Should -Match 'CloseMainWindow'
    }

    It 'Terminates the main Nightly process in one batch, root first' {
        # The 10 December 2026 log showed nine "process could not be terminated"
        # warnings: each PID was checked, then killed individually, and every one
        # had already exited. The whole set is now terminated in a single call.
        # A normal close may leave only a crashpad helper alive; the browser root
        # is selected from the process metadata and the single batch never sweeps
        # the renderer and utility children of a root that was just terminated.
        $script:Text | Should -Match '(?m)^\s*Stop-Process -Id \$orderedIds -Force -ErrorAction SilentlyContinue\s*$'
        $script:Text | Should -Not -Match 'A Nightly process could not be terminated'
        $script:Text | Should -Match 'function Get-NightlyProcessTreeOrder'
        $script:Text | Should -Match 'ParentProcessId'
        $script:Text | Should -Match 'function Get-NightlyBrowserRootIds'
        $script:Text | Should -Match 'function Test-NightlyCrashpadProcess'
        $script:Text | Should -Match 'terminating the main browser process'
    }

    It 'Keeps the close helper call out of the consent result check line' {
        # A merged line binds the leading 'if' token to -GracefulTimeoutSeconds.
        $script:Text | Should -Match '(?m)^\s*\$closeResult = Stop-BraveNightlyProcesses -ExePath \$installed\.ExePath\s*$'
        $script:Text | Should -Not -Match 'Stop-BraveNightlyProcesses -ExePath \$installed\.ExePath[^\r\n]+if\s*\('
    }

    It 'Reopens Brave only when it was running at the start and was terminated' {
        $script:Text | Should -Match '\$braveWasRunningAtStart = Test-BraveNightlyRunning'
        $restoreIndex = $script:Text.IndexOf('if ($braveWasRunningAtStart -and $braveWasTerminated)')
        $restoreIndex | Should -BeGreaterThan $script:Text.IndexOf('Install-NightlyPackage -InstallerPath')
        $script:Text.IndexOf('Start-BraveNightly -ExePath $installed.ExePath', $restoreIndex) | Should -BeGreaterThan $restoreIndex
        $script:Text | Should -Match 'Restoring the browser state'
    }

    It 'Records a completed termination so the restore branch stays reachable' {
        # 8650199 removed the assignment and left the restore branch dead: the
        # flag stayed false for the whole run and the browser was never reopened.
        $terminateIndex = $script:Text.IndexOf('Stop-BraveNightlyProcesses -ExePath $installed.ExePath')
        $flagIndex = $script:Text.IndexOf('$braveWasTerminated = $true', $terminateIndex)
        $restoreIndex = $script:Text.IndexOf('if ($braveWasRunningAtStart -and $braveWasTerminated)')
        $terminateIndex | Should -BeGreaterThan 0
        $flagIndex | Should -BeGreaterThan $terminateIndex
        $flagIndex | Should -BeLessThan $restoreIndex
        $script:Text | Should -Match '\$braveWasTerminated = \$false'
    }

    It 'Reports the reopened browser state on exactly one line' {
        # The 10 December 2026 log printed the same "already running" line twice,
        # once from the helper and once from the caller. The helper stays silent
        # now, so a regression shows up as a second occurrence.
        ([regex]::Matches($script:Text, 'no second instance was started')).Count | Should -Be 1
        $script:Text | Should -Match 'was already running again, so no second instance was started'
    }

    It 'Supports a dry-run switch that does not download or install' {
        $script:Text | Should -Match '(?s)param\(\s*\[switch\]\$Check'
        $checkBlock = [regex]::Match($script:Text, '(?ms)^        if \(\$CheckMode\) \{(?<body>.*?)^            return \$script:ExitSuccess')
        $checkBlock.Success | Should -BeTrue
        $checkBlock.Groups['body'].Value | Should -Not -Match 'Get-NightlyInstaller|Install-NightlyPackage|Read-NightlyConsent'
        $checkBlock.Index | Should -BeLessThan $script:Text.IndexOf('Get-NightlyInstaller -Asset')
    }

    It 'Installs only after explicit consent and a second process check' {
        $consentIndex = $script:Text.IndexOf('if (-not (Read-NightlyConsent))')
        $installIndex = $script:Text.IndexOf('Install-NightlyPackage -InstallerPath')
        $consentIndex | Should -BeGreaterThan 0
        $installIndex | Should -BeGreaterThan $consentIndex
        $script:Text | Should -Match 'Brave Nightly was reopened before installation'
    }

    It 'Requires hash and signature verification before any install' {
        $script:Text | Should -Match 'Get-NightlyExpectedHash'
        $script:Text | Should -Match 'Get-BraveThumbprints'
        $script:Text | Should -Match 'Get-BraveSignatureEvidence'
        $script:Text | Should -Match 'Get-NightlyInstaller'
        $script:Text.IndexOf('Get-NightlyExpectedHash -Release') | Should -BeLessThan $script:Text.IndexOf('Install-NightlyPackage -InstallerPath')
    }

    It 'Uses a thin launcher log path and a UTF-8 BOM log' {
        $script:Text | Should -Match '\[string\]\$LogPath'
        $script:Text | Should -Match '\$script:Utf8Bom = \[byte\[\]\]\(0xEF, 0xBB, 0xBF\)'
        $script:Text | Should -Match '\$script:LogIndexFileName = ''index\.txt'''
        $script:Text | Should -Match '\$indexPath = Join-Path \$logDirectory \$script:LogIndexFileName'
        $script:Text | Should -Match '\$script:LogFolderName = ''Logs'''
        $script:Text | Should -Match '\$logDirectory = Join-Path \$projectRoot \(Join-Path \$script:LogFolderName \$script:ScriptName\)'
        ([regex]::Matches($script:Text, 'WriteAllBytes\([^,]+, \$script:Utf8Bom\)')).Count | Should -Be 2
    }

    It 'Declares the product endpoints and asset name in one place' {
        $script:Text | Should -Match '\$script:GitHubRepo = ''brave/brave-browser'''
        $script:Text.Contains('$script:GitHubApiBase = ''https://api.github.com/repos/'' + $script:GitHubRepo + ''/releases/tags/''') | Should -BeTrue
        $script:Text.Contains('$script:GitHubDownloadPath = ''/'' + $script:GitHubRepo + ''/releases/download/''') | Should -BeTrue
        $script:Text | Should -Match '\$script:VersionUrl = ''https://versions\.brave\.com/latest/internal/nightly-windows-x64\.version'''
        $script:Text | Should -Match '\$script:MainThumbprintUrl = ''https://brave-browser-downloads\.s3\.brave\.com/latest/main-windows-authenticode-cert-thumbprint\.txt'''
        $script:Text | Should -Match '\$script:AltThumbprintUrl = ''https://brave-browser-downloads\.s3\.brave\.com/latest/alt-windows-authenticode-cert-thumbprint\.txt'''
    }

    It 'Runs the installer with -Wait and never with -Verb' {
        $script:Text | Should -Match 'Start-Process\s+`?\s*\n?\s*-FilePath \$InstallerPath'
        $script:Text | Should -Match '-Wait'
        $script:Text | Should -Not -Match '-Verb\s+'
    }

    It 'Checks the installed product identity, publisher and architecture' {
        $script:Text | Should -Match 'Test-BravePublisher'
        $script:Text | Should -Match 'Get-PeArchitecture'
        $script:Text | Should -Match '159\.1\.103\.9|Chromium ana sürümünü önek'
    }

    It 'Blocks rollback instead of downgrading' {
        $script:Text | Should -Match "Get-NightlyAction -Installed"
        $script:Text | Should -Match 'The rollback path was blocked'
        $script:Text | Should -Match '\$script:ExitRollback'
    }
}

Describe 'Brave-Internal-Nightly-Updater language contract' {
    BeforeAll {
        $script:TurkishChars = [char[]]@(
            0xE7, 0x11F, 0x131, 0xF6, 0x15F, 0xFC,
            0xC7, 0x11E, 0x130, 0xD6, 0x15E, 0xDC
        )
        $script:TCommands = @($script:Ast.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst] -and
                    $node.GetCommandName() -eq 'T'
                }, $true))
    }

    It 'Resolves product text through the shared language helper' {
        $script:Text | Should -Match 'Get-ProjectText\.ps1'
        $script:TCommands.Count | Should -BeGreaterThan 100
    }

    It 'Calls T with exactly one English and one Turkish argument' {
        $wrongArity = @()
        foreach ($command in $script:TCommands) {
            if ($command.CommandElements.Count -ne 3) {
                $wrongArity += ('line {0}: {1}' -f $command.Extent.StartLineNumber, $command.Extent.Text)
            }
        }
        $wrongArity | Should -BeNullOrEmpty
    }

    It 'Keeps every Turkish string inside the T selector' {
        $turkishSpans = @()
        foreach ($command in $script:TCommands) {
            $turkishSpans += , @($command.Extent.StartOffset, $command.Extent.EndOffset)
        }

        $outside = @()
        $strings = $script:Ast.FindAll({
                param($node)
                ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) -or
                ($node -is [System.Management.Automation.Language.ExpandableStringExpressionAst])
            }, $true)
        foreach ($node in $strings) {
            if ($node.Extent.Text.IndexOfAny($script:TurkishChars) -lt 0) { continue }
            $inside = $false
            foreach ($span in $turkishSpans) {
                if ($node.Extent.StartOffset -ge $span[0] -and $node.Extent.EndOffset -le $span[1]) {
                    $inside = $true
                    break
                }
            }
            if (-not $inside) {
                $outside += ('line {0}: {1}' -f $node.Extent.StartLineNumber, $node.Extent.Text)
            }
        }
        $outside | Should -BeNullOrEmpty
    }

    It 'Keeps the English argument free of Turkish text' {
        $swapped = @()
        foreach ($command in $script:TCommands) {
            if ($command.CommandElements.Count -ne 3) { continue }
            if ($command.CommandElements[1].Extent.Text.IndexOfAny($script:TurkishChars) -ge 0) {
                $swapped += ('line {0}: {1}' -f $command.Extent.StartLineNumber, $command.Extent.Text)
            }
        }
        $swapped | Should -BeNullOrEmpty
    }

    It 'Keeps comments English' {
        $tokens = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script:EnginePath, [ref]$tokens, [ref]$null)
        $turkishComments = @()
        foreach ($token in $tokens) {
            if ($token.Kind -ne 'Comment') { continue }
            if ($token.Text.IndexOfAny($script:TurkishChars) -ge 0) {
                $turkishComments += ('line {0}: {1}' -f $token.Extent.StartLineNumber, $token.Text)
            }
        }
        $turkishComments | Should -BeNullOrEmpty
    }
}

Describe 'Brave-Internal-Nightly-Updater backup consent' {
    It 'Offers permanent deletion only after the update completed' {
        $installIndex = $script:Text.IndexOf('Update completed: ')
        $cacheIndex = $script:Text.IndexOf('Clear-NightlyCache', $installIndex)
        $offerIndex = $script:Text.IndexOf('Read-NightlyBackupRemovalConsent -BackupPath', $cacheIndex)
        $deleteIndex = $script:Text.IndexOf('Remove-NightlyFullBackup -Destination', $offerIndex)

        $installIndex | Should -BeGreaterThan 0
        $cacheIndex | Should -BeGreaterThan $installIndex
        $offerIndex | Should -BeGreaterThan $cacheIndex
        $deleteIndex | Should -BeGreaterThan $offerIndex
    }

    It 'Asks for permanent deletion with Enter or Backspace and names the risk' {
        $block = [regex]::Match($script:Text, '(?s)function Read-NightlyBackupRemovalConsent.*?\r?\n\}').Value
        $block | Should -Not -BeNullOrEmpty
        $block | Should -Match 'Delete this full backup permanently\? \[Y/N\] \(Enter=Yes, Backspace=No\)'
        $block | Should -Match 'Bu tam yedek kalıcı olarak silinsin mi\? \[E/H\] \(Enter=Evet, Backspace=Hayır\)'
        $block | Should -Match 'cannot be restored afterwards'
    }

    It 'Keeps the backup instead of failing when no interactive session exists' {
        Mock Test-NightlyInteractiveSession { return $false }
        $script:RemovalAnswer = $null
        $exit = Get-NightlyExit {
            $script:RemovalAnswer = Read-NightlyBackupRemovalConsent -BackupPath (Join-Path $TestDrive 'UserData_20261210_101010')
        }
        $exit | Should -Be 0
        $script:RemovalAnswer | Should -BeFalse
    }

    It 'Offers nothing when this run created no full backup' {
        # The offer is guarded by the destination recorded only after a verified copy.
        $script:Text | Should -Match '(?m)^\s*if \(\$fullBackupDestination\) \{$'
        $assignIndex = $script:Text.IndexOf('$fullBackupDestination = $backup.Destination')
        $createdIndex = $script:Text.IndexOf('if ($backup.Created) {')
        $assignIndex | Should -BeGreaterThan $createdIndex
    }

    It 'Accepts Enter and rejects Backspace through the shared key reader' {
        Mock Test-NightlyInteractiveSession { return $true }
        $destination = Join-Path $TestDrive 'UserData_20261210_101010'

        Mock Read-NightlyKey { return [System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false) }
        $script:Answer = $null
        $null = & { $script:Answer = Read-NightlyBackupRemovalConsent -BackupPath $destination } 6>&1
        $script:Answer | Should -BeTrue

        Mock Read-NightlyKey { return [System.ConsoleKeyInfo]::new([char]8, [ConsoleKey]::Backspace, $false, $false, $false) }
        $script:Answer = $null
        $null = & { $script:Answer = Read-NightlyBackupRemovalConsent -BackupPath $destination } 6>&1
        $script:Answer | Should -BeFalse
    }

    It 'Shows the exact backup destination inside the question' {
        $destination = Join-Path $TestDrive 'Brave-Software\Backups\BraveNightly-Backup-20261207-120000'
        $script:consentPrompt = $null
        Mock Read-NightlyYesNo { param([string]$Prompt) $script:consentPrompt = $Prompt; return $true }
        # The introduction is a logged record now; surface it as console text.
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host $Message }

        $output = & { Read-NightlyBackupConsent -BackupPath $destination } 6>&1
        $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

        $text | Should -Match 'A dated copy of your user profile can be saved before installation\.'
        $script:consentPrompt | Should -Match ([regex]::Escape($destination))
        $script:consentPrompt | Should -Match 'Create this backup at'
        $script:consentPrompt | Should -Match 'Enter=Yes, Backspace=No'
    }

    It 'Computes the destination before asking for backup consent' {
        $computeIndex = $script:Text.IndexOf('$backupPath = Get-BraveNightlyBackupPath')
        $consentIndex = $script:Text.IndexOf('Read-NightlyBackupConsent -BackupPath $backupPath')

        $computeIndex | Should -BeGreaterThan 0
        $consentIndex | Should -BeGreaterThan $computeIndex
    }

    It 'Treats E, EVET, Y and YES as consent' {
        Test-NightlyConsentAnswer 'E' | Should -BeTrue
        Test-NightlyConsentAnswer 'evet' | Should -BeTrue
        Test-NightlyConsentAnswer 'Y' | Should -BeTrue
        Test-NightlyConsentAnswer 'yes' | Should -BeTrue
        Test-NightlyConsentAnswer 'H' | Should -BeFalse
        Test-NightlyConsentAnswer '' | Should -BeFalse
    }
}

Describe 'Brave-Internal-Nightly-Updater key consent' {
    It 'Maps Enter and Y/E to yes, Backspace and N/H to no' {
        Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false)) | Should -BeTrue
        Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]'y', [ConsoleKey]::Y, $false, $false, $false)) | Should -BeTrue
        Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]'E', [ConsoleKey]::E, $false, $false, $false)) | Should -BeTrue
        Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]8, [ConsoleKey]::Backspace, $false, $false, $false)) | Should -BeFalse
        Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]'n', [ConsoleKey]::N, $false, $false, $false)) | Should -BeFalse
        Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]'H', [ConsoleKey]::H, $false, $false, $false)) | Should -BeFalse
        $null -eq (Resolve-NightlyChoice -Key ([System.ConsoleKeyInfo]::new([char]'x', [ConsoleKey]::X, $false, $false, $false))) | Should -BeTrue
    }

    It 'Reads the key without echoing it' {
        $script:Text | Should -Match '\[Console\]::ReadKey\(\$true\)'
    }

    It 'Returns yes for Enter and no for Backspace without a text prompt' {
        Mock Test-NightlyInteractiveSession { return $true }
        Mock Read-NightlyKey { return [System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false) }
        (Read-NightlyChoice -Prompt 'Proceed? ') | Should -BeTrue

        Mock Read-NightlyKey { return [System.ConsoleKeyInfo]::new([char]8, [ConsoleKey]::Backspace, $false, $false, $false) }
        (Read-NightlyChoice -Prompt 'Proceed? ') | Should -BeFalse
    }

    It 'Re-prompts on an unknown key and prints the accepted keys' {
        Mock Test-NightlyInteractiveSession { return $true }
        $script:KeyQueue = [System.Collections.Queue]::new()
        $script:KeyQueue.Enqueue([System.ConsoleKeyInfo]::new([char]'x', [ConsoleKey]::X, $false, $false, $false))
        $script:KeyQueue.Enqueue([System.ConsoleKeyInfo]::new([char]8, [ConsoleKey]::Backspace, $false, $false, $false))
        Mock Read-NightlyKey { return $script:KeyQueue.Dequeue() }
        # The hint is a logged WARN record now; surface it as console text.
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host $Message }

        $script:Decision = $null
        $output = & { $script:Decision = Read-NightlyChoice -Prompt 'Proceed? ' } 6>&1
        $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

        $script:Decision | Should -BeFalse
        $text | Should -Match 'Press Y or Enter for yes, N or Backspace for no'
        # The answer stays on the prompt line, separated by ': '.
        $text | Should -Match '(?m)^: No$'
    }

    It 'Prints the prompt once, shows the hint once, and drains typed-ahead keys' {
        # Regression: the prompt was rewritten for every unrecognized key, so
        # one consent question could be listed again and again (arrow keys,
        # held-key repeats, letters typed ahead of the previous prompt)
        # before a single answer counted. The prompt and the hint now print
        # once, and buffered keys are drained after the decision.
        Mock Test-NightlyInteractiveSession { return $true }
        $script:ClearCalls = 0
        Mock Clear-NightlyKeyBuffer { $script:ClearCalls++ }
        $script:KeyQueue = [System.Collections.Queue]::new()
        $script:KeyQueue.Enqueue([System.ConsoleKeyInfo]::new([char]'x', [ConsoleKey]::X, $false, $false, $false))
        $script:KeyQueue.Enqueue([System.ConsoleKeyInfo]::new([char]'x', [ConsoleKey]::X, $false, $false, $false))
        $script:KeyQueue.Enqueue([System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false))
        Mock Read-NightlyKey { return $script:KeyQueue.Dequeue() }
        # The hint is a logged WARN record now; surface it as console text.
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host $Message }

        $script:Decision = $null
        $output = & { $script:Decision = Read-NightlyChoice -Prompt 'Proceed? ' } 6>&1
        $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

        $script:Decision | Should -BeTrue
        $script:ClearCalls | Should -Be 1
        @([regex]::Matches($text, 'Proceed\? ')).Count | Should -Be 1
        @([regex]::Matches($text, 'Press Y or Enter')).Count | Should -Be 1
    }

    It 'Cancels instead of guessing when no interactive session exists' {
        Mock Test-NightlyInteractiveSession { return $false }
        (Get-NightlyExit { Read-NightlyChoice -Prompt 'Proceed? ' }) | Should -Be 2
    }
}

Describe 'Brave-Internal-Nightly-Updater Auto mode' {
    BeforeEach {
        $script:NightlyAutoMode = $false
        $script:ReadKeyCalls = 0
        Mock Test-NightlyInteractiveSession { return $true }
        Mock Get-NightlyAutoModePreference { return $null }
        Mock Save-NightlyAutoModePreference { return $true }
    }

    AfterEach {
        $script:NightlyAutoMode = $false
    }

    It 'Offers Auto mode before download and enables it when approved' {
        Mock Read-NightlyKey { $script:ReadKeyCalls++; return [System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false) }

        $script:AutoAnswer = $null
        $null = & { $script:AutoAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:AutoAnswer | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        $script:ReadKeyCalls | Should -Be 1
        Should -Invoke Save-NightlyAutoModePreference -Times 1 -Exactly -ParameterFilter { $Enabled -eq $true }
    }

    It 'Resets a stale Auto flag before asking its own question' {
        $script:NightlyAutoMode = $true
        Mock Read-NightlyKey { $script:ReadKeyCalls++; return [System.ConsoleKeyInfo]::new([char]8, [ConsoleKey]::Backspace, $false, $false, $false) }

        $script:AutoAnswer = $null
        $null = & { $script:AutoAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:AutoAnswer | Should -BeFalse
        $script:NightlyAutoMode | Should -BeFalse
        $script:ReadKeyCalls | Should -Be 1
        Should -Invoke Save-NightlyAutoModePreference -Times 1 -Exactly -ParameterFilter { $Enabled -eq $false }
    }

    It 'Does not ask the per-run question right after the permanent offer was declined' {
        Mock Read-NightlyKey { $script:ReadKeyCalls++; return [System.ConsoleKeyInfo]::new([char]8, [ConsoleKey]::Backspace, $false, $false, $false) }

        $script:AutoAnswer = $null
        $null = & { $script:AutoAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:AutoAnswer | Should -BeFalse
        $script:NightlyAutoMode | Should -BeFalse
        $script:ReadKeyCalls | Should -Be 1
    }

    It 'Uses Auto mode without asking when the saved preference is Yes' {
        Mock Get-NightlyAutoModePreference { return $true }
        Mock Read-NightlyKey { throw 'A saved preference must not ask.' }

        $script:AutoAnswer = $null
        $null = & { $script:AutoAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:AutoAnswer | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        Should -Invoke Read-NightlyKey -Times 0 -Exactly
        Should -Invoke Save-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Keeps the per-run question when the saved preference is No' {
        Mock Get-NightlyAutoModePreference { return $false }
        Mock Read-NightlyKey { $script:ReadKeyCalls++; return [System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false) }

        $script:AutoAnswer = $null
        $null = & { $script:AutoAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:AutoAnswer | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        $script:ReadKeyCalls | Should -Be 1
        Should -Invoke Save-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Accepts the default answer for every later consent without reading a key' {
        $script:NightlyAutoMode = $true
        Mock Read-NightlyKey { $script:ReadKeyCalls++; throw 'Auto mode must not read a key.' }

        $script:ConsentAnswer = $null
        $script:CloseAnswer = $null
        $script:ContinueAnswer = $null
        $script:RemoveAnswer = $null
        $backupPath = Join-Path $TestDrive 'UserData_20261215_100000'

        $null = & {
            $script:ConsentAnswer = Read-NightlyConsent
            $script:CloseAnswer = Read-NightlyCloseConsent
            $script:ContinueAnswer = Read-NightlyContinueWithoutBackup
            $script:RemoveAnswer = Read-NightlyBackupRemovalConsent -BackupPath $backupPath
        } 6>&1

        $script:ConsentAnswer | Should -BeTrue
        $script:CloseAnswer | Should -BeTrue
        $script:ContinueAnswer | Should -BeTrue
        $script:RemoveAnswer | Should -BeTrue
        $script:ReadKeyCalls | Should -Be 0
    }

    It 'Skips the full profile backup in Auto mode without reading a key' {
        $script:NightlyAutoMode = $true
        Mock Read-NightlyKey { $script:ReadKeyCalls++; throw 'Auto mode must not read a key.' }
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host $Message }

        $backupPath = Join-Path $TestDrive 'UserData_20261215_100000'
        $script:BackupAnswer = $null
        $output = & { $script:BackupAnswer = Read-NightlyBackupConsent -BackupPath $backupPath } 6>&1
        $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

        $script:BackupAnswer | Should -BeFalse
        $script:ReadKeyCalls | Should -Be 0
        $text | Should -Match 'Auto mode skips the full profile backup'
    }

    It 'Warns generically that a full backup can cause a false positive in behavior-monitoring security software' {
        # The advisory names no vendor or product: it states only the
        # behavior (a bulk profile read), the reaction (a false positive from
        # software that monitors program behavior), and the read-only limit.
        $block = [regex]::Match($script:Text, '(?s)function Read-NightlyBackupConsent.*?\r?\n\}').Value
        $block | Should -Not -BeNullOrEmpty
        $block | Should -Match 'Security software that monitors program behavior may treat this bulk read as suspicious and show a false-positive warning'
        $block | Should -Match 'Program davranışını izleyen güvenlik yazılımları bu toplu okumayı şüpheli bulup yanlış pozitif bir uyarı gösterebilir'
        $block | Should -Match 'The backup only reads the files; it does not change them or send them anywhere'
        $block | Should -Match 'Yedekleme yalnızca dosyaları okur; onları değiştirmez ve hiçbir yere göndermez'
    }

    It 'Does not report an Auto mode backup skip as a user decline' {
        $declineIndex = $script:Text.IndexOf("Write-Log (T 'The user declined the profile backup.'")
        $guardIndex = $script:Text.LastIndexOf('if (-not $script:NightlyAutoMode)', $declineIndex)

        $declineIndex | Should -BeGreaterThan 0
        $guardIndex | Should -BeGreaterThan 0
        ($declineIndex - $guardIndex) | Should -BeLessThan 300
    }

    It 'Cancels when Auto mode consent cannot be asked interactively' {
        Mock Test-NightlyInteractiveSession { return $false }
        (Get-NightlyExit { Read-NightlyAutoModeConsent }) | Should -Be 2
        $script:NightlyAutoMode | Should -BeFalse
    }

    It 'Cancels without enabling Auto mode when the saved preference is Yes but the session is not interactive' {
        Mock Get-NightlyAutoModePreference { return $true }
        Mock Test-NightlyInteractiveSession { return $false }
        Mock Read-NightlyKey { throw 'A noninteractive session must not read a key.' }
        Mock Save-NightlyAutoModePreference { throw 'A noninteractive session must not save a preference.' }

        (Get-NightlyExit { Read-NightlyAutoModeConsent }) | Should -Be 2
        $script:NightlyAutoMode | Should -BeFalse
        Should -Invoke Get-NightlyAutoModePreference -Times 0 -Exactly
        Should -Invoke Read-NightlyKey -Times 0 -Exactly
        Should -Invoke Save-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Offers Auto mode once after check mode and before any download or install' {
        $checkStart = $script:Text.IndexOf('if ($CheckMode) {')
        $checkEnd = $script:Text.IndexOf('return $script:ExitSuccess', $checkStart)
        $autoCall = $script:Text.IndexOf('$null = Read-NightlyAutoModeConsent')
        $downloadIndex = $script:Text.IndexOf('[4/5] Downloading and verifying the package')
        $installIndex = $script:Text.IndexOf('Read-NightlyConsent', $autoCall)
        $languageInitIndex = $script:Text.IndexOf('$null = Initialize-ProjectLanguageConfig')

        $checkStart | Should -BeGreaterThan 0
        $checkEnd | Should -BeGreaterThan $checkStart
        $autoCall | Should -BeGreaterThan $checkEnd
        $autoCall | Should -BeLessThan $downloadIndex
        $installIndex | Should -BeGreaterThan $autoCall
        $languageInitIndex | Should -BeGreaterThan 0
        $languageInitIndex | Should -BeLessThan $autoCall
        ($script:Text.Substring($checkStart, $checkEnd - $checkStart)) | Should -Not -Match 'Read-NightlyAutoModeConsent|Get-NightlyAutoModePreference|Save-NightlyAutoModePreference'
        $script:Text | Should -Match 'Auto mode answers every later question from this tool in this run with its default'
        $script:Text | Should -Match 'Enable Auto mode for this run\?'
    }

    It 'States that Auto mode cannot answer a Windows UAC prompt' {
        # The installer may raise its own Windows administrator prompt during
        # installation; Auto mode answers only this tool's own questions, so
        # the consent text states that boundary up front in both languages.
        $script:Text | Should -Match 'cannot answer a Windows administrator \(UAC\) prompt: if the installer shows one during installation, you must approve it yourself'
        $script:Text | Should -Match 'bir Windows yönetici \(UAC\) istemini cevaplayamaz: kurulum programı kurulum sırasında bir tane gösterirse onayı kendiniz vermelisiniz'
    }
}

Describe 'Brave-Internal-Nightly-Updater saved Auto mode preference' {
    BeforeEach {
        $script:SavedConfigPath = $script:ProjectTextConfigPath
        $script:ProjectTextConfigPath = Join-Path $TestDrive 'Config.ini'
    }

    AfterEach {
        $script:ProjectTextConfigPath = $script:SavedConfigPath
    }

    It 'Reads Yes as enabled, No as disabled, and absent, empty, or unrecognized as nothing' {
        $null -eq (Get-NightlyAutoModePreference) | Should -BeTrue

        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "BraveAutoMode=Yes`r`n")
        Get-NightlyAutoModePreference | Should -BeTrue

        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "BraveAutoMode=no`r`n")
        Get-NightlyAutoModePreference | Should -BeFalse

        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "BraveAutoMode=maybe`r`n")
        $null -eq (Get-NightlyAutoModePreference) | Should -BeTrue

        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "BraveAutoMode=`r`n")
        $null -eq (Get-NightlyAutoModePreference) | Should -BeTrue
    }

    It 'Treats an unrecognized saved value as absent and asks the permanent question' {
        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "BraveAutoMode=maybe`r`n")
        $script:NightlyAutoMode = $false
        Mock Test-NightlyInteractiveSession { return $true }
        Mock Read-NightlyKey { return [System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false) }

        $script:UnrecognizedAutoAnswer = $null
        $null = & { $script:UnrecognizedAutoAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:UnrecognizedAutoAnswer | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        $text = [IO.File]::ReadAllText($script:ProjectTextConfigPath)
        $text | Should -Match '(?m)^BraveAutoMode=Yes\r?$'
    }

    It 'Writes the answer with a comment naming this script and keeps the language' {
        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "Language=EN`r`n")
        (Save-NightlyAutoModePreference -Enabled $true) | Should -BeTrue

        $text = [IO.File]::ReadAllText($script:ProjectTextConfigPath)
        $text | Should -Match '(?m)^Language=EN\r?$'
        $text | Should -Match '(?m)^; Brave updater preference\. Applies to: Brave-Internal-Nightly-Updater\.\r?$'
        $text | Should -Match '(?m)^BraveAutoMode=Yes\r?$'
        Get-NightlyAutoModePreference | Should -BeTrue
    }

    It 'Saves the same preference again without stacking comments or blank lines' {
        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "Language=EN`r`n")
        (Save-NightlyAutoModePreference -Enabled $true) | Should -BeTrue
        $first = [IO.File]::ReadAllText($script:ProjectTextConfigPath)

        (Save-NightlyAutoModePreference -Enabled $false) | Should -BeTrue
        $text = [IO.File]::ReadAllText($script:ProjectTextConfigPath)

        $text | Should -Be $first.Replace('BraveAutoMode=Yes', 'BraveAutoMode=No')
        ([regex]::Matches($text, 'Applies to: Brave-Internal-Nightly-Updater')).Count | Should -Be 1
        $text | Should -Not -Match '(?m)^\s*\r?\n\s*\r?\n'
    }

    It 'Writes the comment in the configured language' {
        [IO.File]::WriteAllText($script:ProjectTextConfigPath, "Language=TR`r`n")
        (Save-NightlyAutoModePreference -Enabled $false) | Should -BeTrue

        $text = [IO.File]::ReadAllText($script:ProjectTextConfigPath)
        $text | Should -Match '(?m)^; Brave güncelleyici tercihi\. Uygulandığı betik: Brave-Internal-Nightly-Updater\.\r?$'
        $text | Should -Match '(?m)^BraveAutoMode=No\r?$'
    }
}

Describe 'Brave-Internal-Nightly-Updater Auto mode startup presentation' {
    BeforeEach {
        $script:NightlyAutoMode = $false
        $script:NightlyAutoModeStartup = $false
        Mock Test-NightlyInteractiveSession { return $true }
        Mock Get-NightlyAutoModePreference { return $null }
        Mock Save-NightlyAutoModePreference { return $true }
        Mock Read-NightlyKey { throw 'Startup presentation must not prompt.' }
    }

    AfterEach {
        $script:NightlyAutoMode = $false
        $script:NightlyAutoModeStartup = $false
    }

    It 'Resolves a saved Auto mode preference at startup without prompting or saving' {
        Mock Get-NightlyAutoModePreference { return $true }

        $script:StartupResolved = $null
        $null = & { $script:StartupResolved = Initialize-NightlyAutoModeStartup } 6>&1

        $script:StartupResolved | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        $script:NightlyAutoModeStartup | Should -BeTrue
        Should -Invoke Get-NightlyAutoModePreference -Times 1 -Exactly
        Should -Invoke Read-NightlyKey -Times 0 -Exactly
        Should -Invoke Save-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Leaves Auto mode off at startup when the preference is No or absent' {
        $script:StartupPreference = $false
        Mock Get-NightlyAutoModePreference { return $script:StartupPreference }

        (Initialize-NightlyAutoModeStartup) | Should -BeFalse
        $script:NightlyAutoMode | Should -BeFalse
        $script:NightlyAutoModeStartup | Should -BeFalse

        $script:StartupPreference = $null
        (Initialize-NightlyAutoModeStartup) | Should -BeFalse
        $script:NightlyAutoMode | Should -BeFalse
        $script:NightlyAutoModeStartup | Should -BeFalse
    }

    It 'Does not read the saved preference in check mode' {
        Mock Get-NightlyAutoModePreference { return $true }

        (Initialize-NightlyAutoModeStartup -CheckMode) | Should -BeFalse
        $script:NightlyAutoMode | Should -BeFalse
        $script:NightlyAutoModeStartup | Should -BeFalse
        Should -Invoke Get-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Does not read the saved preference in a noninteractive session' {
        Mock Test-NightlyInteractiveSession { return $false }
        Mock Get-NightlyAutoModePreference { return $true }

        (Initialize-NightlyAutoModeStartup) | Should -BeFalse
        $script:NightlyAutoMode | Should -BeFalse
        $script:NightlyAutoModeStartup | Should -BeFalse
        Should -Invoke Get-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Announces saved Auto mode and how to change it from the resolved config path' {
        $originalConfigPath = $script:ProjectTextConfigPath
        $script:ProjectTextConfigPath = Join-Path $TestDrive 'Moved-Config.ini'
        try {
            Mock Get-NightlyAutoModePreference { return $true }
            Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host ($Level + ': ' + $Message) }

            $output = & {
                $startup = Initialize-NightlyAutoModeStartup
                if ($startup) { Write-NightlyAutoModeAnnouncement }
            } 6>&1
            $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

            $text.Contains('Auto mode is enabled by the saved preference in ' + $script:ProjectTextConfigPath + '; every later question in this run uses its default answer (Yes).') | Should -BeTrue
            $text.Contains('To change it, set BraveAutoMode=No in ' + $script:ProjectTextConfigPath + '.') | Should -BeTrue
            $text.Contains('Scripts\Config.ini') | Should -BeFalse
        } finally {
            $script:ProjectTextConfigPath = $originalConfigPath
        }
    }

    It 'Carries the Auto mode announcement and change hint in both languages' {
        $originalConfigPath = $script:ProjectTextConfigPath
        $script:ProjectTextConfigPath = Join-Path $TestDrive 'Turkish-Config.ini'
        try {
            [IO.File]::WriteAllText($script:ProjectTextConfigPath, "Language=TR`r`n")
            Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host ($Level + ': ' + $Message) }

            $output = & { Write-NightlyAutoModeAnnouncement } 6>&1
            $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

            $text.Contains('Otomatik kip ' + $script:ProjectTextConfigPath + ' dosyasındaki kayıtlı tercihle etkin; bu koşudaki sonraki tüm sorular varsayılan cevabını (Evet) kullanır.') | Should -BeTrue
            $text.Contains('Değiştirmek için ' + $script:ProjectTextConfigPath + ' dosyasında BraveAutoMode=No yazın.') | Should -BeTrue
            $text.Contains('Scripts\Config.ini') | Should -BeFalse
        } finally {
            $script:ProjectTextConfigPath = $originalConfigPath
        }
    }

    It 'Never hardcodes the config path in Auto mode messages or prompts' {
        $script:Text | Should -Not -Match 'Scripts\\Config\.ini'
        $script:Text.Contains('$configPath = Get-ProjectConfigPath') | Should -BeTrue
    }

    It 'Names the resolved config path in the permanent Auto mode offer' {
        $originalConfigPath = $script:ProjectTextConfigPath
        $script:ProjectTextConfigPath = Join-Path $TestDrive 'Moved-Config.ini'
        try {
            Mock Get-NightlyAutoModePreference { return $null }
            Mock Read-NightlyKey { return [System.ConsoleKeyInfo]::new([char]13, [ConsoleKey]::Enter, $false, $false, $false) }
            Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host ($Level + ': ' + $Message) }

            $output = & { Read-NightlyAutoModeConsent } 6>&1
            $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

            $text.Contains('The answer is saved to ' + $script:ProjectTextConfigPath + '.') | Should -BeTrue
        } finally {
            $script:ProjectTextConfigPath = $originalConfigPath
        }
    }

    It 'Adds the Auto mode context tag only while Auto mode is active' {
        (Get-NightlyAutoModeTag) | Should -Be ''

        $script:NightlyAutoMode = $true
        (Get-NightlyAutoModeTag) | Should -Be ' (Auto mode)'
    }

    It 'Announces Auto mode before the first stage and tags every stage heading' {
        $initCall = $script:Text.IndexOf('$startupAutoMode = Initialize-NightlyAutoModeStartup')
        $modeLine = $script:Text.IndexOf("Write-Log ((T 'Mode: ' 'Mod: ')")
        $announcement = $script:Text.IndexOf('if ($startupAutoMode) {')
        $firstStage = $script:Text.IndexOf("Write-Log ((T '[1/5]")

        $initCall | Should -BeGreaterThan 0
        $modeLine | Should -BeGreaterThan $initCall
        $announcement | Should -BeGreaterThan $modeLine
        $firstStage | Should -BeGreaterThan $announcement
        $script:Text.Contains("(T 'Update (Auto mode)' 'Güncelleme (Otomatik kip)')") | Should -BeTrue
        $script:Text.Contains("(T 'Check (no download or install)' 'Kontrol (indirme ve kurulum yok)')") | Should -BeTrue
        @([regex]::Matches($script:Text, "(?m)^\s*Write-Log \(\(T '\[\d/5\][^\n]*Get-NightlyAutoModeTag\)\) 'STEP'$")).Count | Should -Be 5
    }

    It 'Reflects Auto mode on the running-browser notice and drops the consent-only wording' {
        $script:Text | Should -Not -Match 'only be closed with your consent'
        $script:Text | Should -Not -Match 'yalnızca onayınızla kapatılacak'
        $script:Text.Contains('Brave Nightly is running; Auto mode will close it for this update and reopen it afterwards.') | Should -BeTrue
        $script:Text.Contains('Brave Nightly çalışıyor; Otomatik kip bu güncelleme için kapatacak ve sonrasında yeniden açacak.') | Should -BeTrue
        $script:Text.Contains('Brave Nightly is running; the close prompt will ask before closing it, and it will be reopened afterwards.') | Should -BeTrue
        $script:Text.Contains('Brave Nightly çalışıyor; kapatmadan önce kapatma istemi sorulacak ve sonrasında yeniden açılacak.') | Should -BeTrue
        $script:Text.Contains('Auto mode accepted the close prompt for this run.') | Should -BeTrue
        $script:Text.Contains('Otomatik kip bu çalışma için kapatma istemini kabul etti.') | Should -BeTrue
    }

    It 'Does not repeat the startup announcement or reread the preference at the consent gate' {
        $script:NightlyAutoModeStartup = $true
        Mock Get-NightlyAutoModePreference { throw 'The startup result must be reused.' }
        Mock Write-NightlyAutoModeAnnouncement { throw 'The announcement must not repeat.' }

        $script:StartupConsentAnswer = $null
        $null = & { $script:StartupConsentAnswer = Read-NightlyAutoModeConsent } 6>&1

        $script:StartupConsentAnswer | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        $script:NightlyAutoModeStartup | Should -BeFalse
        Should -Invoke Get-NightlyAutoModePreference -Times 0 -Exactly
        Should -Invoke Read-NightlyKey -Times 0 -Exactly
        Should -Invoke Save-NightlyAutoModePreference -Times 0 -Exactly
    }

    It 'Announces saved Auto mode when the consent gate resolves it without startup' {
        Mock Get-NightlyAutoModePreference { return $true }
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO') Write-Host ($Level + ': ' + $Message) }

        $script:LateAnnouncementAnswer = $null
        $output = & { $script:LateAnnouncementAnswer = Read-NightlyAutoModeConsent } 6>&1
        $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")

        $script:LateAnnouncementAnswer | Should -BeTrue
        $script:NightlyAutoMode | Should -BeTrue
        $configPath = Get-ProjectConfigPath
        $text.Contains('Auto mode is enabled by the saved preference in ' + $configPath + '; every later question in this run uses its default answer (Yes).') | Should -BeTrue
        $text.Contains('To change it, set BraveAutoMode=No in ' + $configPath + '.') | Should -BeTrue
        Should -Invoke Read-NightlyKey -Times 0 -Exactly
        Should -Invoke Save-NightlyAutoModePreference -Times 0 -Exactly
    }
}

Describe 'Brave-Internal-Nightly-Updater console wrapping' {
    It 'Wraps the console line under its message but keeps one log record' {
        # Regression: long lines wrapped at the window edge and continued at
        # column 0, so a continuation read as a new record. The console now
        # resumes under the message (prefix + own indent); the log file
        # keeps the single unwrapped record.
        $fn = @($script:Ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Write-Log'
        }, $true))[0]
        $fn | Should -Not -BeNullOrEmpty
        $savedWriteLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        Invoke-Expression $fn.Extent.Text
        $savedLog = $script:LogFile
        $savedEncoding = $script:LogEncoding
        $savedWidth = Get-Item -Path 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        $script:WrappedLines = New-Object System.Collections.Generic.List[string]
        try {
            function Get-ConsoleWidth { 40 }
            function Write-Host { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) $script:WrappedLines.Add([string]$Rest[0]) }
            $script:LogFile = Join-Path $TestDrive 'brave-wrap.log'
            $script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
            [System.IO.File]::WriteAllText($script:LogFile, '', $script:LogEncoding)
            $message = 'Profile file count or size changed. Before: 5461 files / 1256190036 bytes; after: 5461 files / 1242985930 bytes.'
            Write-Log $message 'WARN'
            $logLines = [System.IO.File]::ReadAllLines($script:LogFile)
            $logLines.Count | Should -Be 1
            $logLines[0] | Should -Match ('^\[\d{2}:\d{2}:\d{2}\] \[WARN\] ' + [regex]::Escape($message) + '$')
            $script:WrappedLines.Count | Should -BeGreaterThan 1
            for ($i = 1; $i -lt $script:WrappedLines.Count; $i++) {
                # WARN prefix is 18 chars: [HH:mm:ss] [WARN] plus one space.
                $script:WrappedLines[$i] | Should -Match '^ {18}\S'
                $script:WrappedLines[$i].Length -le 39 | Should -BeTrue
            }
            (($script:WrappedLines -join ' ') -replace '\s+', ' ').Trim() | Should -BeExactly (($logLines[0] -replace '\s+', ' ').Trim())
        } finally {
            $script:LogFile = $savedLog
            $script:LogEncoding = $savedEncoding
            if ($null -ne $savedWidth) { Set-Item -Path 'Function:\Get-ConsoleWidth' -Value $savedWidth.ScriptBlock -Force }
            else { Remove-Item 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue }
            if ($null -ne $savedWriteLog) { Set-Item -Path 'Function:\Write-Log' -Value $savedWriteLog.ScriptBlock -Force }
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Renders colored segments while the log keeps one plain record' {
        $fn = @($script:Ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Write-Log'
        }, $true))[0]
        $savedWriteLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        Invoke-Expression $fn.Extent.Text
        $savedLog = $script:LogFile
        $savedEncoding = $script:LogEncoding
        $savedWidth = Get-Item -Path 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        $script:Pieces = New-Object System.Collections.Generic.List[object]
        try {
            function Get-ConsoleWidth { 120 }
            function Write-Host {
                param([Parameter(Position = 0)][string]$Message, [switch]$NoNewline, [string]$ForegroundColor)
                $script:Pieces.Add([pscustomobject]@{ Text = $Message; Color = $ForegroundColor; NoNewline = [bool]$NoNewline })
            }
            $script:LogFile = Join-Path $TestDrive 'brave-segments.log'
            $script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
            [System.IO.File]::WriteAllText($script:LogFile, '', $script:LogEncoding)

            $segments = @(
                [pscustomobject]@{ Text = 'ok '; Color = 'Green' },
                [pscustomobject]@{ Text = 'bad'; Color = 'Red' }
            )
            Write-Log 'ok bad' 'WARN' -Segments $segments

            $logLines = [System.IO.File]::ReadAllLines($script:LogFile)
            $logLines.Count | Should -Be 1
            $logLines[0] | Should -Match '^\[\d{2}:\d{2}:\d{2}\] \[WARN\] ok bad$'

            $script:Pieces.Count | Should -Be 4
            $script:Pieces[0].Text | Should -Match '^\[\d{2}:\d{2}:\d{2}\] \[WARN\] $'
            $script:Pieces[0].Color | Should -Be 'Yellow'
            $script:Pieces[1].Text | Should -Be 'ok '
            $script:Pieces[1].Color | Should -Be 'Green'
            $script:Pieces[2].Text | Should -Be 'bad'
            $script:Pieces[2].Color | Should -Be 'Red'
            $script:Pieces[3].NoNewline | Should -BeFalse

            # A segmented record without a message keeps its text in the log.
            $script:Pieces.Clear()
            [System.IO.File]::WriteAllText($script:LogFile, '', $script:LogEncoding)
            Write-Log '' 'INFO' -Segments @([pscustomobject]@{ Text = 'only segments'; Color = 'Gray' })
            $logLines = [System.IO.File]::ReadAllLines($script:LogFile)
            $logLines.Count | Should -Be 1
            $logLines[0] | Should -Match '^\[\d{2}:\d{2}:\d{2}\] only segments$'
        } finally {
            $script:LogFile = $savedLog
            $script:LogEncoding = $savedEncoding
            if ($null -ne $savedWidth) { Set-Item -Path 'Function:\Get-ConsoleWidth' -Value $savedWidth.ScriptBlock -Force }
            else { Remove-Item 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue }
            if ($null -ne $savedWriteLog) { Set-Item -Path 'Function:\Write-Log' -Value $savedWriteLog.ScriptBlock -Force }
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Wraps at a narrow width instead of returning one column-0 line' {
        # Below the old 20-cell floor a WARN line in a narrow window came back
        # unwrapped and the host resumed it at column 0. The floor is now the
        # width of a short word, so the hanging indent still applies.
        $message = 'Profile file count or size changed. Before: 7080 files / 1669271645 bytes; after: 4911 files / 1559276966 bytes. Content immutability could not be verified.'
        $out = @(Format-ConsoleLine -Prefix '[22:58:01] [WARN] ' -Message $message -Width 30)
        $out.Count | Should -BeGreaterThan 1
        $out[0] | Should -Match '^\[22:58:01\] \[WARN\] Profile$'
        for ($i = 1; $i -lt $out.Count; $i++) {
            $out[$i] | Should -Match '^ {18}\S'
            $out[$i].Length -le 29 | Should -BeTrue
        }
    }

    It 'Wraps a colored segment stream and keeps each segment color' {
        # One record may mix colors (for example the critical-file summary);
        # the console renderer wraps it like the plain formatter while each
        # segment keeps its own color.
        $yellow = ' BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB'
        $segments = @(
            [pscustomobject]@{ Text = '  Name: '; Color = 'Red' },
            [pscustomobject]@{ Text = 'AAAA'; Color = 'Green' },
            [pscustomobject]@{ Text = $yellow; Color = 'Yellow' },
            [pscustomobject]@{ Text = ' CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC'; Color = 'Red' }
        )
        $lines = @(Format-ConsoleSegments -Segments $segments -Prefix '[12:00:00] [WARN] ' -PrefixColor 'Yellow' -Width 40)

        $lines.Count | Should -BeGreaterThan 1
        $flat = @($lines | ForEach-Object { $_.ToArray() })
        ($flat | Where-Object { $_.Color -eq 'Green' }).Text | Should -Be 'AAAA'
        # The continuation pads share the prefix color, so count the segment's
        # own characters instead of comparing the joined text.
        (((@($flat | Where-Object { $_.Color -eq 'Yellow' }) | ForEach-Object { $_.Text }) -join '') -replace '[^B]', '').Length | Should -Be $yellow.Trim().Length
        foreach ($line in $lines) {
            $length = ($line | ForEach-Object { $_.Text.Length } | Measure-Object -Sum).Sum
            $length | Should -BeLessOrEqual 39
        }
        for ($i = 1; $i -lt $lines.Count; $i++) {
            (($lines[$i] | ForEach-Object { $_.Text }) -join '') | Should -Match '^ {18}\s*\S'
        }
    }

    It 'Falls back to one line instead of throwing or spinning on a very narrow console' {
        # Measured before the guard: width 10 threw (negative Substring
        # length) and width 19 never finished. The host wraps instead.
        $segments = @(
            [pscustomobject]@{ Text = '  Name: '; Color = 'Red' },
            [pscustomobject]@{ Text = 'AAAA'; Color = 'Green' }
        )
        foreach ($width in @(10, 19)) {
            $lines = @(Format-ConsoleSegments -Segments $segments -Prefix '[12:00:00] [WARN] ' -PrefixColor 'Yellow' -Width $width)
            $lines.Count | Should -Be 1
            (($lines[0] | ForEach-Object { $_.Text }) -join '') | Should -Be ('[12:00:00] [WARN] ' + '  Name: ' + 'AAAA')
        }
    }

    It 'Pre-wraps the prompt at word boundaries and keeps the last chunk open' {
        $savedWidth = Get-Item -Path 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        $script:CapturedLines = New-Object System.Collections.Generic.List[object]
        try {
            function Get-ConsoleWidth { 40 }
            function Write-Host {
                param([Parameter(Position = 0)][string]$Message, [Parameter(ValueFromRemainingArguments = $true)]$Rest, [switch]$NoNewline, [string]$ForegroundColor)
                $script:CapturedLines.Add([pscustomobject]@{ Text = [string]$Message; NoNewline = [bool]$NoNewline })
            }
            $prompt = 'Create this backup at the dated folder before installation? [Y/N] (Enter=Yes, Backspace=No)'
            Write-NightlyPrompt -Prompt $prompt

            $script:CapturedLines.Count | Should -BeGreaterThan 1
            @($script:CapturedLines | Where-Object { $_.Text.Length -gt 39 }).Count | Should -Be 0
            @($script:CapturedLines | Where-Object { $_.NoNewline }).Count | Should -Be 1
            $script:CapturedLines[$script:CapturedLines.Count - 1].NoNewline | Should -BeTrue
            (($script:CapturedLines | ForEach-Object { $_.Text }) -join ' ') | Should -BeExactly $prompt
        } finally {
            if ($null -ne $savedWidth) { Set-Item -Path 'Function:\Get-ConsoleWidth' -Value $savedWidth.ScriptBlock -Force }
            else { Remove-Item 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue }
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Keeps consent introductions on the record path after the blank separator' {
        # Regression (run of 15 December 2026, 22:47): after a WARN record and
        # a blank separator the close-consent guidance was written with raw
        # Write-Host flush to column 0 (and never reached the log), so its
        # wrapped lines read as new records. The guidance is a logged WARN
        # record now; only the prompt and its Auto-mode answer stay at
        # column 0, the prompt pre-wrapped at word boundaries.
        $fn = @($script:Ast.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Write-Log'
        }, $true))[0]
        $fn | Should -Not -BeNullOrEmpty
        $savedWriteLog = Get-Item -Path 'Function:\Write-Log' -ErrorAction SilentlyContinue
        Invoke-Expression $fn.Extent.Text
        $savedLog = $script:LogFile
        $savedEncoding = $script:LogEncoding
        $savedWidth = Get-Item -Path 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue
        $savedHost = Get-Item -Path 'Function:\Write-Host' -ErrorAction SilentlyContinue
        $script:CapturedLines = New-Object System.Collections.Generic.List[object]
        try {
            function Get-ConsoleWidth { 40 }
            function Write-Host {
                param([Parameter(Position = 0)][string]$Message, [Parameter(ValueFromRemainingArguments = $true)]$Rest, [switch]$NoNewline, [string]$ForegroundColor)
                $script:CapturedLines.Add([pscustomobject]@{ Text = [string]$Message; NoNewline = [bool]$NoNewline })
            }
            $script:LogFile = Join-Path $TestDrive 'brave-consent.log'
            $script:LogEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
            [System.IO.File]::WriteAllText($script:LogFile, '', $script:LogEncoding)
            $script:NightlyAutoMode = $true

            $script:CloseAnswer = $null
            $script:CloseAnswer = Read-NightlyCloseConsent

            $script:CloseAnswer | Should -BeTrue
            $texts = @($script:CapturedLines | ForEach-Object { $_.Text })
            # Blank separator first, then the three WARN records, the prompt,
            # its answer, and the logged Auto-mode acceptance.
            $texts[0] | Should -BeExactly ''
            @($texts | Where-Object { $_ -match '^\[\d{2}:\d{2}:\d{2}\] \[WARN\] ' }).Count | Should -Be 3
            @($texts | Where-Object { $_ -match '^(Brave Nightly is open or|The updater needs|Other Brave channels)' }).Count | Should -Be 0
            @($texts | Where-Object { $_.Length -gt 39 }).Count | Should -Be 0

            $promptIndex = -1
            for ($i = 0; $i -lt $texts.Count; $i++) {
                if ($texts[$i] -match '^May I close Brave Nightly') { $promptIndex = $i; break }
            }
            $promptIndex | Should -BeGreaterThan 1
            for ($i = 1; $i -lt $promptIndex; $i++) {
                if ($texts[$i] -match '^\[\d{2}:\d{2}:\d{2}\] \[WARN\] ') { continue }
                $texts[$i] | Should -Match '^ {18}\S'
            }
            $answerIndex = $promptIndex
            while ($answerIndex -lt $texts.Count -and $texts[$answerIndex] -ne ': Yes (Auto mode)') { $answerIndex++ }
            $answerIndex | Should -BeLessThan $texts.Count
            for ($i = $answerIndex + 1; $i -lt $texts.Count; $i++) {
                if ($texts[$i] -match '^\[\d{2}:\d{2}:\d{2}\] ') { continue }
                $texts[$i] | Should -Match '^ {11}\S'
            }

            $logLines = [System.IO.File]::ReadAllLines($script:LogFile)
            $logLines.Count | Should -Be 4
            ($logLines -join "`n") | Should -Match 'Brave Nightly is open or a related'
            ($logLines -join "`n") | Should -Match 'The updater needs it closed'
            ($logLines -join "`n") | Should -Match 'Other Brave channels'
            ($logLines -join "`n") | Should -Match 'Auto mode accepted the default answer for: May I close Brave Nightly'
        } finally {
            $script:NightlyAutoMode = $false
            $script:LogFile = $savedLog
            $script:LogEncoding = $savedEncoding
            if ($null -ne $savedWidth) { Set-Item -Path 'Function:\Get-ConsoleWidth' -Value $savedWidth.ScriptBlock -Force }
            else { Remove-Item 'Function:\Get-ConsoleWidth' -ErrorAction SilentlyContinue }
            if ($null -ne $savedWriteLog) { Set-Item -Path 'Function:\Write-Log' -Value $savedWriteLog.ScriptBlock -Force }
            if ($null -ne $savedHost) { Set-Item -Path 'Function:\Write-Host' -Value $savedHost.ScriptBlock -Force }
            else { Remove-Item 'Function:\Write-Host' -ErrorAction SilentlyContinue }
        }
    }

    It 'Routes every consent introduction through Write-Log, never raw Write-Host' {
        $script:Text | Should -Not -Match "Write-Host \(T 'Brave Nightly is open or"
        $script:Text | Should -Not -Match "Write-Host \(T 'The updater needs it closed"
        $script:Text | Should -Not -Match "Write-Host \(T 'Other Brave channels"
        $script:Text | Should -Not -Match "Write-Host \(T 'A dated copy of your user profile"
        $script:Text | Should -Not -Match "Write-Host \(T 'The update is complete and the installed version"
        $script:Text | Should -Not -Match "Write-Host \(T 'Deleting it is permanent"
        $script:Text | Should -Not -Match "Write-Host \(T 'Press Y or Enter"
        @([regex]::Matches($script:Text, 'Write-NightlyPrompt -Prompt')).Count | Should -Be 2
    }
}

Describe 'Brave-Internal-Nightly-Updater process exit gate' {
    It 'Wait-NightlyProcessesExit returns true immediately when no process is running' {
        Mock Test-BraveNightlyRunning { return $false }
        Wait-NightlyProcessesExit -ExePath 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe' |
            Should -BeTrue
    }

    It 'Wait-NightlyProcessesExit returns false after the timeout when a process is still running' {
        Mock Test-BraveNightlyRunning { return $true }
        Wait-NightlyProcessesExit -ExePath 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe' -TimeoutSeconds 1 |
            Should -BeFalse
    }

    It 'Assert-NightlyProcessesExited returns false when a process is still running' {
        Mock Test-BraveNightlyRunning { return $true }
        Assert-NightlyProcessesExited -ExePath 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe' -TimeoutSeconds 1 |
            Should -BeFalse
    }

    It 'Assert-NightlyProcessesExited returns true when no process is running' {
        Mock Test-BraveNightlyRunning { return $false }
        Assert-NightlyProcessesExited -ExePath 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe' |
            Should -BeTrue
    }
}

Describe 'Brave-Internal-Nightly-Updater process termination' {
    BeforeEach {
        $script:Target = [pscustomobject]@{
            ExecutablePath = 'C:\BraveNightly\Application\brave.exe'
            Name           = 'brave.exe'
            ProcessId      = 4321
        }
    }

    It 'Reads the process id from CIM and fallback process objects' {
        Get-NightlyProcessId -Process ([pscustomobject]@{ ProcessId = 10 }) | Should -Be 10
        Get-NightlyProcessId -Process ([pscustomobject]@{ Id = 20 }) | Should -Be 20
        Get-NightlyProcessId -Process $null | Should -Be 0
    }

    It 'Keeps the orderly close brief before forcing' {
        # A browser that ignores the window close is terminated after a short
        # wait instead of holding the update for 15 seconds; the orderly close
        # stays first so the profile is not torn mid-write.
        $script:BrowserGracefulCloseSeconds | Should -Be 3
        $script:BrowserProcessPollMilliseconds | Should -Be 200
        $script:Text | Should -Match '\[int\]\$GracefulTimeoutSeconds = \$script:BrowserGracefulCloseSeconds'
        $script:Text | Should -Match 'Start-Sleep -Milliseconds \$script:BrowserProcessPollMilliseconds'
    }

    It 'Does nothing when no Nightly process is running' {
        Mock Get-BraveNightlyProcesses { return @() }
        Mock Stop-Process { param([int[]]$Id, [switch]$Force) throw 'Stop-Process must not be called' }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath
        $result.Stopped | Should -BeTrue
        $result.AlreadyStopped | Should -BeTrue
        Should -Invoke Stop-Process -Times 0 -Exactly
    }

    It 'Closes the main window gracefully before forcing anything' {
        $script:CloseCalled = $false
        $script:Process = [pscustomobject]@{ Id = 4321 }
        $script:Process | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value {
            $script:CloseCalled = $true
            return $true
        }
        Mock Get-BraveNightlyProcesses { return @($script:Target) }
        Mock Get-Process {
            if (-not $script:CloseCalled) { return $script:Process }
            return $null
        }
        Mock Stop-Process { param([int[]]$Id, [switch]$Force) throw 'Stop-Process must not be called on a graceful close' }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath
        $result.Stopped | Should -BeTrue
        $result.Forced | Should -BeFalse
        $script:CloseCalled | Should -BeTrue
        Should -Invoke Stop-Process -Times 0 -Exactly
    }

    It 'Forces only after the grace period when the window close is not honoured' {
        $script:ListingCalls = 0
        $script:Process = [pscustomobject]@{ Id = 4321 }
        $script:Process | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value { return $false }
        Mock Get-BraveNightlyProcesses {
            $script:ListingCalls++
            if ($script:ListingCalls -eq 1) { return @($script:Target) }
            return @()
        }
        Mock Get-Process { return $script:Process }
        Mock Stop-Process { param([int[]]$Id, [switch]$Force) $script:StoppedIds = @($Id) }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath -GracefulTimeoutSeconds 0 -ForceTimeoutSeconds 0
        $result.Stopped | Should -BeTrue
        $result.Forced | Should -BeTrue
        ($script:StoppedIds -join ',') | Should -Be '4321'
        Should -Invoke Stop-Process -Times 1 -Exactly
    }

    It 'Orders the browser root before its helper processes' {
        $root = [pscustomobject]@{ ProcessId = 5000; ParentProcessId = 400 }
        $first = [pscustomobject]@{ ProcessId = 5001; ParentProcessId = 5000 }
        $second = [pscustomobject]@{ ProcessId = 5002; ParentProcessId = 5000 }
        $orphan = [pscustomobject]@{ ProcessId = 5003; ParentProcessId = 4999 }

        ((Get-NightlyProcessTreeOrder -Processes @($second, $first, $root, $orphan) -ProcessIds @(5002, 5001, 5000, 5003)) -join ',') |
            Should -Be '5000,5003,5002,5001'
    }

    It 'Terminates only the main browser process in one call and lets helpers exit' {
        $root = [pscustomobject]@{
            ProcessId      = 5000
            ParentProcessId = 400
            ExecutablePath = $script:Target.ExecutablePath
            Name           = 'brave.exe'
            CommandLine    = '"C:\BraveNightly\Application\brave.exe"'
        }
        $helper = [pscustomobject]@{
            ProcessId      = 5001
            ParentProcessId = 5000
            ExecutablePath = $script:Target.ExecutablePath
            Name           = 'brave.exe'
            CommandLine    = '"C:\BraveNightly\Application\brave.exe" --type=renderer'
        }
        $script:Process = [pscustomobject]@{ Id = 5000 }
        $script:Process | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value { return $false }
        $script:ListingCalls = 0
        Mock Get-BraveNightlyProcesses {
            $script:ListingCalls++
            if ($script:ListingCalls -eq 1) { return @($helper, $root) }
            return @()
        }
        Mock Get-Process { return $script:Process }
        $script:BatchIds = @()
        Mock Stop-Process { param([int[]]$Id, [switch]$Force) $script:BatchIds = @($Id) }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath -GracefulTimeoutSeconds 0 -ForceTimeoutSeconds 5

        $result.Stopped | Should -BeTrue
        $result.Forced | Should -BeTrue
        Should -Invoke Stop-Process -Times 1 -Exactly
        ($script:BatchIds -join ',') | Should -Be '5000'
    }

    It 'Chooses browser roots from command lines and ignores crashpad helpers' {
        $root = [pscustomobject]@{
            ProcessId = 6000; ParentProcessId = 400
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe"'
        }
        $renderer = [pscustomobject]@{
            ProcessId = 6001; ParentProcessId = 6000
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe" --type=renderer'
        }
        $utility = [pscustomobject]@{
            ProcessId = 6002; ParentProcessId = 6000
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe" --type=utility --utility-sub-type=network.mojom.NetworkService'
        }
        $crashpad = [pscustomobject]@{
            ProcessId = 6003; ParentProcessId = 6000
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe" --type=crashpad-handler "--database=C:\Users\Test\AppData\Local\BraveNightly\Crashpad"'
        }

        ((Get-NightlyBrowserRootIds -Processes @($renderer, $crashpad, $utility, $root) -ProcessIds @(6001, 6003, 6002, 6000) -ExePath $script:Target.ExecutablePath) -join ',') |
            Should -Be '6000'
        (Test-NightlyCrashpadProcess -Process $crashpad) | Should -BeTrue
        (Test-NightlyCrashpadProcess -Process $root) | Should -BeFalse
    }

    It 'Detects crashpad by executable name as well as by command line' {
        $byName = [pscustomobject]@{
            ExecutablePath = 'C:\BraveNightly\Application\brave_crashpad_handler.exe'
            Name = 'brave_crashpad_handler.exe'
        }
        $byCommand = [pscustomobject]@{
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'
            CommandLine = '"C:\BraveNightly\Application\brave.exe" --type=crashpad-handler'
        }
        $browserRoot = [pscustomobject]@{ ExecutablePath = $script:Target.ExecutablePath; Name = 'brave.exe' }
        (Test-NightlyCrashpadProcess -Process $byName) | Should -BeTrue
        (Test-NightlyCrashpadProcess -Process $byCommand) | Should -BeTrue
        (Test-NightlyCrashpadProcess -Process $browserRoot) | Should -BeFalse
    }

    It 'Terminates only a crash handler helper that stays open after the browser closes' {
        $root = [pscustomobject]@{
            ProcessId = 7000; ParentProcessId = 400
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe"'
        }
        $crashpad = [pscustomobject]@{
            ProcessId = 7001; ParentProcessId = 7000
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe" --type=crashpad-handler "--database=C:\Users\Test\AppData\Local\BraveNightly\Crashpad"'
        }
        $script:RootClosed = $false
        $script:CrashStopped = $false
        $script:RootProcess = [pscustomobject]@{ Id = 7000 }
        $script:RootProcess | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value {
            $script:RootClosed = $true
            return $true
        }
        $script:ListingCalls = 0
        Mock Get-BraveNightlyProcesses {
            $script:ListingCalls++
            if ($script:ListingCalls -eq 1) { return @($crashpad, $root) }
            return @()
        }
        Mock Get-Process {
            param([int[]]$Id)
            $processId = 0
            if (@($Id).Count -gt 0) { $processId = [int]@($Id)[0] }
            if ($processId -eq 7000) {
                if ($script:RootClosed) { return $null }
                return $script:RootProcess
            }
            if ($processId -eq 7001) {
                if ($script:CrashStopped) { return $null }
                return [pscustomobject]@{ Id = 7001 }
            }
            return $null
        }
        $script:BatchIds = @()
        Mock Stop-Process {
            param([int[]]$Id, [switch]$Force)
            $script:BatchIds = @($Id)
            if ($script:BatchIds -contains 7001) { $script:CrashStopped = $true }
        }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath -GracefulTimeoutSeconds 5 -ForceTimeoutSeconds 0

        $result.Stopped | Should -BeTrue
        $result.Forced | Should -BeTrue
        Should -Invoke Stop-Process -Times 1 -Exactly
        ($script:BatchIds -join ',') | Should -Be '7001'
    }

    It 'Terminates surviving helper processes in one batch when the main process is already gone' {
        $root = [pscustomobject]@{
            ProcessId = 8000; ParentProcessId = 400
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe"'
        }
        $helper = [pscustomobject]@{
            ProcessId = 8001; ParentProcessId = 8000
            ExecutablePath = $script:Target.ExecutablePath
            Name = 'brave.exe'; CommandLine = '"C:\BraveNightly\Application\brave.exe" --type=renderer'
        }
        $script:ListingCalls = 0
        Mock Get-BraveNightlyProcesses {
            $script:ListingCalls++
            if ($script:ListingCalls -eq 1) { return @($root, $helper) }
            return @()
        }
        Mock Get-Process {
            param([int[]]$Id)
            $processId = 0
            if (@($Id).Count -gt 0) { $processId = [int]@($Id)[0] }
            if ($processId -eq 8001) { return [pscustomobject]@{ Id = 8001 } }
            return $null
        }
        $script:BatchIds = @()
        Mock Stop-Process { param([int[]]$Id, [switch]$Force) $script:BatchIds = @($Id) }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath -GracefulTimeoutSeconds 0 -ForceTimeoutSeconds 0

        $result.Stopped | Should -BeTrue
        $result.Forced | Should -BeTrue
        Should -Invoke Stop-Process -Times 1 -Exactly
        ($script:BatchIds -join ',') | Should -Be '8001'
    }

    It 'Reports a surviving process instead of claiming success' {
        $script:Process = [pscustomobject]@{ Id = 4321 }
        $script:Process | Add-Member -MemberType ScriptMethod -Name CloseMainWindow -Value { return $false }
        Mock Get-BraveNightlyProcesses { return @($script:Target) }
        Mock Get-Process { return $script:Process }
        Mock Stop-Process { param([int[]]$Id, [switch]$Force) }

        $result = Stop-BraveNightlyProcesses -ExePath $script:Target.ExecutablePath -GracefulTimeoutSeconds 0 -ForceTimeoutSeconds 0

        $result.Stopped | Should -BeFalse
        $result.Forced | Should -BeTrue
        Should -Invoke Stop-Process -Times 1 -Exactly
    }

    It 'Reopens Brave with the captured profile path' {
        Mock Test-BraveNightlyRunning { return $false }
        $script:Started = $null
        Mock Start-Process {
            param([string]$FilePath, [string]$ArgumentList)
            $script:Started = [pscustomobject]@{ FilePath = $FilePath; ArgumentList = $ArgumentList }
        }

        $profilePath = 'C:\Users\Test\AppData\Local\BraveSoftware\Brave-Browser-Nightly\User Data'
        (Start-BraveNightly -ExePath $script:Target.ExecutablePath -ProfilePath $profilePath) | Should -BeTrue
        $script:Started.FilePath | Should -Be $script:Target.ExecutablePath
        $script:Started.ArgumentList | Should -Be ('--user-data-dir="' + $profilePath + '"')
    }

    It 'Trims a trailing separator so it cannot escape the closing quote' {
        # Measured with CommandLineToArgvW: '--user-data-dir="C:\x\"' parses as
        # '--user-data-dir=C:\x"' because the backslash escapes the quote.
        Mock Test-BraveNightlyRunning { return $false }
        $script:Started = $null
        Mock Start-Process {
            param([string]$FilePath, [string]$ArgumentList)
            $script:Started = [pscustomobject]@{ FilePath = $FilePath; ArgumentList = $ArgumentList }
        }

        $profilePath = 'C:\Users\Test\AppData\Local\BraveSoftware\Brave-Browser-Nightly\User Data\'
        (Start-BraveNightly -ExePath $script:Target.ExecutablePath -ProfilePath $profilePath) | Should -BeTrue
        $script:Started.ArgumentList | Should -Be '--user-data-dir="C:\Users\Test\AppData\Local\BraveSoftware\Brave-Browser-Nightly\User Data"'
        $script:Started.ArgumentList | Should -Not -Match '\\"$'
    }

    It 'Does not start a second instance when Brave is already running' {
        Mock Test-BraveNightlyRunning { return $true }
        Mock Start-Process { throw 'Start-Process must not be called' }

        (Start-BraveNightly -ExePath $script:Target.ExecutablePath -ProfilePath $null) | Should -BeFalse
        Should -Invoke Start-Process -Times 0 -Exactly
    }
}

Describe 'Brave-Internal-Nightly-Updater profile path detection' {
    BeforeEach {
        $script:MainExe = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
        $script:UserDataRoot = 'C:\Users\Test\AppData\Local\BraveSoftware\Brave-Browser-Nightly\User Data'
        $script:Processes = @()
        Mock Get-NightlyLocalAppData { return 'C:\Users\Test\AppData\Local' }
        # Get-CimInstance exists only on Windows; the stub keeps the mock
        # resolvable on the Linux CI runners.
        function Get-CimInstance { param([string]$ClassName, [string]$Filter) $script:Processes }
        Mock Get-CimInstance { return $script:Processes }
    }

    It 'Reads a quoted whole-token user-data-dir without truncating at the space' {
        $script:Processes = @([pscustomobject]@{
            ExecutablePath = $script:MainExe
            CommandLine    = ('"C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe" "--user-data-dir=' + $script:UserDataRoot + '"')
        })

        (Get-BraveNightlyProfilePath -ExePath $script:MainExe) | Should -Be $script:UserDataRoot
    }

    It 'Reads a quoted value and an unquoted value' {
        $script:Processes = @([pscustomobject]@{
            ExecutablePath = $script:MainExe
            CommandLine    = ('"C:\Brave\brave.exe" --user-data-dir="C:\Custom Profile"')
        })
        (Get-BraveNightlyProfilePath -ExePath $script:MainExe) | Should -Be 'C:\Custom Profile'

        $script:Processes = @([pscustomobject]@{
            ExecutablePath = $script:MainExe
            CommandLine    = ('"C:\Brave\brave.exe" --user-data-dir=C:\Custom')
        })
        (Get-BraveNightlyProfilePath -ExePath $script:MainExe) | Should -Be 'C:\Custom'
    }

    It 'Ignores helper processes and falls back to the default profile' {
        $script:Processes = @(
            [pscustomobject]@{
                ExecutablePath = $script:MainExe
                CommandLine    = ('"C:\Brave\brave.exe" --no-startup-window')
            },
            [pscustomobject]@{
                ExecutablePath = $script:MainExe
                CommandLine    = ('"C:\Brave\brave.exe" --type=crashpad-handler "--user-data-dir=C:\Elsewhere\User Data"')
            }
        )

        (Get-BraveNightlyProfilePath -ExePath $script:MainExe) | Should -Be $script:UserDataRoot
    }

    It 'Takes the main process path when a helper carries a different one' {
        $script:Processes = @(
            [pscustomobject]@{
                ExecutablePath = $script:MainExe
                CommandLine    = ('"C:\Brave\brave.exe" --user-data-dir="C:\Custom Profile"')
            },
            [pscustomobject]@{
                ExecutablePath = $script:MainExe
                CommandLine    = ('"C:\Brave\brave.exe" --type=renderer --user-data-dir="C:\Other Profile"')
            }
        )

        (Get-BraveNightlyProfilePath -ExePath $script:MainExe) | Should -Be 'C:\Custom Profile'
    }

    It 'Stops when two main processes name different profile paths' {
        $script:Processes = @(
            [pscustomobject]@{
                ExecutablePath = $script:MainExe
                CommandLine    = ('"C:\Brave\brave.exe" --user-data-dir="C:\One"')
            },
            [pscustomobject]@{
                ExecutablePath = $script:MainExe
                CommandLine    = ('"C:\Brave\brave.exe" --user-data-dir="C:\Two"')
            }
        )

        (Get-NightlyExit { Get-BraveNightlyProfilePath -ExePath $script:MainExe }) | Should -Be 8
    }
}

Describe 'Brave-Internal-Nightly-Updater safety contracts' {
    It 'Rejects silent installers and reports the full interactive type' {
        $script:Text | Should -Match "(?i)silent'"
        $script:Text | Should -Match "A silent installer was offered"
        $script:Text | Should -Match 'silent installers are rejected and never run'
        $script:Text | Should -Match 'silent packages are rejected'
        # The only accepted asset is the full interactive standalone installer.
        $script:Text | Should -Match '\$script:AssetName = ''BraveBrowserStandaloneNightlySetup\.exe'''
        # The installer is started with exactly the five named parameters and
        # no argument list, so no silent switch can reach it.
        $startBlock = [regex]::Match($script:Text, '(?s)Start-Process\s*`?\s*\r?\n\s*-FilePath \$InstallerPath.*?\r?\n\s*\} catch \{').Value
        $startBlock | Should -Not -BeNullOrEmpty
        $startBlock | Should -Not -Match '(?i)ArgumentList|silent|verysilent|suppressmsgboxes'
    }

    It 'Keeps the full backup in Full-Backup and rotates to the newest copy' {
        $script:Text | Should -Match '\$script:ToolDataFolderName = ''BraveInternalNightlyUpdater'''
        $script:Text | Should -Match '\$script:FullBackupFolderName = ''Full-Backup'''
        $fullBackupRoot = [regex]::Match($script:Text, '(?s)function Get-NightlyFullBackupRoot \{.*?\r?\n\}').Value
        $fullBackupRoot | Should -Match '\$script:ToolDataFolderName'
        $fullBackupRoot | Should -Match '\$script:FullBackupFolderName'
        $script:Text | Should -Not -Match '[\\/]Backups[''"]'
        $script:Text | Should -Match 'function Remove-OldNightlyBackups'
        $createdIndex = $script:Text.IndexOf('if ($backup.Created) {')
        $rotateIndex = $script:Text.IndexOf('Remove-OldNightlyBackups -BackupRoot', $createdIndex)
        $createdIndex | Should -BeGreaterThan 0
        $rotateIndex | Should -BeGreaterThan $createdIndex
        # Rotation touches only timestamped UserData_* folders.
        $script:BackupFolderPattern | Should -Be '^UserData_\d{8}_\d{6}(_\d+)?$'
        ([regex]::Matches($script:Text, '-cnotmatch \$script:BackupFolderPattern')).Count | Should -Be 2
    }

    It 'Keeps a partial backup, reports its skipped list and never rotates on it' {
        $createdIndex = $script:Text.IndexOf('if ($backup.Created) {')
        $partialIndex = $script:Text.IndexOf('if ($backup.Partial) {', $createdIndex)
        $rotateIndex = $script:Text.IndexOf('Remove-OldNightlyBackups -BackupRoot', $createdIndex)
        $partialIndex | Should -BeGreaterThan $createdIndex
        $rotateIndex | Should -BeGreaterThan $partialIndex
        $script:Text | Should -Match 'Partial backup location: '
        $script:Text | Should -Match 'Skipped files are listed in: '
        $script:Text | Should -Match '_Updater-SkippedFiles\.txt'
        $script:Text | Should -Match 'function Get-NightlyBackupFileHash'
        # The destination file is verified against the source by SHA-256 and the
        # destination is not trusted on file count alone.
        $script:Text | Should -Match 'SHA-256 verification failed'
        $script:Text | Should -Match 'RetryDelayMilliseconds'
        $script:Text | Should -Match 'MethodInvocationException'
    }

    It 'Backs up the profile only after the close consent and termination' {
        $consentIndex = $script:Text.IndexOf('if (-not (Read-NightlyCloseConsent))')
        $stopIndex = $script:Text.IndexOf('Stop-BraveNightlyProcesses -ExePath $installed.ExePath')
        $backupIndex = $script:Text.IndexOf('Copy-BraveNightlyProfileBackup -ProfilePath')
        $consentIndex | Should -BeGreaterThan 0
        $stopIndex | Should -BeGreaterThan $consentIndex
        $backupIndex | Should -BeGreaterThan $stopIndex
    }

    It 'Backs up the six critical profile files and verifies them by SHA-256' {
        foreach ($name in @('Bookmarks', 'Bookmarks\.bak', 'Favicons', 'Favicons-journal', 'Preferences', 'Secure Preferences')) {
            $script:Text | Should -Match ("'{0}'" -f $name)
        }
        $script:Text | Should -Match '\$script:TempBackupFolderName = ''Temp-Backup'''
        $criticalBackupRoot = [regex]::Match($script:Text, '(?s)function Get-NightlyCriticalBackupRoot \{.*?\r?\n\}').Value
        $criticalBackupRoot | Should -Match '\$script:ToolDataFolderName'
        $criticalBackupRoot | Should -Match '\$script:TempBackupFolderName'
        $script:Text | Should -Match 'function Copy-NightlyCriticalFiles'
        $script:Text | Should -Match 'function Test-NightlyCriticalFilesUnchanged'
        $script:Text | Should -Match 'Get-FileHash -LiteralPath \$sourcePath -Algorithm SHA256'
        # Verification happens after the install succeeded and before the cache is cleared.
        $installIndex = $script:Text.IndexOf('Update completed: ')
        $verifyIndex = $script:Text.IndexOf('Complete-NightlyPostInstallVerification -ExePath $installed.ExePath', $installIndex)
        $cacheIndex = $script:Text.IndexOf('Clear-NightlyCache', $installIndex)
        $installIndex | Should -BeGreaterThan 0
        $verifyIndex | Should -BeGreaterThan $installIndex
        $cacheIndex | Should -BeGreaterThan $verifyIndex
    }

    It 'Deletes the temporary critical-file copy only after a verified check' {
        $verifyIndex = $script:Text.IndexOf('if ($criticalCheck.Verified) {')
        $removeIndex = $script:Text.IndexOf('Remove-NightlyCriticalBackup -Root', $verifyIndex)
        $warnIndex = $script:Text.IndexOf('could not be proven unchanged', $verifyIndex)
        $verifyIndex | Should -BeGreaterThan 0
        $removeIndex | Should -BeGreaterThan $verifyIndex
        $warnIndex | Should -BeGreaterThan $removeIndex
        # The temporary copy is never removed on the failure path.
        $script:Text | Should -Match 'the temporary backup was kept for manual comparison'
    }

    It 'Waits for process exit before the backup and never cancels a finished install' {
        $backupIndex = $script:Text.IndexOf('Copy-BraveNightlyProfileBackup -ProfilePath')
        $gateIndex = $script:Text.IndexOf('Assert-NightlyProcessesExited -ExePath $installed.ExePath')
        $installIndex = $script:Text.IndexOf('Update completed: ')
        $verifyIndex = $script:Text.IndexOf('Complete-NightlyPostInstallVerification -ExePath $installed.ExePath', $installIndex)
        $cacheIndex = $script:Text.IndexOf('Clear-NightlyCache', $installIndex)
        $gateIndex | Should -BeGreaterThan 0
        $gateIndex | Should -BeLessThan $backupIndex
        $verifyIndex | Should -BeGreaterThan $installIndex
        $cacheIndex | Should -BeGreaterThan $verifyIndex

        # The installer starts the browser by itself, so this window may not
        # cancel the run or reuse the fatal pre-install gate.
        $window = $script:Text.Substring($installIndex, $cacheIndex - $installIndex)
        $window | Should -Not -Match 'ExitCancelled'
        $window | Should -Not -Match 'Assert-NightlyProcessesExited'
    }

    It 'Logs a post-install check marker before waiting for the browser state' {
        $installIndex = $script:Text.IndexOf('Update completed: ')
        $markerIndex = $script:Text.IndexOf('Checking post-install browser state and critical profile files.', $installIndex)
        $verifyIndex = $script:Text.IndexOf('Complete-NightlyPostInstallVerification -ExePath $installed.ExePath', $installIndex)
        $markerIndex | Should -BeGreaterThan $installIndex
        $verifyIndex | Should -BeGreaterThan $markerIndex
        $script:Text | Should -Match 'Kurulum sonrası tarayıcı durumu ve mühim profil dosyaları denetleniyor\.'
    }
}

Describe 'Brave-Internal-Nightly-Updater backup rotation and critical files' {
    It 'Places the full backup under Full-Backup with a timestamped folder' {
        Mock Get-NightlyLocalAppData { return $TestDrive }
        $path = Get-BraveNightlyBackupPath -ProfilePath (Join-Path $TestDrive 'profile') -Timestamp (Get-Date '2026-12-09T10:00:00')
        $path | Should -Match 'Full-Backup'
        $path | Should -Match 'UserData_20261209_100000'
    }

    It 'Rotates only timestamped UserData folders and keeps the new backup' {
        $root = Join-Path $TestDrive 'Full-Backup'
        $old = Join-Path $root 'UserData_20260101_000000'
        $current = Join-Path $root 'UserData_20260102_000000'
        $foreign = Join-Path $root 'KeepMe_20260101_000000'
        foreach ($dir in @($old, $current, $foreign)) {
            $null = New-Item -ItemType Directory -Path $dir -Force
        }
        $file = Join-Path $root 'notes.txt'
        Set-Content -LiteralPath $file -Value 'keep'

        Remove-OldNightlyBackups -BackupRoot $root -CurrentDestination $current

        Test-Path -LiteralPath $old | Should -BeFalse
        Test-Path -LiteralPath $current | Should -BeTrue
        Test-Path -LiteralPath $foreign | Should -BeTrue
        Test-Path -LiteralPath $file | Should -BeTrue
    }

    It 'Refuses to rotate when the current backup is unknown' {
        # An empty current destination matches every timestamped folder; the
        # guard keeps the whole set instead of deleting it.
        $root = Join-Path $TestDrive 'Full-Backup-Guard'
        $old = Join-Path $root 'UserData_20260101_000000'
        $newer = Join-Path $root 'UserData_20260102_000000'
        foreach ($dir in @($old, $newer)) { $null = New-Item -ItemType Directory -Path $dir -Force }

        Remove-OldNightlyBackups -BackupRoot $root -CurrentDestination ''

        Test-Path -LiteralPath $old | Should -BeTrue
        Test-Path -LiteralPath $newer | Should -BeTrue
    }

    It 'Deletes only the timestamped full backup this run created' {
        Mock Get-NightlyLocalAppData { return $TestDrive }
        $root = Join-Path (Join-Path $TestDrive 'BraveInternalNightlyUpdater') 'Full-Backup'
        $target = Join-Path $root 'UserData_20261210_101010'
        $foreign = Join-Path $root 'KeepMe_20261210_101010'
        foreach ($dir in @($target, $foreign)) {
            $null = New-Item -ItemType Directory -Path $dir -Force
        }
        Set-Content -LiteralPath (Join-Path $target 'Bookmarks') -Value 'bookmark-data'
        $outside = Join-Path $TestDrive 'UserData_20261210_101010'
        $null = New-Item -ItemType Directory -Path $outside -Force

        (Remove-NightlyFullBackup -Destination $target).Removed | Should -BeTrue
        Test-Path -LiteralPath $target | Should -BeFalse

        (Remove-NightlyFullBackup -Destination $foreign).Removed | Should -BeFalse
        Test-Path -LiteralPath $foreign | Should -BeTrue

        (Remove-NightlyFullBackup -Destination $outside).Removed | Should -BeFalse
        Test-Path -LiteralPath $outside | Should -BeTrue
    }

    It 'Refuses an empty or missing full backup path' {
        Mock Get-NightlyLocalAppData { return $TestDrive }
        (Remove-NightlyFullBackup -Destination '').Removed | Should -BeFalse
        (Remove-NightlyFullBackup -Destination (Join-Path $TestDrive 'BraveInternalNightlyUpdater\Full-Backup\UserData_20990101_000000')).Removed | Should -BeFalse
    }

    It 'Rejects a silent asset even when it is the exact requested name' {
        $silent = New-NightlyAsset -Name 'BraveBrowserStandaloneSilentNightlySetup.exe'
        $release = New-NightlyRelease -Assets @($silent)
        $exit = Get-NightlyExit {
            Select-NightlyInstallerAsset -Release $release -Version '1.103.9' -AssetName 'BraveBrowserStandaloneSilentNightlySetup.exe'
        }
        $exit | Should -Be 4
    }

    It 'Copies the critical files, records SHA-256 and proves them unchanged' {
        $profilePath = Join-Path $TestDrive 'profile'
        $defaultDir = Join-Path $profilePath 'Default'
        $null = New-Item -ItemType Directory -Path $defaultDir -Force
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Value 'bookmark-data'
        Set-Content -LiteralPath (Join-Path $defaultDir 'Preferences') -Value 'prefs-data'
        Mock Get-NightlyLocalAppData { return $TestDrive }

        $manifest = Copy-NightlyCriticalFiles -ProfilePath $profilePath
        $manifest | Should -HaveCount 6

        $bookmarks = $manifest | Where-Object Name -eq 'Bookmarks'
        $bookmarks.ExistedBefore | Should -BeTrue
        $bookmarks.Sha256 | Should -Be (Get-FileHash -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Algorithm SHA256).Hash
        Test-Path -LiteralPath $bookmarks.BackupPath | Should -BeTrue

        $absent = $manifest | Where-Object Name -eq 'Bookmarks.bak'
        $absent.ExistedBefore | Should -BeFalse

        $check = Test-NightlyCriticalFilesUnchanged -Manifest $manifest
        $check.Verified | Should -BeTrue
        $check.Problems | Should -BeNullOrEmpty
    }

    It 'Rejects a critical-file copy whose content differs from the source' {
        $profilePath = Join-Path $TestDrive 'profile-mismatch'
        $defaultDir = Join-Path $profilePath 'Default'
        $null = New-Item -ItemType Directory -Path $defaultDir -Force
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Value 'source'
        Mock Get-NightlyLocalAppData { return $TestDrive }
        Mock Get-FileHash {
            param($LiteralPath, $Algorithm)
            if ($LiteralPath -like '*Temp-Backup*') { return [pscustomobject]@{ Hash = ('B' * 64) } }
            return [pscustomobject]@{ Hash = ('A' * 64) }
        }

        $manifest = Copy-NightlyCriticalFiles -ProfilePath $profilePath
        $bookmarks = $manifest | Where-Object Name -eq 'Bookmarks'
        $bookmarks.Note | Should -Not -BeNullOrEmpty
        # The unverified copy is removed instead of being left as a usable backup.
        Test-Path -LiteralPath (Join-Path $TestDrive 'BraveInternalNightlyUpdater\Temp-Backup\Bookmarks') | Should -BeFalse
    }

    It 'Reports a locked critical file as unreadable instead of throwing' {
        $profilePath = Join-Path $TestDrive 'profile-locked'
        $defaultDir = Join-Path $profilePath 'Default'
        $null = New-Item -ItemType Directory -Path $defaultDir -Force
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Value 'locked-data'
        Mock Get-NightlyLocalAppData { return $TestDrive }

        $manifest = Copy-NightlyCriticalFiles -ProfilePath $profilePath
        $lock = [IO.File]::Open((Join-Path $defaultDir 'Bookmarks'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $result = Test-NightlyCriticalFilesUnchanged -Manifest $manifest
            $entry = @($result.Entries | Where-Object Name -eq 'Bookmarks')[0]
            $entry.Status | Should -Be 'unreadable'
            $result.Verified | Should -BeFalse
            $entry.Reason | Should -Not -BeNullOrEmpty
            # The method-invocation wrapper of PowerShell must not be the
            # reported reason; the inner I/O message is what helps.
            $entry.Reason | Should -Not -Match 'argument\(s\)|bağımsız değişken'
        } finally {
            $lock.Dispose()
        }
    }

    It 'Reports a changed or newly appeared critical file instead of staying silent' {
        $profilePath = Join-Path $TestDrive 'profile'
        $defaultDir = Join-Path $profilePath 'Default'
        $null = New-Item -ItemType Directory -Path $defaultDir -Force
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Value 'before'
        Mock Get-NightlyLocalAppData { return $TestDrive }

        $manifest = Copy-NightlyCriticalFiles -ProfilePath $profilePath
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Value 'changed'
        $changed = Test-NightlyCriticalFilesUnchanged -Manifest $manifest
        $changed.Verified | Should -BeFalse
        ($changed.Problems -join ' ') | Should -Match 'Bookmarks'
        # The summary carries per-file evidence: status plus size and time.
        $changedEntry = @($changed.Entries | Where-Object Name -eq 'Bookmarks')[0]
        $changedEntry.Status | Should -Be 'changed'
        $changedEntry.SizeAfter | Should -Not -Be $changedEntry.SizeBefore
        $changedEntry.ModifiedBefore | Should -Not -BeNullOrEmpty
        $changedEntry.ModifiedAfter | Should -Not -BeNullOrEmpty

        # A file that was absent before installation but exists afterwards is a change too.
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks') -Value 'before'
        Set-Content -LiteralPath (Join-Path $defaultDir 'Bookmarks.bak') -Value 'new'
        $appeared = Test-NightlyCriticalFilesUnchanged -Manifest $manifest
        $appeared.Verified | Should -BeFalse
        ($appeared.Problems -join ' ') | Should -Match 'Bookmarks\.bak'
        @($appeared.Entries | Where-Object Name -eq 'Bookmarks.bak')[0].Status | Should -Be 'appeared'
    }

    It 'Removes the temporary critical-file copy on request and clears the cache contents after the run' {
        $tempRoot = Join-Path $TestDrive 'Temp-Backup'
        $null = New-Item -ItemType Directory -Path $tempRoot -Force
        Set-Content -LiteralPath (Join-Path $tempRoot 'Preferences') -Value 'copy'

        Remove-NightlyCriticalBackup -Root $tempRoot
        Test-Path -LiteralPath $tempRoot | Should -BeFalse

        $cache = Join-Path $TestDrive 'Cache'
        $null = New-Item -ItemType Directory -Path (Join-Path $cache 'sub') -Force
        Set-Content -LiteralPath (Join-Path $cache 'installer.exe') -Value 'x'
        Set-Content -LiteralPath (Join-Path $cache 'sub\old.txt') -Value 'x'
        $originalCache = $script:CacheRoot
        $script:CacheRoot = $cache
        try {
            Clear-NightlyCache
            Test-Path -LiteralPath $cache | Should -BeTrue
            @(Get-ChildItem -LiteralPath $cache -Force) | Should -HaveCount 0
        } finally {
            $script:CacheRoot = $originalCache
        }
    }
}

Describe 'Brave-Internal-Nightly-Updater version handling' {
    It 'Normalizes the Chromium-prefixed Windows file version' {
        ConvertTo-BraveVersion '159.1.103.9' | Should -Be '1.103.9'
        ConvertTo-BraveVersion '1.103.9' | Should -Be '1.103.9'
        ConvertTo-BraveVersion '1.103.9.0' | Should -Be '1.103.9'
        ConvertTo-BraveVersion '1.103.9.5' | Should -Be '1.103.9.5'
        ConvertTo-BraveVersion 'not-a-version' | Should -BeNullOrEmpty
    }

    It 'Extracts a version prefix from metadata text' {
        Get-NightlyVersionPrefix '159.1.103.9' | Should -Be '1.103.9'
        Get-NightlyVersionPrefix '1.103.9 (Chromium 159.0.1.2)' | Should -Be '1.103.9'
        Get-NightlyVersionPrefix '' | Should -BeNullOrEmpty
    }

    It 'Compares numerically, not lexicographically' {
        Compare-NightlyVersion '1.103.10' '1.103.9' | Should -Be 1
        Compare-NightlyVersion '1.103.9' '1.103.10' | Should -Be -1
        Compare-NightlyVersion '1.103.9' '1.103.9' | Should -Be 0
        Compare-NightlyVersion 'bad' '1.103.9' | Should -BeNullOrEmpty
    }

    It 'Chooses update, current, rollback and unknown actions' {
        Get-NightlyAction '1.103.9' '1.103.10' | Should -Be 'Update'
        Get-NightlyAction '1.103.9' '1.103.9' | Should -Be 'Current'
        Get-NightlyAction '1.103.10' '1.103.9' | Should -Be 'Rollback'
        Get-NightlyAction 'bad' '1.103.9' | Should -Be 'Unknown'
    }

    It 'Accepts only a clean version response' {
        Get-NightlyVersionFromText ([char]0xFEFF + "1.103.9`r`n") | Should -Be '1.103.9'
        Get-NightlyVersionFromText '<html>1.103.9</html>' | Should -BeNullOrEmpty
        Get-NightlyVersionFromText '1.103' | Should -BeNullOrEmpty
        Get-NightlyVersionFromText '' | Should -BeNullOrEmpty
    }

    It 'Does not mistake a Stable executable for Nightly' {
        Test-BraveNightlyProductName 'Brave Browser Nightly' | Should -BeTrue
        Test-BraveNightlyProductName 'Brave Nightly' | Should -BeTrue
        Test-BraveNightlyProductName 'Brave Nightly Beta' | Should -BeFalse
        Test-BraveNightlyProductName 'Brave Nightly Dev' | Should -BeFalse
        Test-BraveNightlyProductName 'Brave Origin Nightly' | Should -BeFalse
        Test-BraveNightlyProductName 'Brave Stable' | Should -BeFalse
    }

    It 'Requires the Brave publisher string' {
        Test-BravePublisher 'Brave Software, Inc.' | Should -BeTrue
        Test-BravePublisher 'Brave Software Inc' | Should -BeTrue
        Test-BravePublisher 'Other Company' | Should -BeFalse
        Test-BravePublisher '' | Should -BeFalse
    }
}

Describe 'Brave-Internal-Nightly-Updater integrity gates' {
    It 'Parses only sha256 digests and sidecar files with a safe name' {
        Get-Sha256FromDigest ('sha256:' + ('A' * 64)) | Should -Be ('a' * 64)
        Get-Sha256FromDigest 'sha256:abc' | Should -BeNullOrEmpty
        Get-Sha256FromDigest 'md5:abc' | Should -BeNullOrEmpty

        $sidecar = ConvertFrom-Sha256Sidecar (('A' * 64) + '  BraveBrowserStandaloneNightlySetup_159_1_103_9.exe')
        $sidecar.Hash | Should -Be ('a' * 64)
        $sidecar.FileName | Should -Be 'BraveBrowserStandaloneNightlySetup_159_1_103_9.exe'
        ConvertFrom-Sha256Sidecar (('A' * 64) + '  OtherSetup.exe') | Should -BeNullOrEmpty
        ConvertFrom-Sha256Sidecar 'not a sidecar' | Should -BeNullOrEmpty
    }

    It 'Accepts only the official HTTPS release URL' {
        Test-NightlyInstallerUrl 'https://github.com/brave/brave-browser/releases/download/v1.103.9/BraveBrowserStandaloneNightlySetup.exe' '1.103.9' $script:AssetName | Should -BeTrue
        Test-NightlyInstallerUrl 'http://github.com/brave/brave-browser/releases/download/v1.103.9/BraveBrowserStandaloneNightlySetup.exe' '1.103.9' $script:AssetName | Should -BeFalse
        Test-NightlyInstallerUrl 'https://github.com/evil/repo/releases/download/v1.103.9/BraveBrowserStandaloneNightlySetup.exe' '1.103.9' $script:AssetName | Should -BeFalse
        Test-NightlyInstallerUrl 'https://github.com/brave/brave-browser/releases/download/v1.103.8/BraveBrowserStandaloneNightlySetup.exe' '1.103.9' $script:AssetName | Should -BeFalse
        Test-NightlyInstallerUrl 'https://github.com/brave/brave-browser/releases/download/v1.103.9/BraveBrowserNightlySetup.exe' '1.103.9' $script:AssetName | Should -BeFalse
        Test-NightlyInstallerUrl 'https://github.com/brave/brave-browser/releases/download/v1.103.9/BraveBrowserStandaloneNightlySetup.exe?x=1' '1.103.9' $script:AssetName | Should -BeFalse
    }

    It 'Accepts only 40-character SHA-1 thumbprints' {
        ConvertTo-BraveThumbprint ('ab' * 20) | Should -Be ('AB' * 20)
        ConvertTo-BraveThumbprint ([char]0xFEFF + ('ab' * 20)) | Should -Be ('AB' * 20)
        ConvertTo-BraveThumbprint ('ab' * 16) | Should -BeNullOrEmpty
        ConvertTo-BraveThumbprint 'zz' * 20 | Should -BeNullOrEmpty
    }

    It 'Parses the DisplayIcon path with and without an icon index' {
        Get-ExecutableFromDisplayIcon 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe,4' | Should -Be 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
        Get-ExecutableFromDisplayIcon '"C:\Path With Space\brave.exe",0' | Should -Be 'C:\Path With Space\brave.exe'
        Get-ExecutableFromDisplayIcon '' | Should -BeNullOrEmpty
    }
}

Describe 'Brave-Internal-Nightly-Updater release selection' {
    It 'Selects exactly one full offline installer' {
        $asset = New-NightlyAsset $script:AssetName
        $release = New-NightlyRelease -Assets @($asset, (New-NightlyAsset ($script:AssetName + '.sha256')))
        $selected = Select-NightlyInstallerAsset -Release $release -Version '1.103.9' -AssetName $script:AssetName
        $selected.name | Should -Be $script:AssetName
    }

    It 'Accepts a Nightly release regardless of the pre-release flag' {
        $asset = New-NightlyAsset $script:AssetName
        foreach ($flag in @($true, $false)) {
            $release = New-NightlyRelease -Prerelease $flag -Assets @($asset)
            $selected = Select-NightlyInstallerAsset -Release $release -Version '1.103.9' -AssetName $script:AssetName
            $selected.name | Should -Be $script:AssetName
        }
    }

    It 'Rejects a wrong tag, draft or mismatched name' {
        $asset = New-NightlyAsset $script:AssetName
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Tag 'v1.103.8' -Assets @($asset)) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Draft $true -Assets @($asset)) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Name 'Brave v1.103.9' -Assets @($asset)) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
    }

    It 'Rejects duplicate, missing, pending, online-only and origin assets' {
        $asset = New-NightlyAsset $script:AssetName
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Assets @()) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Assets @($asset, $asset)) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Assets @((New-NightlyAsset 'BraveBrowserNightlySetup.exe'))) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Assets @((New-NightlyAsset $script:AssetName -State 'new'))) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Assets @((New-NightlyAsset $script:AssetName -Size 0))) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
        (Get-NightlyExit { Select-NightlyInstallerAsset -Release (New-NightlyRelease -Assets @((New-NightlyAsset $script:AssetName -Url 'https://github.com/brave/brave-browser/releases/download/v1.103.9/BraveOriginSetup.exe'))) -Version '1.103.9' -AssetName $script:AssetName }) | Should -Be 4
    }
}

Describe 'Brave-Internal-Nightly-Updater hash resolution' {
    It 'Cross-checks API digest and sidecar, then uses the shared value' {
        function Invoke-NightlyRequest {
            param([string]$Uri, [int]$TimeoutSec = 30, [int]$MaxAttempts = 3, [hashtable]$Headers = @{})
            [pscustomobject]@{
                StatusCode = 200
                Content    = (('b' * 64) + '  BraveBrowserStandaloneNightlySetup_159_1_103_9.exe')
                Headers    = @{}
            }
        }
        $asset = New-NightlyAsset $script:AssetName -Digest ('sha256:' + ('b' * 64))
        $release = New-NightlyRelease -Assets @($asset, (New-NightlyAsset ($script:AssetName + '.sha256')))
        $hashInfo = Get-NightlyExpectedHash -Release $release -Asset $asset -Version '1.103.9'
        $hashInfo.Hash | Should -Be ('b' * 64)
        $hashInfo.ApiHash | Should -Be ('b' * 64)
        $hashInfo.SidecarHash | Should -Be ('b' * 64)
        $hashInfo.SidecarPresent | Should -BeTrue
    }

    It 'Uses the API digest when no sidecar is published' {
        $asset = New-NightlyAsset $script:AssetName -Digest ('sha256:' + ('c' * 64))
        $hashInfo = Get-NightlyExpectedHash -Release (New-NightlyRelease -Assets @($asset)) -Asset $asset -Version '1.103.9'
        $hashInfo.Hash | Should -Be ('c' * 64)
        $hashInfo.SidecarPresent | Should -BeFalse
    }

    It 'Blocks a malformed digest, a mismatch and a missing hash source' {
        $bad = New-NightlyAsset $script:AssetName -Digest 'sha256:abc'
        (Get-NightlyExit { Get-NightlyExpectedHash -Release (New-NightlyRelease -Assets @($bad)) -Asset $bad -Version '1.103.9' }) | Should -Be 5

        function Invoke-NightlyRequest {
            param([string]$Uri, [int]$TimeoutSec = 30, [int]$MaxAttempts = 3, [hashtable]$Headers = @{})
            [pscustomobject]@{ StatusCode = 200; Content = (('d' * 64) + '  BraveBrowserStandaloneNightlySetup_159_1_103_9.exe'); Headers = @{} }
        }
        $api = New-NightlyAsset $script:AssetName -Digest ('sha256:' + ('e' * 64))
        $release = New-NightlyRelease -Assets @($api, (New-NightlyAsset ($script:AssetName + '.sha256')))
        (Get-NightlyExit { Get-NightlyExpectedHash -Release $release -Asset $api -Version '1.103.9' }) | Should -Be 5

        $none = New-NightlyAsset $script:AssetName -Digest ''
        (Get-NightlyExit { Get-NightlyExpectedHash -Release (New-NightlyRelease -Assets @($none)) -Asset $none -Version '1.103.9' }) | Should -Be 5
    }

    It 'Requires at least one official thumbprint source' {
        function Invoke-NightlyRequest {
            param([string]$Uri, [int]$TimeoutSec = 30, [int]$MaxAttempts = 3, [hashtable]$Headers = @{})
            if ($Uri -eq $script:MainThumbprintUrl) { return [pscustomobject]@{ StatusCode = 200; Content = ('ab' * 20); Headers = @{} } }
            if ($Uri -eq $script:AltThumbprintUrl) { return [pscustomobject]@{ StatusCode = 200; Content = ('cd' * 20); Headers = @{} } }
            throw 'unexpected'
        }
        $thumbprints = @(Get-BraveThumbprints)
        $thumbprints.Count | Should -Be 2
        $thumbprints | Should -Contain ('AB' * 20)
        $thumbprints | Should -Contain ('CD' * 20)

        function Invoke-NightlyRequest {
            param([string]$Uri, [int]$TimeoutSec = 30, [int]$MaxAttempts = 3, [hashtable]$Headers = @{})
            if ($Uri -eq $script:MainThumbprintUrl) { return [pscustomobject]@{ StatusCode = 200; Content = ('ab' * 20); Headers = @{} } }
            throw '404'
        }
        @(Get-BraveThumbprints).Count | Should -Be 1

        function Invoke-NightlyRequest {
            param([string]$Uri, [int]$TimeoutSec = 30, [int]$MaxAttempts = 3, [hashtable]$Headers = @{})
            throw '404'
        }
        (Get-NightlyExit { Get-BraveThumbprints }) | Should -Be 5
    }

    It 'Requires a valid signature from a published Brave certificate' {
        function Get-AuthenticodeSignature {
            param([string]$LiteralPath)
            $script:SignatureResult
        }
        $script:SignatureResult = [pscustomobject]@{
            Status            = 'Valid'
            SignerCertificate = [pscustomobject]@{ Thumbprint = ('ab' * 20); Subject = 'CN=Brave' }
        }
        (Get-BraveSignatureEvidence -Path 'C:\dummy.exe' -Thumbprints @(('AB' * 20))).Valid | Should -BeTrue

        $script:SignatureResult = [pscustomobject]@{
            Status            = 'Valid'
            SignerCertificate = [pscustomobject]@{ Thumbprint = ('ef' * 20); Subject = 'CN=Other' }
        }
        (Get-BraveSignatureEvidence -Path 'C:\dummy.exe' -Thumbprints @(('AB' * 20))).Valid | Should -BeFalse

        $script:SignatureResult = [pscustomobject]@{ Status = 'HashMismatch'; SignerCertificate = $null }
        (Get-BraveSignatureEvidence -Path 'C:\dummy.exe' -Thumbprints @(('AB' * 20))).Valid | Should -BeFalse
    }

    It 'Verifies size, SHA-256 and signature on a real file' {
        $root = New-ProbeDirectory
        try {
            $file = Join-Path $root 'installer.exe'
            [IO.File]::WriteAllBytes($file, [byte[]](1, 2, 3, 4, 5))
            $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()

            function Get-BraveSignatureEvidence {
                param([string]$Path, [string[]]$Thumbprints)
                [pscustomobject]@{ Valid = $true; Message = 'ok'; Thumbprint = '' }
            }
            (Test-NightlyInstallerFile -Path $file -Size 5 -Sha256 $hash -Thumbprints @(('ab' * 20))).Valid | Should -BeTrue
            (Test-NightlyInstallerFile -Path $file -Size 4 -Sha256 $hash -Thumbprints @(('ab' * 20))).Valid | Should -BeFalse
            (Test-NightlyInstallerFile -Path $file -Size 5 -Sha256 ('0' * 64) -Thumbprints @(('ab' * 20))).Valid | Should -BeFalse

            function Get-BraveSignatureEvidence {
                param([string]$Path, [string[]]$Thumbprints)
                [pscustomobject]@{ Valid = $false; Message = 'bad signature'; Thumbprint = '' }
            }
            (Test-NightlyInstallerFile -Path $file -Size 5 -Sha256 $hash -Thumbprints @(('ab' * 20))).Valid | Should -BeFalse
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Brave-Internal-Nightly-Updater installation detection' {
    It 'Reads and normalizes the installed executable metadata' {
        $root = New-ProbeDirectory
        try {
            $fake = Join-Path $root 'brave.exe'
            [IO.File]::WriteAllBytes($fake, [byte[]](1, 2, 3, 4))
            function Get-NightlyFileVersionInfo {
                param([string]$Path)
                [pscustomobject]@{
                    ProductName     = 'Brave Browser Nightly'
                    FileDescription = 'Brave Browser Nightly'
                    CompanyName     = 'Brave Software, Inc.'
                    ProductVersion  = '159.1.103.9'
                    FileVersion     = '159.1.103.9'
                }
            }
            function Get-PeArchitecture { param([string]$Path) return 'x64' }

            $installed = Read-BraveNightlyExecutable -Path $fake -RegistryDisplayName 'Brave Nightly' -RegistryVersion '159.1.103.9' -RegistryPublisher 'Brave Software Inc'
            $installed.Version | Should -Be '1.103.9'
            $installed.Architecture | Should -Be 'x64'
            $installed.CompanyName | Should -Be 'Brave Software, Inc.'
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Rejects a Stable executable even when the registry name says Nightly' {
        $root = New-ProbeDirectory
        try {
            $fake = Join-Path $root 'brave.exe'
            [IO.File]::WriteAllBytes($fake, [byte[]](1, 2, 3, 4))
            function Get-NightlyFileVersionInfo {
                param([string]$Path)
                [pscustomobject]@{
                    ProductName     = 'Brave'
                    FileDescription = 'Brave'
                    CompanyName     = 'Brave Software, Inc.'
                    ProductVersion  = '1.85.111'
                    FileVersion     = '1.85.111'
                }
            }
            function Get-PeArchitecture { param([string]$Path) return 'x64' }
            Read-BraveNightlyExecutable -Path $fake -RegistryDisplayName 'Brave Nightly' -RegistryVersion '1.85.111' -RegistryPublisher 'Brave Software Inc' | Should -BeNullOrEmpty
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Rejects x86 and conflicting registry versions' {
        $root = New-ProbeDirectory
        try {
            $fake = Join-Path $root 'brave.exe'
            [IO.File]::WriteAllBytes($fake, [byte[]](1, 2, 3, 4))
            function Get-NightlyFileVersionInfo {
                param([string]$Path)
                [pscustomobject]@{
                    ProductName     = 'Brave Browser Nightly'
                    FileDescription = 'Brave Browser Nightly'
                    CompanyName     = 'Brave Software, Inc.'
                    ProductVersion  = '159.1.103.9'
                    FileVersion     = '159.1.103.9'
                }
            }
            function Get-PeArchitecture { param([string]$Path) return 'x86' }
            (Get-NightlyExit { Read-BraveNightlyExecutable -Path $fake -RegistryDisplayName 'Brave Nightly' -RegistryVersion '159.1.103.9' -RegistryPublisher 'Brave Software Inc' }) | Should -Be 8

            function Get-PeArchitecture { param([string]$Path) return 'x64' }
            (Get-NightlyExit { Read-BraveNightlyExecutable -Path $fake -RegistryDisplayName 'Brave Nightly' -RegistryVersion '159.1.103.7' -RegistryPublisher 'Brave Software Inc' }) | Should -Be 8
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Copies a profile backup only to an unused destination and measures it' {
        $root = New-ProbeDirectory
        $profilePath = Join-Path $root 'User Data'
        $null = New-Item -ItemType Directory -Path (Join-Path $profilePath 'Default') -Force
        [IO.File]::WriteAllText((Join-Path $profilePath 'Local State'), 'state')
        [IO.File]::WriteAllText((Join-Path $profilePath 'Default\Preferences'), 'prefs')
        try {
            function Get-NightlyLocalAppData { return $root }
            $backup = Get-BraveNightlyBackupPath -ProfilePath $profilePath -Timestamp ([datetime]'2026-12-06 12:34:56')
            (Split-Path -Leaf $backup) | Should -Be 'UserData_20261206_123456'

            $result = Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $backup
            $result.Created | Should -BeTrue
            $result.Partial | Should -BeFalse
            $result.SkippedCount | Should -Be 0
            [IO.File]::ReadAllText((Join-Path $backup 'Default\Preferences')) | Should -Be 'prefs'
            [IO.File]::ReadAllText((Join-Path $profilePath 'Default\Preferences')) | Should -Be 'prefs'

            (Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $backup).Created | Should -BeFalse
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Reports backup progress at the configured interval and stays quiet when disabled' {
        $root = New-ProbeDirectory
        $profilePath = Join-Path $root 'User Data'
        $null = New-Item -ItemType Directory -Path $profilePath -Force
        1..4 | ForEach-Object { [IO.File]::WriteAllText((Join-Path $profilePath ("file{0}.bin" -f $_)), ('x' * 1024)) }
        try {
            $script:ProgressMessages = New-Object System.Collections.Generic.List[string]
            function Write-Log { param([string]$Message, [string]$Level = 'INFO') $script:ProgressMessages.Add([string]$Message) }

            $backup = Join-Path $root 'UserData_20261217_160000'
            $result = Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $backup -ProgressEvery 2 -MaxAttempts 1 -RetryDelayMilliseconds 0
            $result.Created | Should -BeTrue
            $progress = @($script:ProgressMessages | Where-Object { $_ -match '^Backing up:' })
            $progress.Count | Should -Be 1
            $progress[0] | Should -Match '^Backing up: 2 of 4 files processed \(0[.,]0 MB verified\)\.$'

            $script:ProgressMessages.Clear()
            $quietBackup = Join-Path $root 'UserData_20261217_160001'
            $quiet = Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $quietBackup -ProgressEvery 0 -MaxAttempts 1 -RetryDelayMilliseconds 0
            $quiet.Created | Should -BeTrue
            @($script:ProgressMessages | Where-Object { $_ -match '^Backing up:' }).Count | Should -Be 0
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Keeps a partial backup when one profile file is locked and lists the skipped file' {
        $root = New-ProbeDirectory
        $profilePath = Join-Path $root 'User Data'
        $sessions = Join-Path (Join-Path $profilePath 'Default') 'Sessions'
        $null = New-Item -ItemType Directory -Path $sessions -Force
        [IO.File]::WriteAllText((Join-Path $profilePath 'Local State'), 'state')
        [IO.File]::WriteAllText((Join-Path (Join-Path $profilePath 'Default') 'Preferences'), 'prefs')
        $locked = Join-Path $sessions 'Tabs_13441814929489242'
        [IO.File]::WriteAllText($locked, 'tabs')
        $lock = $null
        try {
            $lock = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            $backup = Join-Path $root 'UserData_20261215_100000'

            $result = Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $backup -MaxAttempts 2 -RetryDelayMilliseconds 0

            $result.Created | Should -BeTrue
            $result.Partial | Should -BeTrue
            $result.SkippedCount | Should -Be 1
            $result.Skipped[0].RelativePath | Should -Match 'Tabs_13441814929489242$'
            $result.FileCount | Should -Be 2
            Test-Path -LiteralPath (Join-Path (Join-Path $backup 'Default') 'Sessions') | Should -BeTrue
            Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $backup 'Default') 'Sessions') 'Tabs_13441814929489242') | Should -BeFalse
            [IO.File]::ReadAllText((Join-Path (Join-Path $backup 'Default') 'Preferences')) | Should -Be 'prefs'
            [IO.File]::ReadAllText((Join-Path $backup 'Local State')) | Should -Be 'state'
            $result.Message | Should -Match 'Backup partial'
            $result.Message | Should -Match '1 file\(s\) were skipped'
            $result.SkippedReport | Should -Not -BeNullOrEmpty
            Test-Path -LiteralPath $result.SkippedReport | Should -BeTrue
            $report = [IO.File]::ReadAllText($result.SkippedReport)
            $report | Should -Match 'Tabs_13441814929489242'
            [string]$result.Skipped[0].Reason | Should -Not -BeNullOrEmpty
            # The skipped reason is the inner I/O failure, not the PowerShell
            # method-invocation wrapper, so the retry check and report read it.
            [string]$result.Skipped[0].Reason | Should -Not -Match 'Exception calling'
        } finally {
            if ($lock) { $lock.Dispose() }
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Does not follow a reparse point directory and reports it as skipped' {
        $root = New-ProbeDirectory
        $profilePath = Join-Path $root 'User Data'
        $inside = Join-Path $profilePath 'Default'
        $outside = Join-Path $root 'Outside'
        $null = New-Item -ItemType Directory -Path $inside -Force
        $null = New-Item -ItemType Directory -Path $outside -Force
        [IO.File]::WriteAllText((Join-Path $inside 'Preferences'), 'prefs')
        [IO.File]::WriteAllText((Join-Path $outside 'Secret.txt'), 'outside')
        $link = Join-Path $profilePath 'Linked'
        $linkType = if ($env:OS -eq 'Windows_NT') { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item -ItemType $linkType -Path $link -Target $outside -Force
        try {
            $backup = Join-Path $root 'UserData_20261217_170000'

            $result = Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $backup -ProgressEvery 0

            $result.Created | Should -BeTrue
            $result.Partial | Should -BeTrue
            @($result.Skipped | Where-Object { $_.RelativePath -eq 'Linked\' }).Count | Should -Be 1
            Test-Path -LiteralPath (Join-Path $backup 'Linked') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $backup 'Linked\Secret.txt') | Should -BeFalse
            Test-Path -LiteralPath (Join-Path $backup 'Default\Preferences') | Should -BeTrue
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Fails the backup without keeping an empty folder when no profile file can be copied' {
        $root = New-ProbeDirectory
        $profilePath = Join-Path $root 'User Data'
        $null = New-Item -ItemType Directory -Path $profilePath -Force
        $locked = Join-Path $profilePath 'Local State'
        [IO.File]::WriteAllText($locked, 'state')
        $lock = $null
        try {
            $lock = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None)
            $backup = Join-Path $root 'UserData_20261215_100001'

            $result = Copy-BraveNightlyProfileBackup -ProfilePath $profilePath -Destination $backup -MaxAttempts 1 -RetryDelayMilliseconds 0

            $result.Created | Should -BeFalse
            $result.Partial | Should -BeFalse
            $result.SkippedCount | Should -Be 1
            $result.Message | Should -Match 'No profile file could be copied and verified'
            Test-Path -LiteralPath $backup | Should -BeFalse
        } finally {
            if ($lock) { $lock.Dispose() }
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Detects only processes from the Nightly install directory' {
        $target = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
        function Get-CimInstance {
            param([string]$ClassName, [string]$Filter)
            $script:Processes
        }

        $script:Processes = @([pscustomobject]@{ ExecutablePath = $target; Name = 'brave.exe' })
        @(Get-BraveNightlyProcesses -ExePath $target).Count | Should -Be 1

        $script:Processes = @([pscustomobject]@{ ExecutablePath = 'C:\Program Files\BraveSoftware\Brave-Browser\Application\brave.exe'; Name = 'brave.exe' })
        @(Get-BraveNightlyProcesses -ExePath $target).Count | Should -Be 0

        $script:Processes = @([pscustomobject]@{ ExecutablePath = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave_crashpad_handler.exe'; Name = 'brave_crashpad_handler.exe' })
        @(Get-BraveNightlyProcesses -ExePath $target).Count | Should -Be 1

        $script:Processes = @([pscustomobject]@{ ExecutablePath = ''; Name = 'brave.exe' })
        @(Get-BraveNightlyProcesses -ExePath $target).Count | Should -Be 1
    }

    It 'Skips a process that vanished while its path was read' {
        $target = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
        function Get-CimInstance {
            param([string]$ClassName, [string]$Filter)
            $script:Processes
        }

        $script:Processes = @([pscustomobject]@{ ProcessId = 4242; ExecutablePath = ''; Name = 'brave.exe' })
        Mock Get-Process { return $null }
        @(Get-BraveNightlyProcesses -ExePath $target).Count | Should -Be 0

        # A live process with an unreadable path stays on the safe side.
        Mock Get-Process { return [pscustomobject]@{ Id = 4242 } }
        @(Get-BraveNightlyProcesses -ExePath $target).Count | Should -Be 1
    }
}

Describe 'Brave-Internal-Nightly-Updater post-install verification' {
    It 'Accepts the target version and unchanged install path' {
        $root = New-ProbeDirectory
        try {
            $profilePath = Join-Path $root 'User Data'
            $null = New-Item -ItemType Directory -Path $profilePath -Force
            [IO.File]::WriteAllText((Join-Path $profilePath 'Local State'), 'state')

            function Start-Process {
                param([string]$FilePath, [string]$WorkingDirectory, [switch]$PassThru, [switch]$Wait)
                [pscustomobject]@{ ExitCode = 0 }
            }
            function Wait-NightlyInstalledVersion {
                param([string]$TargetVersion, [int]$TimeoutSeconds = 90)
                $script:AfterInstall
            }

            $installed = [pscustomobject]@{
                ExePath        = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
                InstallDir     = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application'
                Version        = '1.103.7'
                Architecture   = 'x64'
                ProfilePath    = $profilePath
                ProfileExisted = $true
            }
            $script:AfterInstall = [pscustomobject]@{
                ExePath        = $installed.ExePath
                InstallDir     = $installed.InstallDir
                Version        = '1.103.9'
                Architecture   = 'x64'
                ProfilePath    = $profilePath
                ProfileExisted = $true
            }

            $result = Install-NightlyPackage -InstallerPath 'C:\cache\setup.exe' -Installed $installed -TargetVersion '1.103.9'
            $result.Installed.Version | Should -Be '1.103.9'

            $script:AfterInstall = [pscustomobject]@{
                ExePath        = $installed.ExePath
                InstallDir     = 'C:\Other\Application'
                Version        = '1.103.9'
                Architecture   = 'x64'
                ProfilePath    = $profilePath
                ProfileExisted = $true
            }
            (Get-NightlyExit { Install-NightlyPackage -InstallerPath 'C:\cache\setup.exe' -Installed $installed -TargetVersion '1.103.9' }) | Should -Be 7
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Fails post-install verification when the target version is missing' {
        $root = New-ProbeDirectory
        try {
            function Start-Process {
                param([string]$FilePath, [string]$WorkingDirectory, [switch]$PassThru, [switch]$Wait)
                [pscustomobject]@{ ExitCode = 0 }
            }
            function Wait-NightlyInstalledVersion {
                param([string]$TargetVersion, [int]$TimeoutSeconds = 90)
                return $null
            }
            $installed = [pscustomobject]@{
                ExePath        = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
                InstallDir     = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application'
                Version        = '1.103.7'
                Architecture   = 'x64'
                ProfilePath    = $null
                ProfileExisted = $false
            }
            (Get-NightlyExit { Install-NightlyPackage -InstallerPath 'C:\cache\setup.exe' -Installed $installed -TargetVersion '1.103.9' }) | Should -Be 7
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Brave-Internal-Nightly-Updater post-install process state' {
    BeforeAll {
        $script:BraveExe = 'C:\Program Files\BraveSoftware\Brave-Browser-Nightly\Application\brave.exe'
        $script:CriticalManifest = [pscustomobject]@{
            Entries = @([pscustomobject]@{ Name = 'Bookmarks'; Hash = ('a' * 64) })
        }
    }

    It 'Compares the files even when the installer-started browser is still running' {
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO', [object[]]$Segments) }
        Mock Wait-NightlyProcessesExit { return $false }
        Mock Get-NightlyCriticalBackupRoot { return 'C:\Temp-Backup' }
        Mock Test-NightlyCriticalFilesUnchanged {
            return [pscustomobject]@{
                Verified = $true
                Problems = @()
                Entries  = @([pscustomobject]@{
                        Name = 'Bookmarks'; Status = 'unchanged'; SizeBefore = 10; SizeAfter = 10
                        ModifiedBefore = [datetime]'2026-12-17 15:00:00'; ModifiedAfter = [datetime]'2026-12-17 15:00:00'; Reason = $null
                    })
            }
        }
        Mock Remove-NightlyCriticalBackup { }

        Complete-NightlyPostInstallVerification -ExePath $script:BraveExe -Manifest $script:CriticalManifest

        Should -Invoke Wait-NightlyProcessesExit -Times 1 -Exactly
        Should -Invoke Test-NightlyCriticalFilesUnchanged -Times 1 -Exactly
        # The browser can still rewrite the files, so the copy stays while it runs.
        Should -Invoke Remove-NightlyCriticalBackup -Times 0 -Exactly
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'Bookmarks: unchanged' -and $Message -match '15:00:00\.000' }
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Level -eq 'INFO' -and $Message -match 'still matched' -and $Message -match 'kept while the browser runs' }
    }

    It 'Removes the temporary copy after a quiet install and a verified comparison' {
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO', [object[]]$Segments) }
        Mock Wait-NightlyProcessesExit { return $true }
        Mock Get-NightlyCriticalBackupRoot { return 'C:\Temp-Backup' }
        Mock Test-NightlyCriticalFilesUnchanged { return [pscustomobject]@{ Verified = $true; Problems = @() } }
        Mock Remove-NightlyCriticalBackup { }

        Complete-NightlyPostInstallVerification -ExePath $script:BraveExe -Manifest $script:CriticalManifest

        Should -Invoke Test-NightlyCriticalFilesUnchanged -Times 1 -Exactly
        Should -Invoke Remove-NightlyCriticalBackup -Times 1 -Exactly
        Should -Invoke Write-Log -Times 0 -Exactly -ParameterFilter { $Level -eq 'WARN' }
    }

    It 'Keeps the temporary copy and names every difference when the comparison fails' {
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO', [object[]]$Segments) }
        Mock Wait-NightlyProcessesExit { return $true }
        Mock Get-NightlyCriticalBackupRoot { return 'C:\Temp-Backup' }
        Mock Test-NightlyCriticalFilesUnchanged {
            return [pscustomobject]@{
                Verified = $false
                Problems = @('Bookmarks changed', 'Preferences changed')
                Entries  = @(
                    [pscustomobject]@{ Name = 'Bookmarks'; Status = 'changed'; SizeBefore = 10; SizeAfter = 20; ModifiedBefore = [datetime]'2026-12-17 15:00:00'; ModifiedAfter = [datetime]'2026-12-17 15:05:00'; Reason = $null },
                    [pscustomobject]@{ Name = 'Preferences'; Status = 'missing'; SizeBefore = 30; SizeAfter = $null; ModifiedBefore = [datetime]'2026-12-17 15:00:00'; ModifiedAfter = $null; Reason = $null }
                )
            }
        }
        Mock Remove-NightlyCriticalBackup { }

        Complete-NightlyPostInstallVerification -ExePath $script:BraveExe -Manifest $script:CriticalManifest

        Should -Invoke Remove-NightlyCriticalBackup -Times 0 -Exactly
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'Bookmarks: CHANGED' -and $Message -match '10 -> 20 bytes' }
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'Bookmarks: CHANGED' -and $Message -match '15:00:00\.000 -> \d{4}-\d{2}-\d{2} 15:05:00\.000' }
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'Preferences: MISSING' }
        Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter { $Message -match 'could not be proven unchanged' }
    }

    It 'Colors each summary fact by whether it matches' {
        # A changed file whose size did not move: the SHA and time segments
        # must stand out while the size segment shows the match in green.
        $script:SummaryCalls = New-Object System.Collections.Generic.List[object]
        Mock Write-Log {
            param([string]$Message, [string]$Level = 'INFO', [object[]]$Segments)
            $script:SummaryCalls.Add([pscustomobject]@{ Message = $Message; Level = $Level; Segments = @($Segments) })
        }
        Mock Wait-NightlyProcessesExit { return $false }
        Mock Get-NightlyCriticalBackupRoot { return 'C:\Temp-Backup' }
        Mock Test-NightlyCriticalFilesUnchanged {
            return [pscustomobject]@{
                Verified = $false
                Problems = @('Favicons changed')
                Entries  = @([pscustomobject]@{
                        Name = 'Favicons'; Status = 'changed'; SizeBefore = 100; SizeAfter = 100
                        ModifiedBefore = [datetime]'2026-12-18 01:42:01'; ModifiedAfter = [datetime]'2026-12-18 01:46:38'; Reason = $null
                    })
            }
        }

        Complete-NightlyPostInstallVerification -ExePath $script:BraveExe -Manifest $script:CriticalManifest

        $call = @($script:SummaryCalls | Where-Object { $_.Message -match 'Favicons: CHANGED' })[0]
        $call | Should -Not -BeNullOrEmpty
        $segments = @($call.Segments)
        ($segments | Where-Object { $_.Text -match 'SHA-256 differs' }).Color | Should -Be 'Red'
        ($segments | Where-Object { $_.Text -match 'bytes \(unchanged\)' }).Color | Should -Be 'Green'
        ($segments | Where-Object { $_.Text -match 'modified .* -> ' }).Color | Should -Be 'Yellow'
    }

    It 'Skips the wait and the comparison when nothing was copied' {
        Mock Write-Log { param([string]$Message, [string]$Level = 'INFO', [object[]]$Segments) }
        Mock Wait-NightlyProcessesExit { throw 'No manifest means no copy was taken, so there is nothing to wait for.' }
        Mock Test-NightlyCriticalFilesUnchanged { throw 'No manifest means no copy was taken, so there is nothing to compare.' }

        Complete-NightlyPostInstallVerification -ExePath $script:BraveExe -Manifest $null

        Should -Invoke Wait-NightlyProcessesExit -Times 0 -Exactly
        Should -Invoke Test-NightlyCriticalFilesUnchanged -Times 0 -Exactly
    }
}

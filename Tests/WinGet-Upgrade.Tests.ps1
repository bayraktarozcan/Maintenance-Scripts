# Pester 5 static tests for Scripts/WinGet-Upgrade.bat.
# Runtime behavior is verified manually; these tests pin the standing
# contract: no self-elevation, no execution-policy bypass, the established
# upgrade flags, and the log skeleton. Never executes the script or winget.

BeforeAll {
    $script:BatPath = Join-Path $PSScriptRoot '..\Scripts\WinGet-Upgrade.bat'
    $script:Text = [System.IO.File]::ReadAllText($script:BatPath) -replace "`r`n", "`n"
    $script:Lines = $script:Text -split "`n"
    $script:HelperPrefix = '"%PSEXE%" -NoProfile -File "%~dp0%STREAMHELPER%" -FilePath "%WINGET%" -Arguments '
    $script:SourceCall = $script:HelperPrefix + '"source update" -OutputPath "%OUT%"'
    $script:PinCall = $script:HelperPrefix + '"pin add --id %ICUE_PINNED% %PIN_ARGS%" -OutputPath "%OUT%"'
    $script:UpgradeCall = $script:HelperPrefix + '"upgrade %UPGRADE_ARGS%" -OutputPath "%OUT%"'
}

Describe 'WinGet-Upgrade static hygiene' {
    It 'Never self-elevates' {
        $script:Text | Should -Not -Match 'RunAs|Start-Process|-Verb RunAs'
    }

    It 'Never passes -ExecutionPolicy Bypass' {
        $script:Text | Should -Not -Match 'Bypass'
    }

    It 'Keeps the established upgrade flags' {
        $script:Text | Should -Match ([regex]::Escape('set "UPGRADE_ARGS=--all --include-unknown --accept-source-agreements --accept-package-agreements"'))
        $script:Text | Should -Match ([regex]::Escape($script:UpgradeCall))
    }

    It 'Streams every winget step live instead of printing it after it finishes' {
        # winget writes a line as each package downloads and installs; the
        # helper prints it at once and tees the same text into %OUT% for the
        # log append and the result check. A raw redirect plus a later type
        # would hold the whole install silent until the command exits.
        $script:Text | Should -Match ([regex]::Escape('set "STREAMHELPER=..\Tools\Invoke-StreamedCommand.ps1"'))
        Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\Tools\Invoke-StreamedCommand.ps1') -PathType Leaf | Should -BeTrue
        foreach ($call in @($script:SourceCall, $script:PinCall, $script:UpgradeCall)) {
            $script:Text | Should -Match ([regex]::Escape($call))
        }
        $script:Text | Should -Not -Match '%WINGET%[^\r\n]*> "%OUT%"'
        $script:Text | Should -Not -Match '(?m)^\s*type "%OUT%"\s*$'
        # Each call is followed by the log append and exit-code capture.
        foreach ($call in @($script:SourceCall, $script:PinCall, $script:UpgradeCall)) {
            $start = $script:Text.IndexOf($call)
            $append = $script:Text.IndexOf('type "%OUT%" >> "%LOG%" 2>&1', $start)
            $append | Should -BeGreaterThan $start
        }
    }

    It 'Exempts Corsair iCUE from winget upgrades with a blocking pin' {
        # Regression: the iCUE installer crashed with exit code 3221226525
        # (0xC000041D) in the September and November 2026 runs, so --all must
        # never attempt it. A blocking pin is the winget-native exemption and
        # is ensured before the upgrade step; pin add exits 0 when the pin
        # already exists, so the check is safe on every run.
        $script:Text | Should -Match ([regex]::Escape('set "WINGET=winget"'))
        $script:Text | Should -Match ([regex]::Escape('set "ICUE_FAMILY=Corsair.iCUE"'))
        $script:Text | Should -Match ([regex]::Escape('set "ICUE_PINNED=%ICUE_FAMILY%.5"'))
        $script:Text | Should -Match ([regex]::Escape('set "PIN_ARGS=--exact --blocking"'))
        $script:Text | Should -Match ([regex]::Escape($script:PinCall))
        $script:Text | Should -Match '0xC000041D'
        $script:Text | Should -Match ([regex]::Escape('>>"%LOG%" echo ^> %WINGET% pin add %ICUE_FAMILY%.* --blocking'))
        $pin = $script:Text.IndexOf($script:PinCall)
        $upgrade = $script:Text.IndexOf($script:UpgradeCall)
        $pin | Should -BeGreaterThan 0
        $upgrade | Should -BeGreaterThan $pin
    }

    It 'Exempts the whole iCUE family, not only the .5 package Id' {
        # Each iCUE major is its own package Id (Corsair.iCUE.3, .4, .5 today,
        # measured in the winget source), so a pin on .5 alone misses a future
        # major. Pin add only works for installed packages, so the family loop
        # suppresses the not-installed errors and pins any future major that
        # was installed manually, still before the upgrade step runs.
        $loop = 'for %%V in (%ICUE_OTHER_MAJORS%) do %WINGET% pin add --id %ICUE_FAMILY%.%%V %PIN_ARGS% >nul 2>&1'
        $script:Text | Should -Match ([regex]::Escape($loop))
        $loopIndex = $script:Text.IndexOf($loop)
        $upgrade = $script:Text.IndexOf($script:UpgradeCall)
        $loopIndex | Should -BeGreaterThan 0
        $upgrade | Should -BeGreaterThan $loopIndex
    }

    It 'Announces each network step before the winget command runs' {
        $source = [regex]::Match($script:Text, 'echo %MSG_SOURCE%')
        $upgrade = [regex]::Match($script:Text, 'echo %MSG_CHECK%')
        $source.Success | Should -BeTrue
        $upgrade.Success | Should -BeTrue
        $script:Text | Should -Match ([regex]::Escape('set "MSG_SOURCE=Downloading: winget source metadata..."'))
        $script:Text | Should -Match ([regex]::Escape('set "MSG_CHECK=Checking for available winget packages..."'))
        $script:Text.IndexOf($script:SourceCall) | Should -BeGreaterThan $source.Index
        $script:Text.IndexOf($script:UpgradeCall) | Should -BeGreaterThan $upgrade.Index
        $script:Text | Should -Match '>>"%LOG%" echo %MSG_SOURCE%'
        $script:Text | Should -Match '>>"%LOG%" echo %MSG_CHECK%'
    }

    It 'Reports the real upgrade result instead of claiming a download with no updates' {
        $script:Text | Should -Not -Match 'Downloading: available winget packages'
        $script:Text | Should -Match 'set "WUG_RESULT=Updates applied"'
        $script:Text | Should -Match 'if not errorlevel 1 set "WUG_RESULT=No updates available"'
        foreach ($pattern in @('No installed package found', 'No available upgrade', 'No applicable update', 'No new version available')) {
            $script:Text | Should -Match ([regex]::Escape('/c:"' + $pattern + '"'))
        }
        $script:Text | Should -Match ([regex]::Escape('set "WUG_DISPLAY=%WUG_RESULT%"'))
        $script:Text | Should -Match ([regex]::Escape('if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="Updates applied" set "WUG_DISPLAY=%MSG_RESULT_UPDATED%"'))
        $result = $script:Text.IndexOf('echo %WUG_DISPLAY%')
        $result | Should -BeGreaterThan $script:Text.LastIndexOf('type "%OUT%" >> "%LOG%" 2>&1')
        $script:Text | Should -Match '>>"%LOG%" echo %WUG_DISPLAY%'
    }
}

Describe 'WinGet-Upgrade log skeleton' {
    It 'Starts with @echo off and ends with a pause and exit code' {
        $nonEmpty = @($script:Lines | Where-Object { $_.Trim() -ne '' })
        $nonEmpty[0] | Should -Be '@echo off'
        $nonEmpty[-2] | Should -Be 'pause'
        $nonEmpty[-1] | Should -Be 'exit /b %EXITCODE%'
    }

    It 'Keeps the timestamp, log folder, index, and BOM stamp' {
        $script:Text | Should -Match 'set "SCRIPTNAME=WinGet-Upgrade"'
        $script:Text | Should -Match 'set "LOGROOT=Logs"'
        $script:Text | Should -Match 'set "TSFORMAT=yyyyMMdd_HHmmss"'
        $script:Text | Should -Match '-Format %TSFORMAT%'
        $script:Text | Should -Match '%~dp0\.\.\\%LOGROOT%\\%SCRIPTNAME%'
        $script:Text | Should -Match 'set "INDEXNAME=index\.txt"'
        $script:Text | Should -Match '%LOGDIR%\\%INDEXNAME%'
        $script:Text | Should -Match '0xEF,0xBB,0xBF'
    }
}

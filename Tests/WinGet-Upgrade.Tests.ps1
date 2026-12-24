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

    It 'Uses a per-run scratch file and clears it before each helper call' {
        # Regression: the fixed %TEMP%\wug_out.tmp leaked across runs and a
        # stale file made a missing helper read as "No updates available".
        $script:Text | Should -Match ([regex]::Escape('set "OUT_PREFIX=wug_sc_"'))
        $script:Text | Should -Match ([regex]::Escape('set "OUT=%TEMP%\%OUT_PREFIX%%RANDOM%_%RANDOM%.tmp"'))
        $script:Text | Should -Not -Match 'wug_out\.tmp|OUTNAME'
        foreach ($call in @($script:SourceCall, $script:PinCall, $script:UpgradeCall)) {
            $start = $script:Text.IndexOf($call)
            $before = $script:Text.Substring([Math]::Max(0, $start - 120), [Math]::Min(120, $start))
            $before | Should -Match ([regex]::Escape('del "%OUT%" >nul 2>&1'))
        }
        $script:Text | Should -Match ([regex]::Escape('if exist "%OUT%" type "%OUT%" >> "%LOG%" 2>&1'))
        $script:Text | Should -Not -Match '(?m)^\s*type "%OUT%" >> "%LOG%" 2>&1\s*$'
        $script:Text | Should -Match ([regex]::Escape('if exist "%OUT%" del "%OUT%" >nul 2>&1'))
    }

    It 'Fails fast when the streaming helper is missing' {
        $script:Text | Should -Match ([regex]::Escape('if exist "%~dp0%STREAMHELPER%" goto :HelperReady'))
        $script:Text | Should -Match ([regex]::Escape('set "MSG_HELPER_MISSING=Required helper not found:"'))
        $script:Text | Should -Match ([regex]::Escape('if /i "%PROJLANG%"=="TR" set "MSG_HELPER_MISSING=Gerekli yardımcı bulunamadı:"'))
        $missing = $script:Text.IndexOf('echo %MSG_HELPER_MISSING% %STREAMHELPER%')
        $source = $script:Text.IndexOf($script:SourceCall)
        $missing | Should -BeGreaterThan 0
        $missing | Should -BeLessThan $source
        $script:Text | Should -Match ([regex]::Escape('>>"%LOG%" echo %MSG_HELPER_MISSING% %STREAMHELPER%'))
        $exit = $script:Text.IndexOf('set "EXITCODE=1"', $missing)
        $goto = $script:Text.IndexOf('goto :Finish', $exit)
        $exit | Should -BeGreaterThan $missing
        $goto | Should -BeGreaterThan $exit
        $script:Text | Should -Match ([regex]::Escape('set "S1_RC=SKIPPED"'))
        $script:Text | Should -Match ([regex]::Escape('set "S2_RC=SKIPPED"'))
    }

    It 'Reads the result check only when the scratch file exists' {
        $find = $script:Text.IndexOf('findstr /i /c:"No installed package found"')
        $find | Should -BeGreaterThan 0
        $guard = $script:Text.LastIndexOf('if exist "%OUT%" (', $find)
        $guard | Should -BeGreaterThan 0
        $script:Text.Substring($guard, $find - $guard) | Should -Not -Match 'goto|:Finish'
        $script:Text | Should -Not -Match '(?m)^findstr '
    }

    It 'Blocks the upgrade when the visible iCUE pin fails' {
        $pin = $script:Text.IndexOf($script:PinCall)
        $upgrade = $script:Text.IndexOf($script:UpgradeCall)
        $capture = $script:Text.IndexOf('set "PIN_RC=%ERRORLEVEL%"', $pin)
        $flag = $script:Text.IndexOf('if not "%PIN_RC%"=="0" set "EXITCODE=1"', $capture)
        $gate = $script:Text.IndexOf('if not "%PIN_RC%"=="0" goto :PinFailed', $flag)
        $capture | Should -BeGreaterThan $pin
        $flag | Should -BeGreaterThan $capture
        $gate | Should -BeGreaterThan $flag
        $gate | Should -BeLessThan $upgrade
        $script:Text | Should -Match ([regex]::Escape(':PinFailed'))
        $script:Text | Should -Match ([regex]::Escape('set "MSG_PIN_FAILED=iCUE pin did not complete; winget upgrade skipped"'))
        $script:Text | Should -Match ([regex]::Escape('if /i "%PROJLANG%"=="TR" set "MSG_PIN_FAILED=iCUE sabitlemesi tamamlanmadı; winget yükseltmesi atlandı"'))
        $script:Text | Should -Match ([regex]::Escape('set "WUG_RESULT=iCUE pin did not complete; winget upgrade skipped"'))
        $script:Text | Should -Match ([regex]::Escape('if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="iCUE pin did not complete; winget upgrade skipped" set "WUG_DISPLAY=%MSG_PIN_FAILED%"'))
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

    It 'Classifies the upgrade result from captured output evidence' {
        $script:Text | Should -Not -Match 'Downloading: available winget packages'
        $script:Text | Should -Match ([regex]::Escape('set "WUG_RESULT=No updates applied"'))
        $script:Text | Should -Match ([regex]::Escape('findstr /i /c:"Successfully installed" "%OUT%"'))
        $script:Text | Should -Match ([regex]::Escape('if not errorlevel 1 set "WUG_RESULT=Updates applied"'))
        $script:Text | Should -Match ([regex]::Escape('if "%WUG_RESULT%"=="No updates applied" set "EXITCODE=1"'))
        $script:Text | Should -Match ([regex]::Escape('if "%S2_RC%"=="0" if exist "%OUT%" ('))
        $script:Text | Should -Match ([regex]::Escape('if "%WUG_RESULT%"=="No updates available" if "%S1_RC%"=="0" set "EXITCODE=0"'))
        $script:Text | Should -Match 'if not errorlevel 1 set "WUG_RESULT=No updates available"'
        foreach ($pattern in @('No installed package found', 'No available upgrade', 'No applicable update', 'No new version available')) {
            $script:Text | Should -Match ([regex]::Escape('/c:"' + $pattern + '"'))
        }
        $script:Text | Should -Match ([regex]::Escape('set "MSG_RESULT_NOAPPLY=No updates applied"'))
        $script:Text | Should -Match ([regex]::Escape('if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="No updates applied" set "WUG_DISPLAY=%MSG_RESULT_NOAPPLY%"'))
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

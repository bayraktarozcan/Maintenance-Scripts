# Pester 5 static tests for Scripts/WinGet-Upgrade.bat.
# Runtime behavior is verified manually; these tests pin the standing
# contract: no self-elevation, no execution-policy bypass, the established
# upgrade flags, and the log skeleton. Never executes the script or winget.

BeforeAll {
    $script:BatPath = Join-Path $PSScriptRoot '..\Scripts\WinGet-Upgrade.bat'
    $script:Text = [System.IO.File]::ReadAllText($script:BatPath) -replace "`r`n", "`n"
    $script:Lines = $script:Text -split "`n"
}

Describe 'WinGet-Upgrade static hygiene' {
    It 'Never self-elevates' {
        $script:Text | Should -Not -Match 'RunAs|Start-Process|-Verb RunAs'
    }

    It 'Never passes -ExecutionPolicy Bypass' {
        $script:Text | Should -Not -Match 'Bypass'
    }

    It 'Keeps the established upgrade flags' {
        $script:Text | Should -Match '--include-unknown --accept-source-agreements --accept-package-agreements'
    }

    It 'Exempts Corsair iCUE from winget upgrades with a blocking pin' {
        # Regression: the iCUE installer crashed with exit code 3221226525
        # (0xC000041D) in the September and November 2026 runs, so --all must
        # never attempt it. A blocking pin is the winget-native exemption and
        # is ensured before the upgrade step; pin add exits 0 when the pin
        # already exists, so the check is safe on every run.
        $script:Text | Should -Match ([regex]::Escape('winget pin add --id Corsair.iCUE.5 --exact --blocking'))
        $script:Text | Should -Match '0xC000041D'
        $script:Text | Should -Match '>>"%LOG%" echo \^> winget pin add Corsair\.iCUE\.\* --blocking'
        $pin = $script:Text.IndexOf('winget pin add --id Corsair.iCUE.5 --exact --blocking')
        $upgrade = $script:Text.IndexOf('winget upgrade --all --include-unknown --accept-source-agreements --accept-package-agreements > "%OUT%"')
        $pin | Should -BeGreaterThan 0
        $upgrade | Should -BeGreaterThan $pin
    }

    It 'Exempts the whole iCUE family, not only the .5 package Id' {
        # Each iCUE major is its own package Id (Corsair.iCUE.3, .4, .5 today,
        # measured in the winget source), so a pin on .5 alone misses a future
        # major. Pin add only works for installed packages, so the family loop
        # suppresses the not-installed errors and pins any future major that
        # was installed manually, still before the upgrade step runs.
        $loop = 'for %%V in (3 4 6 7 8 9) do winget pin add --id Corsair.iCUE.%%V --exact --blocking >nul 2>&1'
        $script:Text | Should -Match ([regex]::Escape($loop))
        $loopIndex = $script:Text.IndexOf($loop)
        $upgrade = $script:Text.IndexOf('winget upgrade --all --include-unknown --accept-source-agreements --accept-package-agreements > "%OUT%"')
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
        $script:Text.IndexOf('winget source update > "%OUT%"') | Should -BeGreaterThan $source.Index
        $script:Text.IndexOf('winget upgrade --all --include-unknown --accept-source-agreements --accept-package-agreements > "%OUT%"') | Should -BeGreaterThan $upgrade.Index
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
        $result | Should -BeGreaterThan $script:Text.IndexOf('type "%OUT%"')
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
        $script:Text | Should -Match 'yyyyMMdd_HHmmss'
        $script:Text | Should -Match 'Logs\\WinGet-Upgrade'
        $script:Text | Should -Match 'index\.txt'
        $script:Text | Should -Match '0xEF,0xBB,0xBF'
    }
}

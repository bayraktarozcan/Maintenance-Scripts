# Pester 5 static tests for Scripts/Brave-Internal-Nightly-Updater.bat.
# Pins the launcher contract: log folder created inside the project, explicit
# failure when it cannot be created, no TEMP fallback, live streaming, one
# immediate pause, and argument forwarding. Never executes the launcher.

BeforeAll {
    $script:BatPath = Join-Path $PSScriptRoot '..\Scripts\Brave-Internal-Nightly-Updater.bat'
    $script:Text = [System.IO.File]::ReadAllText($script:BatPath) -replace "`r`n", "`n"
    $script:Lines = $script:Text -split "`n"
}

Describe 'Brave-Internal-Nightly-Updater.bat static hygiene' {
    It 'Never self-elevates' {
        $script:Text | Should -Not -Match 'RunAs|Start-Process|-Verb RunAs'
    }

    It 'Never passes -ExecutionPolicy Bypass' {
        $script:Text | Should -Not -Match 'ExecutionPolicy|Bypass'
    }

    It 'Runs PowerShell with -NoProfile for the engine probes, language, timestamp, and BOM stamp' {
        # Every PowerShell invocation is profile-free; an exact count would rot
        # each time a probe is added.
        $calls = @($script:Lines | Where-Object { $_ -match '"%PSEXE%" ' })
        $calls.Count | Should -BeGreaterThan 0
        foreach ($line in $calls) {
            $line | Should -Match '-NoProfile' -Because $line
        }
        $script:Text | Should -Match 'Get-ProjectLanguage'
    }
}

Describe 'Brave-Internal-Nightly-Updater.bat log skeleton' {
    It 'Starts with @echo off and ends with a pause and exit code' {
        $nonEmpty = @($script:Lines | Where-Object { $_.Trim() -ne '' })
        $nonEmpty[0] | Should -Be '@echo off'
        $nonEmpty[-2] | Should -Be 'pause'
        $nonEmpty[-1] | Should -Be 'exit /b %EXITCODE%'
    }

    It 'Keeps the timestamp, log folder, index and BOM stamp' {
        $script:Text | Should -Match 'set "SCRIPTNAME=Brave-Internal-Nightly-Updater"'
        $script:Text | Should -Match 'set "LOGROOT=Logs"'
        $script:Text | Should -Match 'set "TSFORMAT=yyyyMMdd_HHmmss"'
        $script:Text | Should -Match '-Format %TSFORMAT%'
        $script:Text | Should -Match '%~dp0\.\.\\%LOGROOT%\\%SCRIPTNAME%'
        $script:Text | Should -Match 'set "INDEXNAME=index\.txt"'
        $script:Text | Should -Match '%LOGDIR%\\%INDEXNAME%'
        $script:Text | Should -Match '0xEF,0xBB,0xBF'
    }

    It 'Fails explicitly when the project log folder cannot be created' {
        $script:Text | Should -Match '(?s)if not exist "%LOGDIR%" \(\s*echo %MSG_LOGFAIL%'
        $script:Text | Should -Match ([regex]::Escape('set "MSG_LOGFAIL=[ERROR] Log folder could not be created:"'))
        $script:Text | Should -Match 'exit /b 1'
        $script:Text | Should -Not -Match '%TEMP%\\Brave-Internal-Nightly-Updater'
    }

    It 'Writes its separator lines without a stray space' {
        # Regression: `echo. >> "%LOG%"` passed the space before the redirect
        # to echo, so every separator line in the log held a single space
        # (measured: 3 trailing-whitespace lines in every Brave log).
        @($script:Lines | Where-Object { $_ -match '^echo\.\s*>>' }).Count | Should -Be 0
        @($script:Lines | Where-Object { $_ -eq '>>"%LOG%" echo.' }).Count | Should -BeGreaterThan 1
    }

    It 'Echoes the command header without a trailing space' {
        # Without arguments the old line ended in a space and the log kept it.
        $script:Text | Should -Match '(?m)^set "RUNARGS=%\*"$'
        $script:Text | Should -Match '(?m)^>>"%LOG%" echo \^> %SCRIPTNAME%\.ps1%RUNARGS%$'
    }

    It 'Forwards arguments to Tools/Brave-Internal-Nightly-Updater.ps1' {
        $script:Text | Should -Match 'set "SCRIPT=%~dp0\.\.\\Tools\\%SCRIPTNAME%\.ps1"'
        $script:Text | Should -Match '-File "%SCRIPT%" -LogPath "%LOG%" %\*'
    }

    It 'Streams updater output live instead of buffering it to a scratch file' {
        $script:Text | Should -Not -Match '>\s*"%OUT%"'
        $script:Text | Should -Not -Match 'type\s+"%OUT%"'
        $script:Text | Should -Match '-LogPath\s+"%LOG%"'
    }

    It 'Shows the exit prompt immediately with a single key press' {
        $script:Text | Should -Not -Match 'KeyAvailable'
        $script:Text | Should -Not -Match 'ReadKey'
        $script:Text | Should -Match '(?m)^pause$'
        ([regex]::Matches($script:Text, '(?m)^pause$')).Count | Should -Be 1
    }
}

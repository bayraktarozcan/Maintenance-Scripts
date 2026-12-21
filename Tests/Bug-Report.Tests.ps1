# Pester 5 tests for Bug-Report.ps1 (pure functions) and .bat static checks.
# No system state is mutated: filesystem tests use TestDrive, event log is never touched.

BeforeDiscovery {
    $script:BatFiles = Get-ChildItem (Join-Path $PSScriptRoot '..\Scripts') -Filter *.bat
    if ($script:BatFiles.Count -eq 0) { throw 'No .bat files found under Scripts' }
}

BeforeAll {
    $script:ScriptPath = Join-Path $PSScriptRoot '..\Scripts\Bug-Report.ps1'
    $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:ScriptPath, [ref]$null, [ref]$errs)
    if ($errs.Count -gt 0) { throw ('Syntax errors in Bug-Report.ps1: ' + ($errs.Message -join '; ')) }
    $pred = { $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }
    $fns = $ast.FindAll($pred, $true)
    foreach ($name in @('Format-HtmlSafe', 'Get-ReportConfig', 'Clean-OldReports', 'New-DarkHtmlReport')) {
        $def = @($fns | Where-Object { $_.Name -eq $name })[0]
        if (-not $def) { throw ("Function not found: $name") }
        . ([scriptblock]::Create($def.Extent.Text))
    }
    # The extracted functions read the script-level configuration constants;
    # evaluate those top-level assignments before the function bodies run.
    foreach ($stmt in $ast.EndBlock.Statements) {
        if ($stmt -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $stmt.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $stmt.Left.VariablePath.UserPath -like 'script:*') {
            Invoke-Expression $stmt.Extent.Text
        }
    }

    # The report resolves product text through the shared helper. English is the
    # default; the nonexistent config below keeps the baseline assertions on English.
    . (Join-Path $PSScriptRoot '..\Tools\Get-ProjectText.ps1')
    $script:ProjectTextConfigPath = Join-Path $PSScriptRoot 'no-such-language-config.ini'

    function Test-BatchParens([string]$Path) {
        $problems = @()
        $lines = [System.IO.File]::ReadAllLines($Path)
        $depth = 0
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $l = $lines[$i]
            $s = $l -replace '\^\(', '' -replace '\^\)', ''
            $s = [regex]::Replace($s, '"[^"]*"', '')
            if ($s -match '^\s*echo[ .]') {
                if ($s -match '[()]' -and $depth -gt 0) {
                    $problems += ("line {0}: unquoted paren inside block: {1}" -f ($i + 1), $l.Trim())
                }
            }
            $depth += ([regex]::Matches($s, '\(')).Count - ([regex]::Matches($s, '\)')).Count
            if ($depth -lt 0) { $problems += ("line {0}: negative depth" -f ($i + 1)); $depth = 0 }
        }
        if ($depth -ne 0) { $problems += ("unbalanced blocks, final depth: $depth") }
        return $problems
    }
}

Describe 'Get-ReportConfig' {
    It 'Daily uses 1 day, Daily folder, keep 30' {
        $c = Get-ReportConfig -Period Daily -Until ([datetime]'2026-09-16')
        $c.Days | Should -Be 1
        $c.Folder | Should -Be 'Daily'
        $c.Prefix | Should -Be 'Bug-Report-Daily'
        $c.Keep | Should -Be 30
        $c.Window | Should -Be 'Last 24 hours'
    }
    It 'Weekly uses 7 days, Monday folder, keep 4' {
        $wed = [datetime]'2026-09-16'
        $c = Get-ReportConfig -Period Weekly -Until $wed
        $c.Days | Should -Be 7
        $c.Folder | Should -Be 'Weekly'
        $c.Keep | Should -Be 4
        $c.Subtitle | Should -Be 'Range: 2026-09-09 - 2026-09-16'
    }
    It 'Weekly folder starts on Monday' {
        $mon = [datetime]'2026-09-14'
        $c = Get-ReportConfig -Period Weekly -Until $mon
        $c.Subtitle | Should -Match '2026-09-14'
    }
    It 'Monthly uses 30 days, yyyy-MM context, keep 3' {
        $c = Get-ReportConfig -Period Monthly -Until ([datetime]'2026-09-16')
        $c.Days | Should -Be 30
        $c.Folder | Should -Be 'Monthly'
        $c.Keep | Should -Be 3
        $c.Subtitle | Should -Be 'Month: 2026-09'
    }
    It 'Rejects unknown period' {
        { Get-ReportConfig -Period Yearly -Until (Get-Date) } | Should -Throw
    }
}

Describe 'Format-HtmlSafe' {
    It 'Escapes markup characters' {
        Format-HtmlSafe '<a href="x">&y</a>' | Should -Be '&lt;a href=&quot;x&quot;&gt;&amp;y&lt;/a&gt;'
    }
    It 'Returns empty for null or empty input' {
        Format-HtmlSafe '' | Should -Be ''
        Format-HtmlSafe $null | Should -Be ''
    }
    It 'Passes Turkish text through untouched' {
        Format-HtmlSafe 'çözümleme günlüğü' | Should -Be 'çözümleme günlüğü'
    }
}

Describe 'Clean-OldReports' {
    It 'Keeps newest files' {
        $root = Join-Path $TestDrive 'logs'
        New-Item -ItemType Directory -Path $root | Out-Null
        1..5 | ForEach-Object {
            $p = Join-Path $root ("r{0}.html" -f $_)
            Set-Content -LiteralPath $p -Value 'x'
            (Get-Item -LiteralPath $p).LastWriteTime = (Get-Date).AddDays(-$_)
        }
        Clean-OldReports -Path $root -Keep 3
        @(Get-ChildItem -LiteralPath $root -Filter *.html).Count | Should -Be 3
        (Test-Path -LiteralPath (Join-Path $root 'r1.html')) | Should -Be $true
        (Test-Path -LiteralPath (Join-Path $root 'r5.html')) | Should -Be $false
    }

    It 'Prunes index entries for the files it removes' {
        # Regression: retention deleted old reports but the index kept
        # listing them (56 Daily and 20 Weekly stale entries), so the index
        # read as evidence for files that no longer exist.
        $root = Join-Path $TestDrive 'logs-index'
        New-Item -ItemType Directory -Path $root | Out-Null
        1..5 | ForEach-Object {
            $p = Join-Path $root ("r{0}.html" -f $_)
            Set-Content -LiteralPath $p -Value 'x'
            (Get-Item -LiteralPath $p).LastWriteTime = (Get-Date).AddDays(-$_)
        }
        $indexFile = Join-Path $root 'index.txt'
        Set-Content -LiteralPath $indexFile -Encoding utf8 -Value (@('Script: Bug-Report Daily - Dir: x - Created: 20260101_000000') + @(1..5 | ForEach-Object { '2026010{0}_220000 r{0}.html' -f $_ }) + @('20251231_220000 ghost.html'))

        Clean-OldReports -Path $root -Keep 3

        $after = @(Get-Content -LiteralPath $indexFile)
        $after[0] | Should -Match '^Script:'
        $after.Count | Should -Be 4
        ($after -join "`n") | Should -Match 'r1\.html'
        ($after -join "`n") | Should -Match 'r3\.html'
        ($after -join "`n") | Should -Not -Match 'r4\.html'
        ($after -join "`n") | Should -Not -Match 'ghost\.html'
    }
}

Describe 'New-DarkHtmlReport smoke' {
    It 'Renders shell with title for empty input' {
        $html = New-DarkHtmlReport -Title 'T' -Subtitle 'S' -Window 'W' -TotalEvents 0 -Events @() -GroupedByLog @() -GroupedByProvider @() -GroupedById @() -GroupedByDay @()
        $html | Should -Match '<title>T</title>'
    }
}

Describe 'Bug-Report language contract' {
    BeforeAll {
        $script:TurkishChars = [char[]]@(
            0xE7, 0x11F, 0x131, 0xF6, 0x15F, 0xFC,
            0xC7, 0x11E, 0x130, 0xD6, 0x15E, 0xDC
        )
        $source = [System.IO.File]::ReadAllText($script:ScriptPath)
        $tokens = $null
        $errors = $null
        $script:ReportAst = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $script:ReportT = @($script:ReportAst.FindAll({
                    param($node)
                    $node -is [System.Management.Automation.Language.CommandAst] -and
                    $node.GetCommandName() -eq 'T'
                }, $true))
    }

    It 'Resolves report text through the shared language helper' {
        [System.IO.File]::ReadAllText($script:ScriptPath) | Should -Match 'Get-ProjectText\.ps1'
        $script:ReportT.Count | Should -BeGreaterThan 30
    }

    It 'Calls T with exactly one English and one Turkish argument' {
        $wrongArity = @()
        foreach ($command in $script:ReportT) {
            if ($command.CommandElements.Count -ne 3) {
                $wrongArity += ('line {0}: {1}' -f $command.Extent.StartLineNumber, $command.Extent.Text)
            }
        }
        $wrongArity | Should -BeNullOrEmpty
    }

    It 'Keeps the English argument free of Turkish text' {
        $swapped = @()
        foreach ($command in $script:ReportT) {
            if ($command.CommandElements.Count -ne 3) { continue }
            if ($command.CommandElements[1].Extent.Text.IndexOfAny($script:TurkishChars) -ge 0) {
                $swapped += ('line {0}: {1}' -f $command.Extent.StartLineNumber, $command.Extent.Text)
            }
        }
        $swapped | Should -BeNullOrEmpty
    }

    It 'Confines Turkish text to T calls' {
        $strings = $script:ReportAst.FindAll({
                param($node)
                ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) -or
                ($node -is [System.Management.Automation.Language.ExpandableStringExpressionAst])
            }, $true)

        $unexpected = @()
        foreach ($node in $strings) {
            if ($node.Extent.Text.IndexOfAny($script:TurkishChars) -lt 0) { continue }
            $inside = $false
            foreach ($command in $script:ReportT) {
                if ($node.Extent.StartOffset -ge $command.Extent.StartOffset -and
                    $node.Extent.EndOffset -le $command.Extent.EndOffset) {
                    $inside = $true
                    break
                }
            }
            if (-not $inside) {
                $unexpected += ('line {0}: {1}' -f $node.Extent.StartLineNumber, $node.Extent.Text)
            }
        }
        $unexpected | Should -BeNullOrEmpty
    }

    It 'Switches report config and chrome to Turkish when the config selects TR' {
        $trConfig = Join-Path $TestDrive 'Config.ini'
        Set-Content -LiteralPath $trConfig -Value 'Language=TR' -Encoding utf8
        $savedPath = $script:ProjectTextConfigPath
        try {
            $script:ProjectTextConfigPath = $trConfig

            $c = Get-ReportConfig -Period Weekly -Until ([datetime]'2026-09-16')
            $c.Window | Should -BeExactly 'Son 7 gün'
            $c.Subtitle | Should -BeExactly 'Aralık: 2026-09-09 - 2026-09-16'

            $html = New-DarkHtmlReport -Title 'R' -Subtitle $c.Subtitle -Window $c.Window -TotalEvents 0 -Events @() -GroupedByLog @() -GroupedByProvider @() -GroupedById @() -GroupedByDay @()
            $html | Should -Match '<html lang="tr">'
            $html | Should -Match 'Toplam Olay'
            $html | Should -Match 'Oluşturulma: '
            $html | Should -Match 'Koyu Tema Raporu'
            $html | Should -Not -Match 'Total Events'
        } finally {
            $script:ProjectTextConfigPath = $savedPath
        }
    }

    It 'Keeps the report chrome in English without a Turkish config' {
        $html = New-DarkHtmlReport -Title 'R' -Subtitle 'S' -Window 'W' -TotalEvents 0 -Events @() -GroupedByLog @() -GroupedByProvider @() -GroupedById @() -GroupedByDay @()
        $html | Should -Match '<html lang="en">'
        $html | Should -Match 'Total Events'
        $html | Should -Not -Match 'Toplam Olay'
    }
}

Describe 'Batch static checks' {
    It 'Has balanced blocks and no unquoted parens in block echoes' -ForEach $script:BatFiles {
        Test-BatchParens $_.FullName | Should -BeNullOrEmpty
    }
    It 'Never overwrites system environment variables' -ForEach $script:BatFiles {
        $bad = Select-String -LiteralPath $_.FullName -Pattern 'set "(TMP|TEMP|PATH|PATHEXT|CD|DATE|TIME|OS|COMSPEC|PROMPT|WINDIR|SYSTEMROOT|SYSTEMDRIVE|APPDATA|LOCALAPPDATA|USERPROFILE|COMPUTERNAME|USERNAME|NUMBER_OF_PROCESSORS)="'
        $bad | Should -BeNullOrEmpty
    }
    It 'Keeps cmd metacharacters out of message values' -ForEach $script:BatFiles {
        # A stored | & < or > is re-parsed when `echo %MSG_X%` expands it: the
        # launcher then runs part of its own message as a command and closes
        # on the error (measured: the Turkish language hint with pipes).
        $lines = [System.IO.File]::ReadAllLines($_.FullName)
        $unsafe = @($lines | Where-Object { $_ -cmatch '^set "MSG_[A-Z0-9_]+=' -and $_ -match '[|&<>]' })
        $unsafe | Should -BeNullOrEmpty -Because ('message values are echoed unquoted in ' + $_.Name)
    }
    It 'Defines every variable it expands' -ForEach $script:BatFiles {
        # cmd expands an undefined variable to an empty string without a word
        # of warning, so a misspelled or never-set name runs the command wrong
        # silently. Every %NAME% must be set in the same file, supplied by cmd
        # itself, or assigned by the timer subroutines at their call sites.
        $sourceText = [System.IO.File]::ReadAllText($_.FullName)
        $fromCmd = @(
            'RANDOM', 'ERRORLEVEL', 'TIME', 'TEMP', 'TMP', 'LOCALAPPDATA', 'SystemRoot',
            'ProgramFiles', 'ProgramFiles(x86)', 'USERNAME', 'COMPUTERNAME', 'DATE', 'CD',
            'PROMPT', 'CMDEXTVERSION', 'CMDCMDLINE'
        )
        $knownNames = @()
        # CultureInvariant: on a Turkish-locale host, IgnoreCase alone makes
        # .NET place 'I' outside the ASCII range [A-Za-z], so a name such as
        # SCRIPTNAME silently matched nothing (measured: 8 of 21 set lines on
        # Windows PowerShell 5.1 with tr-TR).
        $defineOptions = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase -bor
            [System.Text.RegularExpressions.RegexOptions]::Multiline -bor
            [System.Text.RegularExpressions.RegexOptions]::CultureInvariant
        foreach ($definePattern in @(
            '^\s*set\s+"?([A-Za-z_][A-Za-z0-9_]*)\s*=',
            '^\s*set\s+/(?:a|p)\s+"?([A-Za-z_][A-Za-z0-9_]*)',
            'do\s+set\s+"?([A-Za-z_][A-Za-z0-9_]*)\s*='
        )) {
            foreach ($setMatch in [regex]::Matches($sourceText, $definePattern, $defineOptions)) {
                $knownNames += $setMatch.Groups[1].Value.ToUpperInvariant()
            }
        }
        # The timer subroutines assign the names their callers pass:
        # call :StartTimer S1_START / call :StopTimer "%S1_START%" S1_MS "%TIME%".
        foreach ($timerCall in [regex]::Matches($sourceText, '(?m)^\s*call :(?:StartTimer|StopTimer)\b[^\r\n]*')) {
            $callWords = @($timerCall.Value.Trim() -split '\s+')
            foreach ($callWord in @($callWords | Select-Object -Skip 2)) {
                $timerName = $callWord.Trim('"')
                if ($timerName -match '^[A-Za-z_][A-Za-z0-9_]*$') { $knownNames += $timerName.ToUpperInvariant() }
            }
        }

        $unknownNames = @()
        foreach ($refMatch in [regex]::Matches($sourceText, '%([A-Za-z_][A-Za-z0-9_]*)%')) {
            $refName = $refMatch.Groups[1].Value.ToUpperInvariant()
            if ($knownNames -contains $refName) { continue }
            if ($fromCmd -contains $refName) { continue }
            $unknownNames += $refName
        }
        ($unknownNames | Sort-Object -Unique) | Should -BeNullOrEmpty -Because ('every expansion in ' + $_.Name + ' needs a definition')
    }
    It 'Keeps the log folder bounded through the shared retention helper' -ForEach $script:BatFiles {
        $text = [System.IO.File]::ReadAllText($_.FullName)
        $text | Should -Match 'set "LOGRETENTION=\.\.\\Tools\\Invoke-LogRetention\.ps1"'
        # Named once, called at startup and at the end.
        ([regex]::Matches($text, 'Invoke-LogRetention\.ps1')).Count | Should -Be 1
        ([regex]::Matches($text, [regex]::Escape('-File "%~dp0%LOGRETENTION%"'))).Count | Should -Be 2
        $text | Should -Match 'if not exist "%LOGDIR%\\Old-Logs" mkdir "%LOGDIR%\\Old-Logs"'
        $lastWrite = $text.LastIndexOf('>>"%LOG%" echo.')
        $endCall = $text.LastIndexOf('-File "%~dp0%LOGRETENTION%"')
        $pause = $text.LastIndexOf('pause')
        $lastWrite | Should -BeLessThan $endCall
        $endCall | Should -BeLessThan $pause
    }
    It 'Starts with @echo off and ends with a pause guard' -ForEach $script:BatFiles {
        $lines = [System.IO.File]::ReadAllLines($_.FullName) | Where-Object { $_.Trim() -ne '' }
        $lines[0] | Should -Be '@echo off'
        if ($lines[-1] -eq 'exit /b %EXITCODE%') {
            $lines[-2] | Should -Match '^(if not defined NOPAUSE )?pause$'
        } else {
            $lines[-1] | Should -Match '^(if not defined NOPAUSE )?pause$'
        }
    }
    It 'Shows the exit prompt without draining the first key press' -ForEach $script:BatFiles {
        $text = [IO.File]::ReadAllText($_.FullName)
        # KeyAvailable + ReadKey before pause swallowed the first press, so a
        # second press was needed to exit. Every launcher must show the prompt
        # immediately and exit on one press.
        $text | Should -Not -Match 'KeyAvailable'
        $text | Should -Not -Match 'ReadKey'
    }
    It 'Prints a completion line between a single step and its exit code' {
        $dns = [System.IO.File]::ReadAllText((Join-Path (Join-Path $PSScriptRoot '..\Scripts') 'Clear-DnsClientCache.bat'))
        $dns | Should -Match ([regex]::Escape('set "SCRIPTNAME=Clear-DnsClientCache"'))
        $dns | Should -Match ([regex]::Escape('set "MSG_DONE=%SCRIPTNAME% step finished."'))
        $dns | Should -Match 'echo %MSG_DONE%'
        $dns | Should -Match '>>"%LOG%" echo %MSG_DONE%'
        $done = $dns.IndexOf('echo %MSG_DONE%')
        $done | Should -BeGreaterThan $dns.IndexOf('type "%OUT%"')
        $done | Should -BeLessThan $dns.IndexOf('echo %MSG_EXITCODE% %EXITCODE%')
    }
    It 'Publishes the child exit code' -ForEach $script:BatFiles {
        $text = [IO.File]::ReadAllText($_.FullName)
        $text | Should -Match 'set "(EXITCODE|S\d+_RC)=%ERRORLEVEL%"'
        $text | Should -Match '(?m)^exit /b %EXITCODE%\r?$'
        $text | Should -Match ([regex]::Escape('set "MSG_EXITCODE=Exit code:"'))
        $text | Should -Match 'echo %MSG_EXITCODE% %EXITCODE%'
        $text | Should -Match '>>"%LOG%" echo %MSG_EXITCODE% %EXITCODE%'
    }
    It 'Writes the summary before the log locator and a blank line after it' -ForEach $script:BatFiles {
        $lines = [System.IO.File]::ReadAllLines($_.FullName)
        $logLine = [Array]::IndexOf($lines, 'echo %MSG_LOG% %LOG%')
        $logLogLine = [Array]::IndexOf($lines, '>>"%LOG%" echo %MSG_LOG% %LOG%')
        $logLine | Should -BeGreaterThan -1
        $logLogLine | Should -BeGreaterThan -1

        $summaryIndex = -1
        foreach ($candidate in @('echo %MSG_EXITCODE% %EXITCODE%', 'echo %MSG_STEP1_EXIT% %S1_RC%')) {
            $idx = [Array]::IndexOf($lines, $candidate)
            if ($idx -ge 0 -and ($summaryIndex -lt 0 -or $idx -lt $summaryIndex)) { $summaryIndex = $idx }
        }
        $summaryIndex | Should -BeLessThan $logLine
        $lines | Should -Contain 'set "MSG_LOG=Log:"'

        $blankAfter = $false
        for ($i = $logLogLine + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -eq '>>"%LOG%" echo.') { $blankAfter = $true; break }
        }
        $blankAfter | Should -BeTrue
    }
    It 'Prefers the pwsh app alias, then PATH, then Windows PowerShell' -ForEach $script:BatFiles {
        $lines = [System.IO.File]::ReadAllLines($_.FullName)
        if ($lines -match '^"%PSEXE%" -NoProfile') {
            $lines | Should -Contain 'set "PSEXE=powershell"'
            $lines | Should -Contain 'set "PW7=%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe"'
            $lines | Should -Contain 'if not exist "%PW7%" set "PW7="'
            $lines | Should -Contain 'if defined PW7 "%PW7%" -NoProfile -Command "exit 0" >nul 2>&1'
            $lines | Should -Contain 'if defined PW7 if not errorlevel 1 set "PSEXE=%PW7%"'
            $lines | Should -Contain 'if "%PSEXE%"=="powershell" where pwsh.exe >nul 2>&1'
            $lines | Should -Contain 'if "%PSEXE%"=="powershell" if not errorlevel 1 pwsh -NoProfile -Command "exit 0" >nul 2>&1'
            $lines | Should -Contain 'if "%PSEXE%"=="powershell" if not errorlevel 1 set "PSEXE=pwsh"'
            $lines | Should -Contain 'set "TSFORMAT=yyyyMMdd_HHmmss"'
            $lines | Should -Contain 'set "TSFILE=%TEMP%\ts_%RANDOM%.txt"'
            $lines | Should -Contain '"%PSEXE%" -NoProfile -Command "Get-Date -Format %TSFORMAT%" > "%TSFILE%"'
            $lines | Should -Contain 'set /p TS=<"%TSFILE%"'
            $lines | Should -Contain 'del "%TSFILE%" >nul 2>&1'
            @($lines | Where-Object { $_ -match '^for /f .*%PSEXE%' }).Count | Should -Be 0
            @($lines | Where-Object { $_ -match '^\s*powershell\s' }).Count | Should -Be 0
            $defaultEngine = [Array]::IndexOf($lines, 'set "PSEXE=powershell"')
            $aliasProbe = [Array]::IndexOf($lines, 'if defined PW7 "%PW7%" -NoProfile -Command "exit 0" >nul 2>&1')
            $aliasSelect = [Array]::IndexOf($lines, 'if defined PW7 if not errorlevel 1 set "PSEXE=%PW7%"')
            $pathProbe = [Array]::IndexOf($lines, 'if "%PSEXE%"=="powershell" where pwsh.exe >nul 2>&1')
            $pathSelect = [Array]::IndexOf($lines, 'if "%PSEXE%"=="powershell" if not errorlevel 1 set "PSEXE=pwsh"')
            $tsFile = [Array]::IndexOf($lines, 'set "TSFILE=%TEMP%\ts_%RANDOM%.txt"')
            $tsWrite = [Array]::IndexOf($lines, '"%PSEXE%" -NoProfile -Command "Get-Date -Format %TSFORMAT%" > "%TSFILE%"')
            $tsRead = [Array]::IndexOf($lines, 'set /p TS=<"%TSFILE%"')
            $tsDelete = [Array]::IndexOf($lines, 'del "%TSFILE%" >nul 2>&1')
            $aliasProbe | Should -BeGreaterThan $defaultEngine
            $aliasSelect | Should -BeGreaterThan $aliasProbe
            $pathProbe | Should -BeGreaterThan $aliasSelect
            $pathSelect | Should -BeGreaterThan $pathProbe
            $tsFile | Should -BeGreaterThan $pathSelect
            $tsWrite | Should -BeGreaterThan $tsFile
            $tsRead | Should -BeGreaterThan $tsWrite
            $tsDelete | Should -BeGreaterThan $tsRead
        }
    }
    It 'Clear-DnsClientCache.bat honors /nopause' {
        $bat = Join-Path $PSScriptRoot '..\Scripts\Clear-DnsClientCache.bat'
        $text = [System.IO.File]::ReadAllText($bat)
        $lines = @($text -split "\r?\n")
        $local = [Array]::IndexOf($lines, 'setlocal EnableExtensions')
        $reset = [Array]::IndexOf($lines, 'set "NOPAUSE="')
        $argument = [Array]::IndexOf($lines, 'if /i "%~1"=="/nopause" set "NOPAUSE=1"')
        $reset | Should -BeGreaterThan $local
        $argument | Should -BeGreaterThan $reset
        $text | Should -Match 'if not defined NOPAUSE pause'
    }
}

# Pester 5 static checks for the bilingual contract of every batch launcher.
# No launcher runs: only the source text is read and inspected.
#
# Each launcher resolves the product language through Tools/Get-ProjectText.ps1,
# defaults to English when the config is absent or unreadable, and keeps every
# visible message as an adjacent English/Turkish MSG_ pair. Turkish characters
# are confined to the Turkish half of those pairs.

BeforeDiscovery {
    $script:LauncherFiles = Get-ChildItem (Join-Path $PSScriptRoot '..\Scripts') -Filter *.bat
    if ($script:LauncherFiles.Count -eq 0) { throw 'No .bat files found under Scripts' }
}

BeforeAll {
    # BeforeDiscovery variables are not visible in the run phase; rebuild the
    # same file list here so the per-launcher hashtables are populated.
    $script:LauncherFiles = Get-ChildItem (Join-Path $PSScriptRoot '..\Scripts') -Filter *.bat
    $script:TurkishChars = [char[]]@(
        0xE7, 0x11F, 0x131, 0xF6, 0x15F, 0xFC,
        0xC7, 0x11E, 0x130, 0xD6, 0x15E, 0xDC
    )
    $script:Texts = @{}
    $script:Lines = @{}
    foreach ($file in $script:LauncherFiles) {
        $script:Texts[$file.Name] = [System.IO.File]::ReadAllText($file.FullName) -replace "`r`n", "`n"
        $script:Lines[$file.Name] = @($script:Texts[$file.Name] -split "`n")
    }
}

Describe 'Product launcher language contract' {
    It 'resolves the language through the shared PowerShell helper' -ForEach $script:LauncherFiles {
        $text = $script:Texts[$_.Name]
        $text | Should -Match ([regex]::Escape("Get-ProjectText.ps1"))
        $text | Should -Match 'set "TEXTSCRIPT=\.\.\\Tools\\Get-ProjectText\.ps1"'
        $text | Should -Match 'Get-ProjectLanguage'
        $text | Should -Match 'Config\.ini'
        ([regex]::Matches($text, 'Get-ProjectLanguage')).Count | Should -Be 1
    }

    It 'confirms the config on its own visible line before the redirected probe' -ForEach $script:LauncherFiles {
        # The probe's stdout goes to a file, so a question written there would
        # be invisible and its answer would be lost. The initializer runs
        # unredirected on every start; it decides whether a question is needed
        # (including a config that exists without a Language entry).
        $lines = $script:Lines[$_.Name]
        $initLines = @($lines | Where-Object { $_ -match 'Initialize-ProjectLanguageConfig' })
        $initLines.Count | Should -Be 1
        $expected = '"%PSEXE%" -NoProfile -Command ". (Join-Path $env:PROJDIR ''%TEXTSCRIPT%''); $null = Initialize-ProjectLanguageConfig"'
        $initLines[0] | Should -BeExactly $expected
        $initLines[0] | Should -Not -Match 'if not exist|LANGFILE|Config\.ini|>'

        $initIndex = [Array]::IndexOf($lines, $initLines[0])
        $resolveIndex = [Array]::FindIndex($lines, [Predicate[string]] { param($line) $line -match 'Get-ProjectLanguage' })
        $resolveIndex | Should -BeGreaterThan $initIndex
    }

    It 'passes the project path through the environment, never into the command text' -ForEach $script:LauncherFiles {
        # Embedding %~dp0 in the -Command string broke on a path with an
        # apostrophe and let a crafted folder name add commands to it; the
        # path now reaches PowerShell as $env:PROJDIR.
        $text = $script:Texts[$_.Name]
        $text | Should -Not -Match "Join-Path '%~dp0'"
        $text | Should -Match 'set "PROJDIR=%~dp0"'
        $text | Should -Match 'Join-Path \$env:PROJDIR'
    }

    It 'defaults to English when the resolution fails or reports another value' -ForEach $script:LauncherFiles {
        $script:Texts[$_.Name] | Should -Match ([regex]::Escape('if /i not "%PROJLANG%"=="TR" set "PROJLANG=EN"'))
    }

    It 'runs the language resolution after the engine selection' -ForEach $script:LauncherFiles {
        $lines = $script:Lines[$_.Name]
        $engine = [Array]::IndexOf($lines, 'set "PSEXE=powershell"')
        $resolver = [Array]::FindIndex($lines, [Predicate[string]] { param($line) $line -match 'Get-ProjectLanguage' })
        $engine | Should -BeGreaterThan -1
        $resolver | Should -BeGreaterThan $engine
    }

    It 'defines every MSG_ message in English followed by its Turkish line' -ForEach $script:LauncherFiles {
        $lines = $script:Lines[$_.Name]
        $missing = @()
        for ($i = 0; $i -lt $lines.Count; $i++) {
            # -cmatch: culture-sensitive -match on a Turkish host puts I outside
            # [A-Z] (dotless i), silently skipping names such as MSG_INDEX.
            if ($lines[$i] -cnotmatch '^set "(MSG_[A-Z0-9_]+)=([^"]*)"$') { continue }
            $name = $Matches[1]
            $next = if ($i + 1 -lt $lines.Count) { $lines[$i + 1] } else { '' }
            $expected = 'if /i "%PROJLANG%"=="TR" set "' + $name + '='
            if (-not $next.StartsWith($expected)) {
                $missing += ('line {0}: {1}' -f ($i + 1), $name)
            }
        }
        $missing | Should -BeNullOrEmpty
    }

    It 'declares the same number of English and Turkish messages' -ForEach $script:LauncherFiles {
        $lines = $script:Lines[$_.Name]
        $english = @($lines | Where-Object { $_ -cmatch '^set "MSG_[A-Z0-9_]+=' })
        $turkish = @($lines | Where-Object { $_ -cmatch '^if /i "%PROJLANG%"=="TR" set "MSG_' })
        $english.Count | Should -BeGreaterThan 0
        $turkish.Count | Should -Be $english.Count
    }

    It 'keeps Turkish text inside the Turkish message lines' -ForEach $script:LauncherFiles {
        $unexpected = @()
        $lines = $script:Lines[$_.Name]
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].IndexOfAny($script:TurkishChars) -lt 0) { continue }
            if ($lines[$i] -cnotmatch '^if /i "%PROJLANG%"=="TR" set "MSG_') {
                $unexpected += ('line {0}: {1}' -f ($i + 1), $lines[$i])
            }
        }
        $unexpected | Should -BeNullOrEmpty
    }
}

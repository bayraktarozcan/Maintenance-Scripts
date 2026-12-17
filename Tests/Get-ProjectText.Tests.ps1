# Pester 5 tests for Scripts/Get-ProjectText.ps1.
# Fixtures live in TestDrive only; the live Scripts/Config.ini is never read or
# written here. The default-path test redirects the helper at a fixture.

BeforeAll {
    $script:HelperPath = Join-Path $PSScriptRoot '..\Scripts\Get-ProjectText.ps1'
    . $script:HelperPath
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
}

Describe 'Get-ProjectLanguage' {
    It 'Defaults to English when the config file is absent' {
        Get-ProjectLanguage -ConfigPath (Join-Path $TestDrive 'missing.ini') | Should -Be 'EN'
    }

    It 'Keeps English for Language=EN' {
        $p = Join-Path $TestDrive 'en.ini'
        [IO.File]::WriteAllText($p, "Language=EN`r`n")
        Get-ProjectLanguage -ConfigPath $p | Should -Be 'EN'
    }

    It 'Enables Turkish for Language=TR' {
        $p = Join-Path $TestDrive 'tr.ini'
        [IO.File]::WriteAllText($p, "Language=TR`r`n")
        Get-ProjectLanguage -ConfigPath $p | Should -Be 'TR'
    }

    It 'Accepts lowercase tr and spaces around the entry' {
        $p = Join-Path $TestDrive 'spaced.ini'
        [IO.File]::WriteAllText($p, "  Language = tr  `r`n")
        Get-ProjectLanguage -ConfigPath $p | Should -Be 'TR'
    }

    It 'Accepts an inline comment after the value' {
        $p = Join-Path $TestDrive 'inline.ini'
        [IO.File]::WriteAllText($p, "Language=TR ; local choice`r`n")
        Get-ProjectLanguage -ConfigPath $p | Should -Be 'TR'
    }

    It 'Ignores commented-out Language entries' {
        $p1 = Join-Path $TestDrive 'semi.ini'
        [IO.File]::WriteAllText($p1, "; Language=TR`r`n")
        Get-ProjectLanguage -ConfigPath $p1 | Should -Be 'EN'

        $p2 = Join-Path $TestDrive 'hash.ini'
        [IO.File]::WriteAllText($p2, "# Language=TR`r`n")
        Get-ProjectLanguage -ConfigPath $p2 | Should -Be 'EN'
    }

    It 'Falls back to English for malformed or unknown values' {
        $p1 = Join-Path $TestDrive 'bare.ini'
        [IO.File]::WriteAllText($p1, "Language`r`n")
        Get-ProjectLanguage -ConfigPath $p1 | Should -Be 'EN'

        $p2 = Join-Path $TestDrive 'french.ini'
        [IO.File]::WriteAllText($p2, "Language=FR`r`n")
        Get-ProjectLanguage -ConfigPath $p2 | Should -Be 'EN'

        $p3 = Join-Path $TestDrive 'other.ini'
        [IO.File]::WriteAllText($p3, "Theme=dark`r`n")
        Get-ProjectLanguage -ConfigPath $p3 | Should -Be 'EN'
    }

    It 'Uses the last Language entry when the key repeats' {
        $p = Join-Path $TestDrive 'repeat.ini'
        [IO.File]::WriteAllText($p, "Language=TR`r`nLanguage=EN`r`n")
        Get-ProjectLanguage -ConfigPath $p | Should -Be 'EN'

        [IO.File]::WriteAllText($p, "Language=EN`r`nLanguage=TR`r`n")
        Get-ProjectLanguage -ConfigPath $p | Should -Be 'TR'
    }

    It 'Resolves the project config path when no path is passed' {
        $original = $script:ProjectTextConfigPath
        try {
            $p = Join-Path $TestDrive 'default.ini'
            [IO.File]::WriteAllText($p, "Language=TR`r`n")
            $script:ProjectTextConfigPath = $p
            Get-ProjectLanguage | Should -Be 'TR'
        } finally {
            $script:ProjectTextConfigPath = $original
        }
    }
}

Describe 'Initialize-ProjectLanguageConfig' {
    It 'Reads an existing config and never prompts' {
        $p = Join-Path $TestDrive 'existing.ini'
        [IO.File]::WriteAllText($p, "Language=TR`r`n")
        Mock Read-ProjectLanguageChoice { throw 'An existing config must not prompt.' }
        Mock Test-ProjectLanguageInteractive { throw 'An existing config must not test the console.' }

        Initialize-ProjectLanguageConfig -ConfigPath $p | Should -Be 'TR'
    }

    It 'Creates no file and keeps English when the console cannot answer' {
        $p = Join-Path $TestDrive 'noninteractive.ini'
        Mock Test-ProjectLanguageInteractive { return $false }
        Mock Read-ProjectLanguageChoice { throw 'A noninteractive console must not prompt.' }

        Initialize-ProjectLanguageConfig -ConfigPath $p | Should -Be 'EN'
        Test-Path -LiteralPath $p | Should -BeFalse
    }

    It 'Asks once, writes the chosen language and reads it back' {
        $p = Join-Path (Join-Path $TestDrive 'nested') 'Config.ini'
        $script:Prompts = 0
        Mock Test-ProjectLanguageInteractive { return $true }
        Mock Read-ProjectLanguageChoice { $script:Prompts++; return 'TR' }

        Initialize-ProjectLanguageConfig -ConfigPath $p | Should -Be 'TR'
        $script:Prompts | Should -Be 1
        Test-Path -LiteralPath $p | Should -BeTrue
        [IO.File]::ReadAllText($p) | Should -Match 'Language=TR'

        # The created file is read on the next call; the question is not repeated.
        Initialize-ProjectLanguageConfig -ConfigPath $p | Should -Be 'TR'
        $script:Prompts | Should -Be 1
    }

    It 'Keeps English when the file cannot be written' {
        $blocked = Join-Path $TestDrive 'blocked'
        $null = New-Item -ItemType File -Path $blocked
        $p = Join-Path $blocked 'Config.ini'
        Mock Test-ProjectLanguageInteractive { return $true }
        Mock Read-ProjectLanguageChoice { return 'TR' }

        # The parent "directory" is a file, so the write must fail closed.
        Initialize-ProjectLanguageConfig -ConfigPath $p | Should -Be 'EN'
    }
}

Describe 'Get-ProjectText' {
    It 'Returns English by default and Turkish on request' {
        Get-ProjectText -English 'Hello' -Turkish 'Merhaba' -Language 'EN' | Should -Be 'Hello'
        Get-ProjectText -English 'Hello' -Turkish 'Merhaba' -Language 'TR' | Should -Be 'Merhaba'
    }

    It 'Resolves the language when none is supplied' {
        $original = $script:ProjectTextConfigPath
        try {
            $p = Join-Path $TestDrive 'text-tr.ini'
            [IO.File]::WriteAllText($p, "Language=TR`r`n")
            $script:ProjectTextConfigPath = $p
            Get-ProjectText -English 'Hello' -Turkish 'Merhaba' | Should -Be 'Merhaba'
        } finally {
            $script:ProjectTextConfigPath = $original
        }
    }
}

Describe 'T shorthand' {
    It 'Selects text from the resolved language' {
        $original = $script:ProjectTextConfigPath
        try {
            $script:ProjectTextConfigPath = Join-Path $TestDrive 'none.ini'
            T 'Hello' 'Merhaba' | Should -Be 'Hello'

            $p = Join-Path $TestDrive 't-tr.ini'
            [IO.File]::WriteAllText($p, "Language=TR`r`n")
            $script:ProjectTextConfigPath = $p
            T 'Hello' 'Merhaba' | Should -Be 'Merhaba'
        } finally {
            $script:ProjectTextConfigPath = $original
        }
    }
}

Describe 'Project language contract' {
    It 'Keeps the local config out of version control' {
        $ignore = [IO.File]::ReadAllText((Join-Path $script:RepoRoot '.gitignore'))
        $ignore | Should -Match '(?m)^/Scripts/Config\.ini\r?$'
    }

    It 'Is confirmed at startup by every user-facing script' {
        $scripts = @(
            'Scripts\Bug-Report.ps1',
            'Tools\Update-Components.ps1',
            'Tools\Brave-Internal-Nightly-Updater.ps1'
        )
        foreach ($relative in $scripts) {
            $text = [IO.File]::ReadAllText((Join-Path $script:RepoRoot $relative))
            $sourceIndex = $text.IndexOf('Get-ProjectText.ps1')
            $initIndex = $text.IndexOf('Initialize-ProjectLanguageConfig')
            $sourceIndex | Should -BeGreaterThan -1 -Because "$relative sources the helper"
            $initIndex | Should -BeGreaterThan $sourceIndex -Because "$relative confirms the config at startup"
        }
    }

    It 'Stores the helper as UTF-8 with BOM and CRLF endings' {
        $bytes = [IO.File]::ReadAllBytes($script:HelperPath)
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue
        $text = [IO.File]::ReadAllText($script:HelperPath)
        $text | Should -Not -Match "(?<!`r)`n"
    }
}

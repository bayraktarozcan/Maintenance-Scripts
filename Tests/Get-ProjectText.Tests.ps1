# Pester 5 tests for Tools/Get-ProjectText.ps1.
# Fixtures live in TestDrive only; the live Scripts/Config.ini is never read or
# written here. The default-path test redirects the helper at a fixture.

BeforeAll {
    $script:HelperPath = Join-Path $PSScriptRoot '..\Tools\Get-ProjectText.ps1'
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

    It 'Keeps the config beside the launchers even though the resolver is a tool' {
        (Get-ProjectConfigPath) | Should -Be (Join-Path (Join-Path $script:RepoRoot 'Scripts') 'Config.ini')
        (Split-Path -Parent (Get-ProjectConfigPath)) | Should -Not -Be (Split-Path -Parent $script:HelperPath)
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

    It 'Adds a missing language entry to an existing config without losing other settings' {
        $p = Join-Path $TestDrive 'no-language.ini'
        [IO.File]::WriteAllText($p, "BraveAutoMode=Yes`r`n")
        Mock Test-ProjectLanguageInteractive { return $true }
        Mock Read-ProjectLanguageChoice { return 'TR' }

        Initialize-ProjectLanguageConfig -ConfigPath $p | Should -Be 'TR'
        $text = [IO.File]::ReadAllText($p)
        $text | Should -Match '(?m)^BraveAutoMode=Yes\r?$'
        $text | Should -Match '(?m)^Language=TR\r?$'
        # The comment follows the language that was just chosen.
        $text | Should -Match '(?m)^; Ürün dili: EN \(varsayılan\) veya TR\.\r?$'
    }

    It 'Reports an unreadable existing config and keeps English without prompting' {
        $p = Join-Path $TestDrive 'unreadable.ini'
        [IO.File]::WriteAllText($p, "Language=TR`r`n")
        $lock = [IO.File]::Open($p, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            Mock Test-ProjectLanguageInteractive { throw 'An unreadable config must not test the console.' }
            Mock Read-ProjectLanguageChoice { throw 'An unreadable config must not prompt.' }

            $script:UnreadableLanguage = $null
            $output = & { $script:UnreadableLanguage = Initialize-ProjectLanguageConfig -ConfigPath $p } 6>&1
            $script:UnreadableLanguage | Should -Be 'EN'
            $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")
            $text | Should -Match 'could not be read'
            $text | Should -Match ([regex]::Escape($p))
        } finally {
            $lock.Dispose()
        }
    }

    It 'Reports the underlying error when the file cannot be written and keeps English' {
        $blocked = Join-Path $TestDrive 'blocked'
        $null = New-Item -ItemType File -Path $blocked
        $p = Join-Path $blocked 'Config.ini'
        $expectedError = $null
        (Set-ProjectConfigValue -Key 'Language' -Value 'TR' -ConfigPath $p -ErrorDetail ([ref]$expectedError)) | Should -BeFalse
        $expectedError | Should -Not -BeNullOrEmpty

        Mock Test-ProjectLanguageInteractive { return $true }
        Mock Read-ProjectLanguageChoice { return 'TR' }

        # The parent "directory" is a file, so the write must fail closed.
        $script:WriteFailLanguage = $null
        $output = & { $script:WriteFailLanguage = Initialize-ProjectLanguageConfig -ConfigPath $p } 6>&1
        $script:WriteFailLanguage | Should -Be 'EN'
        $text = (@($output | ForEach-Object { $_.ToString() }) -join "`n")
        $text | Should -Match 'could not be written'
        $text | Should -Match ([regex]::Escape($expectedError))
    }
}

Describe 'Config path messages' {
    It 'Derives the language prompt path from the resolved config path' {
        $text = [IO.File]::ReadAllText($script:HelperPath)
        $text | Should -Not -Match 'Scripts\\Config\.ini has no language setting'
        $text | Should -Not -Match 'Scripts\\Config\.ini dosyasında'
        $text.Contains('Write-Host ($ConfigPath + '' has no language setting.') | Should -BeTrue
        $text.Contains('Write-Host ($ConfigPath + '' dosyasında dil ayarı yok.') | Should -BeTrue
    }
}

Describe 'Startup language hint' {
    It 'Shows the language, config file, change instruction, and parameters in English' {
        $p = Join-Path $TestDrive 'hint-en.ini'
        [IO.File]::WriteAllText($p, "Language=EN`r`n")
        $original = $script:ProjectTextConfigPath
        try {
            $script:ProjectTextConfigPath = $p
            $output = (& { Write-ProjectStartupHint -Parameters '-Check' } 6>&1 | Out-String)
            $output | Should -Match 'Language: EN'
            $output | Should -Match ([regex]::Escape($p))
            $output | Should -Match 'Language=EN or TR'
            $output | Should -Match 'Parameters: -Check'
        } finally {
            $script:ProjectTextConfigPath = $original
        }
    }

    It 'Switches the hint to Turkish and omits empty parameters' {
        $p = Join-Path $TestDrive 'hint-tr.ini'
        [IO.File]::WriteAllText($p, "Language=TR`r`n")
        $original = $script:ProjectTextConfigPath
        try {
            $script:ProjectTextConfigPath = $p
            $output = (& { Write-ProjectStartupHint } 6>&1 | Out-String)
            $output | Should -Match 'Dil: TR'
            $output | Should -Match ([regex]::Escape($p))
            $output | Should -Match 'Language=EN veya TR'
            $output | Should -Not -Match 'Parametreler|Parameters'
        } finally {
            $script:ProjectTextConfigPath = $original
        }
    }
}

Describe 'Project config entries' {
    It 'Reads the last active entry and ignores comments' {
        $p = Join-Path $TestDrive 'entries.ini'
        [IO.File]::WriteAllText($p, "; Key=first`r`nKey=one`r`nKey=two ; inline`r`n")
        Get-ProjectConfigValue -Key 'Key' -ConfigPath $p | Should -Be 'two'
    }

    It 'Distinguishes an empty value from an absent key' {
        $p = Join-Path $TestDrive 'empty.ini'
        [IO.File]::WriteAllText($p, "Empty=`r`n")
        (Get-ProjectConfigValue -Key 'Empty' -ConfigPath $p) | Should -BeExactly ''
        $null -eq (Get-ProjectConfigValue -Key 'Missing' -ConfigPath $p) | Should -BeTrue
        $null -eq (Get-ProjectConfigValue -Key 'Key' -ConfigPath (Join-Path $TestDrive 'none.ini')) | Should -BeTrue
    }

    It 'Writes a setting with its comment and keeps every other line' {
        $dir = Join-Path $TestDrive 'nested'
        $null = New-Item -ItemType Directory -Path $dir -Force
        $p = Join-Path $dir 'Config.ini'
        [IO.File]::WriteAllText($p, "; keep`r`nLanguage=TR`r`n")

        (Set-ProjectConfigValue -Key 'BraveAutoMode' -Value 'Yes' -Comment 'Applies to: Brave-Internal-Nightly-Updater' -ConfigPath $p) | Should -BeTrue

        $text = [IO.File]::ReadAllText($p)
        $text | Should -Match '(?m)^; keep\r?$'
        $text | Should -Match '(?m)^Language=TR\r?$'
        $text | Should -Match '(?m)^; Applies to: Brave-Internal-Nightly-Updater\r?$'
        $text | Should -Match '(?m)^BraveAutoMode=Yes\r?$'
        (Get-ProjectConfigValue -Key 'BraveAutoMode' -ConfigPath $p) | Should -Be 'Yes'
    }

    It 'Replaces an existing entry instead of leaving a stale one above it' {
        $p = Join-Path $TestDrive 'replace.ini'
        [IO.File]::WriteAllText($p, "Key=old`r`nOther=keep`r`n")
        (Set-ProjectConfigValue -Key 'Key' -Value 'new' -ConfigPath $p) | Should -BeTrue
        $text = [IO.File]::ReadAllText($p)
        ([regex]::Matches($text, '(?m)^Key=')).Count | Should -Be 1
        $text | Should -Match '(?m)^Key=new\r?$'
        $text | Should -Match '(?m)^Other=keep\r?$'
    }

    It 'Drops the replaced entry comment block so no orphaned comment remains' {
        $p = Join-Path $TestDrive 'replace-comment.ini'
        [IO.File]::WriteAllText($p, "; Keep note`r`nOther=keep`r`n`r`n; Old preference.`r`nBraveAutoMode=Yes`r`n")
        (Set-ProjectConfigValue -Key 'BraveAutoMode' -Value 'No' -Comment 'New preference.' -ConfigPath $p) | Should -BeTrue

        $text = [IO.File]::ReadAllText($p)
        $text | Should -Not -Match 'Old preference\.'
        $text | Should -Match '(?m)^; Keep note\r?$'
        $text | Should -Match '(?m)^Other=keep\r?$'
        $text | Should -Match '(?m)^; New preference\.\r?$'
        $text | Should -Match '(?m)^BraveAutoMode=No\r?$'

        # Saving the same key again replaces its comment block without stacking duplicates.
        (Set-ProjectConfigValue -Key 'BraveAutoMode' -Value 'Yes' -Comment 'New preference.' -ConfigPath $p) | Should -BeTrue
        $text = [IO.File]::ReadAllText($p)
        ([regex]::Matches($text, '(?m)^; New preference\.\r?$')).Count | Should -Be 1
        ([regex]::Matches($text, '(?m)^BraveAutoMode=')).Count | Should -Be 1
        $text | Should -Match '(?m)^; Keep note\r?$'
    }

    It 'Reports read and write failures through ErrorDetail' {
        $blocked = Join-Path $TestDrive 'blocked-file'
        $null = New-Item -ItemType File -Path $blocked
        $detail = $null
        (Set-ProjectConfigValue -Key 'Key' -Value 'x' -ConfigPath (Join-Path $blocked 'Config.ini') -ErrorDetail ([ref]$detail)) | Should -BeFalse
        $detail | Should -Not -BeNullOrEmpty

        $locked = Join-Path $TestDrive 'locked-write.ini'
        [IO.File]::WriteAllText($locked, "Key=old`r`n")
        $lock = [IO.File]::Open($locked, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            $readDetail = $null
            $value = Get-ProjectConfigValue -Key 'Key' -ConfigPath $locked -ErrorDetail ([ref]$readDetail)
            $null -eq $value | Should -BeTrue
            $readDetail | Should -Not -BeNullOrEmpty
            $readDetail | Should -Match ([regex]::Escape($locked))

            $writeDetail = $null
            (Set-ProjectConfigValue -Key 'Key' -Value 'new' -ConfigPath $locked -ErrorDetail ([ref]$writeDetail)) | Should -BeFalse
            $writeDetail | Should -Not -BeNullOrEmpty
            $writeDetail | Should -Match ([regex]::Escape($locked))
        } finally {
            $lock.Dispose()
        }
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

    It 'Points to the language change and parameters at startup in every user-facing script' {
        $scripts = @(
            @{ Path = 'Scripts\Bug-Report.ps1'; Params = '-Period Daily|Weekly|Monthly, -BasePath <path>' },
            @{ Path = 'Tools\Update-Components.ps1'; Params = '-Check, -ReportPath <path>, -LogPath <path>' },
            @{ Path = 'Tools\Brave-Internal-Nightly-Updater.ps1'; Params = '-Check, -LogPath <path>' }
        )
        foreach ($entry in $scripts) {
            $text = [IO.File]::ReadAllText((Join-Path $script:RepoRoot $entry.Path))
            $initIndex = $text.IndexOf('Initialize-ProjectLanguageConfig')
            $hintIndex = $text.IndexOf('Write-ProjectStartupHint -Parameters ''' + $entry.Params + '''')
            $initIndex | Should -BeGreaterThan -1 -Because $entry.Path
            $hintIndex | Should -BeGreaterThan $initIndex -Because "$($entry.Path) shows the hint after resolving the language"
        }
    }

    It 'Shows the startup language hint in every launcher that does not start an engine' {
        foreach ($name in @('Clear-DnsClientCache.bat', 'Repair-Windows.bat', 'Reset-Windows-Update.bat', 'WinGet-Upgrade.bat')) {
            $text = [IO.File]::ReadAllText((Join-Path $script:RepoRoot ('Scripts\' + $name)))
            $text | Should -Match '(?m)^set "MSG_LANGHINT=Language: %PROJLANG%.*Config\.ini.*Language=EN or TR.*; Parameters:' -Because $name
            $text | Should -Match '(?m)^echo %MSG_LANGHINT%\r?$' -Because $name
        }
    }

    It 'Stores the helper as UTF-8 with BOM and CRLF endings' {
        $bytes = [IO.File]::ReadAllBytes($script:HelperPath)
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue
        $text = [IO.File]::ReadAllText($script:HelperPath)
        $text | Should -Not -Match "(?<!`r)`n"
    }
}

# The encoding rule in AGENTS.md section "Language and Character" can rot
# silently: Windows PowerShell misreads a script that has no byte order mark
# with the legacy ANSI code page, so Turkish text inside a string or a regex
# character class changes meaning on every host whose ANSI page is not UTF-8.
# This guard reads the tracked tree and fails by name.

BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

    function Test-ScriptHasBom {
        param([byte[]]$Bytes)
        return ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF)
    }

    function Get-EncodingViolation {
        param([string[]]$Paths, [string]$RepoRoot = $script:Root)
        $bad = @()
        foreach ($path in $Paths) {
            if ([string]::IsNullOrWhiteSpace($path)) { continue }
            if ($path -notmatch '\.ps1$') { continue }
            $full = if ([IO.Path]::IsPathRooted($path)) { $path } else { Join-Path $RepoRoot $path }
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
            $bytes = [IO.File]::ReadAllBytes($full)
            if (Test-ScriptHasBom -Bytes $bytes) { continue }
            $text = [Text.Encoding]::UTF8.GetString($bytes)
            # A case-insensitive -match on a negated ASCII range misfires under a
            # Turkish culture ("I" folds to dotless "i"), so the check is ordinal.
            if ([regex]::IsMatch($text, '[^\x00-\x7F]')) {
                $bad += ('{0} : UTF-8 without BOM but the source contains non-ASCII' -f $path)
            }
        }
        return $bad
    }
}

Describe 'PowerShell source encoding' {
    It 'Declares the BOM rule in the agent guide' {
        $canonical = [IO.File]::ReadAllText((Join-Path $script:Root 'AGENTS.md'))
        $canonical | Should -Match 'PowerShell 5\.1 scripts are saved UTF-8 with BOM'
    }

    It 'Keeps every tracked PowerShell source with non-ASCII text UTF-8 with BOM' {
        $tracked = @(git -C $script:Root ls-files '*.ps1')
        $tracked.Count | Should -BeGreaterThan 0
        $bad = @(Get-EncodingViolation -Paths $tracked)
        $bad | Should -BeNullOrEmpty -Because ('encoding drift: ' + ($bad -join '; '))
    }

    It 'Reports a BOM-less non-ASCII script' {
        $probe = Join-Path ([IO.Path]::GetTempPath()) ('encoding-probe-' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            # Assemble the damage at run time so no damaged file lives in the tree.
            # The Turkish letters are built from code points, so this test file
            # stays ASCII and never needs the BOM it is enforcing.
            $text = '# T' + [char]0x00FC + 'rkiye' + "`r`n" + '$s = ''' + 'i' + [char]0x00E7 + 'in''' + "`r`n"
            [IO.File]::WriteAllText($probe, $text, (New-Object Text.UTF8Encoding($false)))
            $found = @(Get-EncodingViolation -Paths @($probe))
            $found.Count | Should -Be 1
            $found[0] | Should -Match 'without BOM'
        } finally {
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Accepts a BOM script with non-ASCII text and a pure ASCII script' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('encoding-ok-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        try {
            $withBom = Join-Path $dir 'WithBom.ps1'
            [IO.File]::WriteAllText($withBom, ('# T' + [char]0x00FC + 'rkiye' + "`r`n"), (New-Object Text.UTF8Encoding($true)))
            $plain = Join-Path $dir 'Plain.ps1'
            [IO.File]::WriteAllText($plain, "# ASCII only`r`n", (New-Object Text.UTF8Encoding($false)))
            @(Get-EncodingViolation -Paths @($withBom, $plain)).Count | Should -Be 0
        } finally {
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

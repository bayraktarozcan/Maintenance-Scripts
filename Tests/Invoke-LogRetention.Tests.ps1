# Pester tests for Tools/Invoke-LogRetention.ps1.
# The helper runs for real against fixtures under TestDrive; no project log is
# read or changed. It pins the two limits (newest count, age), the index shape
# (newest first, an Old-Logs section) and the rule that no record is lost.

BeforeAll {
    $script:Tool = Join-Path $PSScriptRoot '..\Tools\Invoke-LogRetention.ps1'
    $script:PsExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell' }

    function Invoke-Retention {
        param([string]$Directory, [int]$Keep = 10, [int]$MaxAgeDays = 10)
        & $script:PsExe -NoProfile -File $script:Tool -LogDir $Directory -Keep $Keep -MaxAgeDays $MaxAgeDays
        $LASTEXITCODE | Should -Be 0
    }

    function New-RetentionFixture {
        param(
            [string]$Root,
            [int]$Count = 15,
            [int[]]$AgesInDays,
            [switch]$WithBom,
            [switch]$NoHeader
        )
        $logDir = Join-Path $Root 'Demo-Logs'
        $null = New-Item -ItemType Directory -Path $logDir -Force
        $ages = if ($AgesInDays) { $AgesInDays } else { 1..$Count }
        $lines = New-Object System.Collections.Generic.List[string]
        if (-not $NoHeader) {
            $lines.Add('Script: Demo - Dir: ' + (Resolve-Path $logDir).Path + ' - Created: 20260101_000000')
        }
        for ($i = 0; $i -lt $ages.Count; $i++) {
            $age = $ages[$i]
            # Names carry a sortable stamp so the fixture order is explicit.
            $stamp = '2026' + ('{0:D2}' -f (12 - [int]([math]::Floor($age / 28)))) + ('{0:D2}' -f (28 - ($age % 28))) + '_120000'
            $name = 'Demo_{0:D3}_{1}.txt' -f ($ages.Count - $i), $stamp
            $file = Join-Path $logDir $name
            [IO.File]::WriteAllText($file, "log age $age")
            (Get-Item -LiteralPath $file).LastWriteTime = (Get-Date).AddDays(-$age)
            $lines.Add($stamp + ' ' + $file)
        }
        $encoding = if ($WithBom) { New-Object System.Text.UTF8Encoding($true) } else { New-Object System.Text.UTF8Encoding($false) }
        # A fixed CRLF keeps the fixture identical on Windows and Linux; the
        # helper must preserve what it reads.
        [IO.File]::WriteAllText((Join-Path $logDir 'index.txt'), (($lines -join "`r`n") + "`r`n"), $encoding)
        return $logDir
    }

    function Get-IndexLines([string]$LogDir) {
        return @([IO.File]::ReadAllLines((Join-Path $LogDir 'index.txt')))
    }
}

Describe 'Invoke-LogRetention limits' {
    It 'Keeps the newest logs and moves the rest into Old-Logs' {
        $logDir = New-RetentionFixture -Root $TestDrive -Count 15
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365

        $active = @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt')
        $archived = @(Get-ChildItem -LiteralPath (Join-Path $logDir 'Old-Logs') -File -Filter 'Demo_*.txt')
        $active.Count | Should -Be 10
        $archived.Count | Should -Be 5
        $oldestActive = ($active | Sort-Object Name | Select-Object -First 1).Name
        $newestArchived = ($archived | Sort-Object Name | Select-Object -Last 1).Name
        $oldestActive | Should -BeGreaterThan $newestArchived
    }

    It 'Creates Old-Logs when it is missing' {
        $logDir = Join-Path $TestDrive 'no-old-folder'
        $null = New-Item -ItemType Directory -Path $logDir -Force
        [IO.File]::WriteAllText((Join-Path $logDir 'Demo_20261201_120000.txt'), 'x')
        Invoke-Retention -Directory $logDir -Keep 0 -MaxAgeDays 365
        (Test-Path -LiteralPath (Join-Path $logDir 'Old-Logs')) | Should -BeTrue
    }

    It 'Archives a log older than the age limit even inside the count window' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'age') -AgesInDays @(1, 2, 20)
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 10
        @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 2
        @(Get-ChildItem -LiteralPath (Join-Path $logDir 'Old-Logs') -File -Filter 'Demo_*.txt').Count | Should -Be 1
    }

    It 'Keeps a log newer than the age limit when the count is below the limit' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'fresh') -AgesInDays @(1, 2)
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 10
        @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 2
    }

    It 'Defaults to ten logs and ten days' {
        $text = [IO.File]::ReadAllText($script:Tool)
        $text | Should -Match '\[int\]\$Keep = 10'
        $text | Should -Match '\[int\]\$MaxAgeDays = 10'
        $text | Should -Match '\[int\]\$LockTimeoutSeconds = 30'
    }

    It 'Reads the age from the trailing stamp, not from a later touch' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'stamp') -Count 3
        $file = @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt')[0]
        $renamed = Join-Path $logDir 'Demo_20200101_120000.txt'
        Move-Item -LiteralPath $file.FullName -Destination $renamed
        (Get-Item -LiteralPath $renamed).LastWriteTime = (Get-Date)
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 10
        (Test-Path -LiteralPath $renamed) | Should -BeFalse
        (Test-Path -LiteralPath (Join-Path $logDir 'Old-Logs\Demo_20200101_120000.txt')) | Should -BeTrue
    }

    It 'Treats a future timestamp as new and still bounds the folder by count' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'future') -Count 12
        $newest = @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt' | Sort-Object Name -Descending)[0]
        $newest.LastWriteTime = (Get-Date).AddDays(30)
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 10
    }

    It 'Leaves the folder to a run that already holds the lock' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'locked') -Count 5
        $null = New-Item -ItemType Directory -Path (Join-Path $logDir 'Old-Logs') -Force
        $indexPath = Join-Path $logDir 'index.txt'
        $before = (Get-FileHash -LiteralPath $indexPath).Hash
        $holder = [IO.File]::Open((Join-Path $logDir 'Old-Logs\.retention.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        try {
            & $script:PsExe -NoProfile -File $script:Tool -LogDir $logDir -Keep 2 -MaxAgeDays 365 -LockTimeoutSeconds 1 2>$null
            $LASTEXITCODE | Should -Be 0
            (Get-FileHash -LiteralPath $indexPath).Hash | Should -Be $before
            @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 5
        } finally {
            $holder.Dispose()
        }
    }

    It 'Keeps one consistent index when real processes run at the same time' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'parallel') -Count 40
        $indexPath = Join-Path $logDir 'index.txt'
        $stampsBefore = @([IO.File]::ReadAllLines($indexPath) | Where-Object { $_ -match '^\d{8}_\d{6}\s' } | ForEach-Object { ($_ -split ' ')[0] })

        $arguments = @('-NoProfile', '-File', $script:Tool, '-LogDir', $logDir, '-Keep', '10', '-MaxAgeDays', '365', '-LockTimeoutSeconds', '30')
        $argumentLine = ($arguments | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
        $processes = @()
        for ($i = 1; $i -le 4; $i++) {
            $startInfo = New-Object System.Diagnostics.ProcessStartInfo
            $startInfo.FileName = $script:PsExe
            $startInfo.Arguments = $argumentLine
            $startInfo.UseShellExecute = $false
            $startInfo.CreateNoWindow = $true
            $startInfo.RedirectStandardOutput = $true
            $startInfo.RedirectStandardError = $true
            $processes += [System.Diagnostics.Process]::Start($startInfo)
        }
        foreach ($process in $processes) { $process.WaitForExit() }

        $errors = @($processes | ForEach-Object { $_.StandardError.ReadToEnd() } | Where-Object { $_.Trim() })
        foreach ($process in $processes) { $process.ExitCode | Should -Be 0 -Because ($errors -join ' / ') }

        @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 10
        $lines = [IO.File]::ReadAllLines($indexPath)
        $oldAt = [Array]::IndexOf($lines, 'Old-Logs')
        $oldAt | Should -Be 11
        $stampsAfter = @($lines | Where-Object { $_ -match '^\d{8}_\d{6}\s' } | ForEach-Object { ($_ -split ' ')[0] })
        ($stampsAfter | Sort-Object) | Should -Be ($stampsBefore | Sort-Object)
        foreach ($entry in @($lines | Where-Object { $_ -match '^\d{8}_\d{6}\s' })) {
            (Test-Path -LiteralPath ($entry -split ' ', 2)[1]) | Should -BeTrue -Because $entry
        }
    }

    It 'Never moves index.txt or the Old-Logs folder' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'untouched') -Count 3
        Invoke-Retention -Directory $logDir -Keep 0 -MaxAgeDays 365
        (Test-Path -LiteralPath (Join-Path $logDir 'index.txt')) | Should -BeTrue
        (Test-Path -LiteralPath (Join-Path $logDir 'Old-Logs') -PathType Container) | Should -BeTrue
    }
}

Describe 'Invoke-LogRetention index' {
    It 'Lists the newest active entry first and puts archived entries below an Old-Logs line' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'shape') -AgesInDays @(1, 2, 3, 4, 5)
        Invoke-Retention -Directory $logDir -Keep 2 -MaxAgeDays 365

        $lines = Get-IndexLines $logDir
        $lines[0] | Should -Match '^Script: Demo'
        @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 2 -Because ($lines -join ' / ')
        $oldAt = [Array]::IndexOf($lines, 'Old-Logs')
        $oldAt | Should -Be 3 -Because ($lines -join ' / ')
        $activeStamps = @($lines[1..($oldAt - 1)] | ForEach-Object { ($_ -split ' ')[0] })
        $archivedStamps = @($lines[($oldAt + 1)..($lines.Count - 1)] | ForEach-Object { ($_ -split ' ')[0] })
        $activeStamps.Count | Should -Be 2
        $archivedStamps.Count | Should -Be 3
        ($activeStamps -join ',') | Should -Be ((@($activeStamps | Sort-Object -Descending) -join ','))
        ($archivedStamps -join ',') | Should -Be ((@($archivedStamps | Sort-Object -Descending) -join ','))
        $activeStamps[-1] | Should -BeGreaterThan $archivedStamps[0]
    }

    It 'Rewrites the path of every moved entry and keeps every record' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'records') -Count 12
        $before = @(Get-IndexLines $logDir)
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        $after = @(Get-IndexLines $logDir)

        $beforeEntries = @($before | Where-Object { $_ -match '^\d{8}_\d{6}\s' })
        $afterEntries = @($after | Where-Object { $_ -match '^\d{8}_\d{6}\s' })
        $afterEntries.Count | Should -Be $beforeEntries.Count
        ($afterEntries | ForEach-Object { ($_ -split ' ')[0] }) | Should -Be ($beforeEntries | ForEach-Object { ($_ -split ' ')[0] })

        foreach ($entry in $afterEntries) {
            $path = ($entry -split ' ', 2)[1]
            (Test-Path -LiteralPath $path) | Should -BeTrue -Because $entry
        }
        $archived = @($afterEntries | Where-Object { $_ -match '[\\/]Old-Logs[\\/]' })
        $archived.Count | Should -Be 2
    }

    It 'Preserves an unrecognized line and the header verbatim' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'verbatim') -Count 3
        $indexPath = Join-Path $logDir 'index.txt'
        $header = (Get-Content $indexPath -TotalCount 1)
        $text = [IO.File]::ReadAllText($indexPath) -replace "`r`n", "`n"
        [IO.File]::WriteAllText($indexPath, $text + "legacy row without a stamp`n")
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        $lines = Get-IndexLines $logDir
        $lines[0] | Should -Be $header
        $lines[1] | Should -Be 'legacy row without a stamp'
    }

    It 'Preserves the index encoding and line endings' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'encoding') -Count 3 -WithBom
        $indexPath = Join-Path $logDir 'index.txt'
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        $bytes = [IO.File]::ReadAllBytes($indexPath)
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeTrue
        [IO.File]::ReadAllText($indexPath) | Should -Match "`r`n"
    }

    It 'Is idempotent' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'again') -Count 13
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        $first = (Get-FileHash -LiteralPath (Join-Path $logDir 'index.txt')).Hash
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        (Get-FileHash -LiteralPath (Join-Path $logDir 'index.txt')).Hash | Should -Be $first
    }

    It 'Leaves a missing index absent while still moving files' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'no-index') -Count 5
        Remove-Item -LiteralPath (Join-Path $logDir 'index.txt') -Force
        Invoke-Retention -Directory $logDir -Keep 2 -MaxAgeDays 365
        (Test-Path -LiteralPath (Join-Path $logDir 'index.txt')) | Should -BeFalse
        @(Get-ChildItem -LiteralPath $logDir -File -Filter 'Demo_*.txt').Count | Should -Be 2
    }

    It 'Keeps a stale entry that has no file instead of dropping it' {
        $logDir = New-RetentionFixture -Root (Join-Path $TestDrive 'stale') -Count 2
        $indexPath = Join-Path $logDir 'index.txt'
        $missing = Join-Path $logDir 'Demo_gone.txt'
        [IO.File]::AppendAllText($indexPath, "20260101_000000 $missing`r`n")
        Invoke-Retention -Directory $logDir -Keep 10 -MaxAgeDays 365
        $lines = Get-IndexLines $logDir
        @($lines | Where-Object { $_ -match [regex]::Escape($missing) }).Count | Should -Be 1
    }
}

Describe 'Invoke-LogRetention timestamp' {
    BeforeAll {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:Tool, [ref]$tokens, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $definition = $ast.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-LogTimestamp'
        }, $true)
        if (-not $definition) { throw 'Get-LogTimestamp not found' }
        . ([scriptblock]::Create($definition.Extent.Text))
        foreach ($statement in $ast.EndBlock.Statements) {
            if ($statement -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $statement.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $statement.Left.VariablePath.UserPath -like 'script:*') {
                Invoke-Expression $statement.Extent.Text
            }
        }
    }

    It 'Prefers the trailing stamp over the file time' {
        $file = Join-Path $TestDrive 'Demo_20200101_120000.txt'
        [IO.File]::WriteAllText($file, 'x')
        (Get-Item -LiteralPath $file).LastWriteTime = (Get-Date)
        $now = [datetime]::new(2026, 12, 22, 12, 0, 0)
        Get-LogTimestamp -File (Get-Item -LiteralPath $file) -Now $now | Should -Be ([datetime]::new(2020, 1, 1, 12, 0, 0))
    }

    It 'Falls back to the file time without a stamp' {
        $file = Join-Path $TestDrive 'NoStamp.txt'
        [IO.File]::WriteAllText($file, 'x')
        $past = (Get-Date).AddDays(-5)
        (Get-Item -LiteralPath $file).LastWriteTime = $past
        $result = Get-LogTimestamp -File (Get-Item -LiteralPath $file) -Now (Get-Date)
        [math]::Abs(($result - $past).TotalSeconds) | Should -BeLessThan 2
    }

    It 'Reads a future file time as now' {
        $file = Join-Path $TestDrive 'Future.txt'
        [IO.File]::WriteAllText($file, 'x')
        (Get-Item -LiteralPath $file).LastWriteTime = (Get-Date).AddDays(30)
        $now = Get-Date
        Get-LogTimestamp -File (Get-Item -LiteralPath $file) -Now $now | Should -Be $now
    }

    It 'Reads a future stamp as now' {
        $future = (Get-Date).AddDays(30)
        $file = Join-Path $TestDrive ('Demo_' + $future.ToString('yyyyMMdd_HHmmss') + '.txt')
        [IO.File]::WriteAllText($file, 'x')
        $now = Get-Date
        Get-LogTimestamp -File (Get-Item -LiteralPath $file) -Now $now | Should -Be $now
    }
}

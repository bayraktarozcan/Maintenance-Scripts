# Pester tests for Tools/Invoke-StreamedCommand.ps1.
# A generated .cmd stub proves that output reaches the console and output file
# before the command finishes, that stderr is merged, and that the command's
# exit code is returned unchanged. Never runs winget.

# cmd.exe and .cmd stubs exist only on Windows. CI runs Pester on ubuntu-latest,
# so this suite is Windows-only while the static tests stay cross-platform.
$script:HasCmdHost = [System.Environment]::OSVersion.Platform -eq [System.PlatformID]::Win32NT

BeforeAll {
    $script:HelperPath = Join-Path $PSScriptRoot '..\Tools\Invoke-StreamedCommand.ps1'
    $script:PowerShellExe = (Get-Process -Id $PID).Path
    $script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    function New-ChildProcess {
        param([string]$Arguments)
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $script:PowerShellExe
        $startInfo.Arguments = $Arguments
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.StandardOutputEncoding = $script:Utf8NoBom
        $startInfo.StandardErrorEncoding = $script:Utf8NoBom
        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        return $process
    }
}

Describe 'Invoke-StreamedCommand' -Skip:(-not $script:HasCmdHost) {
    It 'Streams lines live, merges stderr, and returns the command exit code' {
        $stubDir = Join-Path $TestDrive 'stub dir'
        $null = New-Item -ItemType Directory -Path $stubDir -Force
        $stubPath = Join-Path $stubDir 'emit.cmd'
        $releasePath = Join-Path $stubDir 'release.tmp'
        $outputPath = Join-Path $TestDrive 'streamed.tmp'
        $stub = @(
            '@echo off'
            'echo first line'
            ':wait'
            'if exist "%~dp0release.tmp" goto released'
            '%SystemRoot%\System32\ping.exe -n 2 127.0.0.1 >nul'
            'goto wait'
            ':released'
            '>&2 echo error line'
            'echo second line'
            'exit /b 7'
        ) -join "`r`n"
        [IO.File]::WriteAllText($stubPath, $stub + "`r`n", $script:Utf8NoBom)

        $arguments = '-NoProfile -File "' + $script:HelperPath + '" -FilePath "' + $stubPath + '" -OutputPath "' + $outputPath + '"'
        $process = New-ChildProcess -Arguments $arguments
        $released = $false
        try {
            $process.Start() | Should -BeTrue
            $firstTask = $process.StandardOutput.ReadLineAsync()

            # The stub waits for release.tmp, so seeing "first line" in the
            # output file before that file exists proves the helper wrote it
            # while the command was still running instead of after exit.
            $deadline = (Get-Date).AddSeconds(15)
            $captured = ''
            while ((Get-Date) -lt $deadline) {
                if (Test-Path -LiteralPath $outputPath) {
                    $stream = [IO.File]::Open($outputPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
                    try {
                        $reader = New-Object System.IO.StreamReader($stream, $script:Utf8NoBom)
                        try { $captured = $reader.ReadToEnd() } finally { $reader.Dispose() }
                    } finally { $stream.Dispose() }
                    if ($captured -match 'first line') { break }
                }
                Start-Sleep -Milliseconds 50
            }
            $captured | Should -Match 'first line'
            $firstTask.Wait(5000) | Should -BeTrue
            $firstTask.Result | Should -Be 'first line'
            $process.HasExited | Should -BeFalse

            [IO.File]::WriteAllText($releasePath, 'go', $script:Utf8NoBom)
            $released = $true
            $rest = $process.StandardOutput.ReadToEnd()
            $stderr = $process.StandardError.ReadToEnd()
            $process.WaitForExit(15000) | Should -BeTrue

            $process.ExitCode | Should -Be 7
            $stderr | Should -BeNullOrEmpty
            $lines = @($rest -split '\r?\n')
            $lines | Should -Contain 'error line'
            $lines | Should -Contain 'second line'
            [IO.File]::ReadAllLines($outputPath) | Should -Be @('first line', 'error line', 'second line')
        } finally {
            # Release the stub before killing anything so its loop ends on its
            # own; otherwise an early assertion failure can leave a cmd process
            # spinning behind the killed helper.
            if (-not $released -and -not (Test-Path -LiteralPath $releasePath)) {
                try { [IO.File]::WriteAllText($releasePath, 'go', $script:Utf8NoBom) } catch { }
            }
            if (-not $process.HasExited) {
                if (-not $process.WaitForExit(5000)) { $process.Kill() }
            }
            $process.Dispose()
        }
    }

    It 'Passes arguments with spaces as one command tail' {
        $stubDir = Join-Path $TestDrive 'args stub'
        $null = New-Item -ItemType Directory -Path $stubDir -Force
        $stubPath = Join-Path $stubDir 'args.cmd'
        $outputPath = Join-Path $TestDrive 'args-out.tmp'
        $stub = "@echo off`r`necho [%*]`r`nexit /b 0`r`n"
        [IO.File]::WriteAllText($stubPath, $stub, $script:Utf8NoBom)

        $arguments = '-NoProfile -File "' + $script:HelperPath + '" -FilePath "' + $stubPath +
            '" -Arguments "alpha beta --gamma" -OutputPath "' + $outputPath + '"'
        $process = New-ChildProcess -Arguments $arguments
        try {
            $process.Start() | Should -BeTrue
            $stdout = $process.StandardOutput.ReadToEnd()
            $stderr = $process.StandardError.ReadToEnd()
            $process.WaitForExit(15000) | Should -BeTrue
            $process.ExitCode | Should -Be 0
            $stderr | Should -BeNullOrEmpty
            $stdout.Trim() | Should -Be '[alpha beta --gamma]'
            [IO.File]::ReadAllText($outputPath).Trim() | Should -Be '[alpha beta --gamma]'
        } finally {
            if (-not $process.HasExited) { $process.Kill() }
            $process.Dispose()
        }
    }

    It 'Keeps UTF-8 text intact on the console and in the output file' {
        $stubDir = Join-Path $TestDrive 'utf8 stub'
        $null = New-Item -ItemType Directory -Path $stubDir -Force
        $stubPath = Join-Path $stubDir 'utf8.cmd'
        $outputPath = Join-Path $TestDrive 'utf8-out.tmp'
        # Turkish "Guncelleme" with its real dotted letters, built from code
        # points so this test file stays ASCII-only.
        $expected = -join [char[]]@(0x47, 0xFC, 0x6E, 0x63, 0x65, 0x6C, 0x6C, 0x65, 0x6D, 0x65)
        $stub = "@echo off`r`nchcp 65001 >nul`r`necho $expected`r`nexit /b 0`r`n"
        [IO.File]::WriteAllText($stubPath, $stub, $script:Utf8NoBom)

        $arguments = '-NoProfile -File "' + $script:HelperPath + '" -FilePath "' + $stubPath +
            '" -OutputPath "' + $outputPath + '"'
        $process = New-ChildProcess -Arguments $arguments
        try {
            $process.Start() | Should -BeTrue
            $stdout = $process.StandardOutput.ReadToEnd()
            $stderr = $process.StandardError.ReadToEnd()
            $process.WaitForExit(15000) | Should -BeTrue
            $process.ExitCode | Should -Be 0
            $stderr | Should -BeNullOrEmpty
            $stdout.Trim() | Should -Be $expected
            [IO.File]::ReadAllText($outputPath, $script:Utf8NoBom).Trim() | Should -Be $expected
        } finally {
            if (-not $process.HasExited) { $process.Kill() }
            $process.Dispose()
        }
    }
}

# Maintenance Scripts - live command output tee
# Runs one native command with stderr merged into stdout, prints each line as
# soon as it arrives, and writes the same lines to -OutputPath so the caller
# can append them to its log and inspect the captured text afterwards. The
# command's own exit code becomes the helper's exit code.
# Usage: powershell -NoProfile -File Tools/Invoke-StreamedCommand.ps1 `
#          -FilePath winget -Arguments "source update" -OutputPath "$env:TEMP\out.tmp"
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$FilePath,
    [string]$Arguments = '',
    [Parameter(Mandatory = $true)]
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
# winget writes UTF-8; the console and the captured file must keep the same
# bytes so Turkish lines survive both paths unchanged.
try { [Console]::OutputEncoding = $script:Utf8NoBom } catch { }

$commandLine = '"' + $FilePath + '"'
if (-not [string]::IsNullOrEmpty($Arguments)) {
    $commandLine += ' ' + $Arguments
}
# cmd merges stderr into the redirected stdout handle so one reader sees both
# in order; /s strips only the outer quote pair around the executable token.
$commandLine += ' 2>&1'

$startInfo = New-Object System.Diagnostics.ProcessStartInfo
$startInfo.FileName = if ([string]::IsNullOrWhiteSpace($env:ComSpec)) { 'cmd.exe' } else { $env:ComSpec }
$startInfo.Arguments = '/d /s /c "' + $commandLine + '"'
$startInfo.UseShellExecute = $false
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardError = $false
$startInfo.StandardOutputEncoding = $script:Utf8NoBom

$outputDirectory = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($OutputPath))
if (-not [string]::IsNullOrEmpty($outputDirectory) -and -not (Test-Path -LiteralPath $outputDirectory)) {
    $null = New-Item -ItemType Directory -Path $outputDirectory -Force
}

$process = $null
$reader = $null
$writer = $null
$exitCode = 1
try {
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    $writer = New-Object System.IO.StreamWriter($OutputPath, $false, $script:Utf8NoBom)
    $writer.AutoFlush = $true
    if (-not $process.Start()) {
        throw ('Could not start ' + $FilePath)
    }
    $reader = $process.StandardOutput
    while ($null -ne ($line = $reader.ReadLine())) {
        [Console]::Out.WriteLine($line)
        [Console]::Out.Flush()
        $writer.WriteLine($line)
    }
    $process.WaitForExit()
    $exitCode = $process.ExitCode
} finally {
    if ($null -ne $reader) { $reader.Dispose() }
    if ($null -ne $writer) { $writer.Dispose() }
    if ($null -ne $process) { $process.Dispose() }
}

exit $exitCode

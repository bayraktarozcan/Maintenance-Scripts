# Maintenance Scripts - local quality gate
# Runs the local counterparts of the checks declared in the CI workflows
# (validate.yml, quality.yml, hygiene.yml, link-check.yml):
#   Syntax     - PowerShell parser over every .ps1 file in the tree
#   Analyzer   - PSScriptAnalyzer over every tracked .ps1 (repository settings)
#   Whitespace - trailing-whitespace scan of added lines (HEAD)
#   Mojibake   - Tools/Check-Mojibake.ps1 -Files (tracked files)
#   Commits    - Tools/Check-Mojibake.ps1 -Commits on HEAD (message/author)
#   Pester     - ./Tests suite (latest Pester)
#   Hygiene    - actionlint over .github/workflows (required)
# LinkCheck  - lychee over tracked '*.md' files (required; fetches URLs over the network)
# Usage: powershell -NoProfile -File Tools/Invoke-Gate.ps1 [-List]
# -List prints the check names without running them (for parity tests).
# Exits 0 when every check passes, 1 otherwise.
[CmdletBinding()]
param(
    [switch]$List
)

$script:Checks = @('Syntax', 'Analyzer', 'Whitespace', 'LineEndings', 'Mojibake', 'Commits', 'Pester', 'Hygiene', 'LinkCheck')

if ($List) {
    $script:Checks
    return
}

$script:Root = Split-Path -Parent $PSScriptRoot
$script:Failed = 0
$script:PsExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell' }

function Invoke-GateStep([string]$Name, [scriptblock]$Body) {
    Write-Output ("[..] " + $Name)
    try {
        & $Body
        Write-Output ("[ok] " + $Name)
    } catch {
        $script:Failed = 1
        Write-Output ("[FAIL] " + $Name + ": " + $_.Exception.Message)
    }
}

Invoke-GateStep 'Syntax' {
    $errs = $null
    Get-ChildItem -Recurse -Filter *.ps1 -Path $script:Root | ForEach-Object {
        $toks = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$toks, [ref]$errs)
    }
    if ($errs.Count -gt 0) {
        $errs | ForEach-Object { Write-Output $_.Message }
        throw ($errs.Count.ToString() + " syntax errors")
    }
}

Invoke-GateStep 'Analyzer' {
    # Same command as CI: every tracked .ps1 against the repository settings.
    $analyzerModule = Get-Module -ListAvailable -Name PSScriptAnalyzer | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $analyzerModule) { throw "PSScriptAnalyzer is not installed; run Tools/Install-Dependencies.ps1" }
    Import-Module $analyzerModule.Path -Force
    $settings = Join-Path $script:Root '.github\linters\PSScriptAnalyzerSettings.psd1'
    if (-not (Test-Path -LiteralPath $settings)) { throw "analyzer settings not found: $settings" }
    $files = @(& git -C $script:Root ls-files '*.ps1')
    if ($LASTEXITCODE -ne 0) { throw "git ls-files failed" }
    $findings = @()
    foreach ($file in $files) {
        $findings += @(Invoke-ScriptAnalyzer -Path (Join-Path $script:Root $file) -Settings $settings)
    }
    if ($findings.Count -gt 0) {
        $findings | ForEach-Object { Write-Output ("{0}:{1} [{2}] {3}" -f $_.ScriptName, $_.Line, $_.RuleName, $_.Message) }
        throw ($findings.Count.ToString() + " analyzer finding(s)")
    }
}

Invoke-GateStep 'Whitespace' {
    $hits = git show --format= --unified=0 HEAD | Select-String -Pattern '^\+.*[ \t]+$'
    if ($hits) {
        $hits | ForEach-Object { Write-Output $_.Line }
        throw "trailing whitespace in added lines"
    }
}

Invoke-GateStep 'LineEndings' {
    & $script:PsExe -NoProfile -File (Join-Path $script:Root 'Tools\Check-LineEndings.ps1') -Root $script:Root
    if ($LASTEXITCODE -ne 0) { throw "line-ending findings present" }
}

Invoke-GateStep 'Mojibake' {
    & $script:PsExe -NoProfile -File (Join-Path $script:Root 'Tools\Check-Mojibake.ps1') -Files
    if ($LASTEXITCODE -ne 0) { throw "mojibake findings present" }
}

Invoke-GateStep 'Commits' {
    & $script:PsExe -NoProfile -File (Join-Path $script:Root 'Tools\Check-Mojibake.ps1') -Commits -CommitRange HEAD
    if ($LASTEXITCODE -ne 0) { throw "mojibake findings in HEAD commit" }
}

Invoke-GateStep 'Pester' {
    # Always run with the newest installed Pester: the host may carry several
    # versions across module paths, and auto-loading would take whichever path
    # comes first in PSModulePath instead of the highest version.
    $module = Get-Module -ListAvailable -Name Pester | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $module) { throw "Pester is not installed" }
    Import-Module $module.Path -Force
    # Only tracked suites: a local, untracked test file must not change what the
    # gate verifies compared with CI.
    $relativeTests = @(& git -C $script:Root ls-files 'Tests/*.Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw "git ls-files failed" }
    if ($relativeTests.Count -eq 0) { throw "no tracked test files" }
    $testPaths = @($relativeTests | ForEach-Object { Join-Path $script:Root $_ })
    $result = Invoke-Pester -Path $testPaths -Output Detailed -PassThru
    if ($result.FailedCount -gt 0) { throw ($result.FailedCount.ToString() + " failing tests") }
}

Invoke-GateStep 'Hygiene' {
    if (-not (Get-Command actionlint -ErrorAction SilentlyContinue)) {
        throw "actionlint is not installed; run Tools/Install-Dependencies.ps1"
    }
    Push-Location -LiteralPath $script:Root
    try {
        & actionlint
        if ($LASTEXITCODE -ne 0) { throw "actionlint findings present" }
    } finally {
        Pop-Location
    }
}

Invoke-GateStep 'LinkCheck' {
    Write-Output "[note] LinkCheck fetches URLs over the network."
    if (-not (Get-Command lychee -ErrorAction SilentlyContinue)) {
        throw "lychee is not installed; run Tools/Install-Dependencies.ps1"
    }
    Push-Location -LiteralPath $script:Root
    try {
        $markdown = @(git ls-files -- '*.md')
        if ($LASTEXITCODE -ne 0) { throw "git ls-files failed" }
        if ($markdown.Count -eq 0) { throw "no tracked markdown files" }
        & lychee --no-progress --max-retries 2 --exclude '^https://www\.iso\.org/standard/(77520|86308|86612)\.html$' @markdown
        if ($LASTEXITCODE -ne 0) { throw "lychee found broken links" }
    } finally {
        Pop-Location
    }
}

if ($script:Failed -ne 0) {
    Write-Output "Gate FAILED"
    exit 1
}
Write-Output "Gate passed"
exit 0

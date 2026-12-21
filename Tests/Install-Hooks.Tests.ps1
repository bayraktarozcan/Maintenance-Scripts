# Pester static tests for Tools/Install-Hooks.ps1.
# Installation itself is verified manually against a trial repository; these
# tests pin the standing contract: copy the tracked hooks into .git/hooks,
# keep a .bak of the previous hook, fail on a missing tracked source, verify
# byte identity under -Check, and never point core.hooksPath at .githooks
# (that would bypass a global ggshield wrapper). Never installs anything.

BeforeAll {
    $script:ScriptPath = Join-Path $PSScriptRoot '..\Tools\Install-Hooks.ps1'
    $errs = $null
    $toks = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($script:ScriptPath, [ref]$toks, [ref]$errs)
    if ($errs.Count -gt 0) { throw ('Syntax errors in Install-Hooks.ps1: ' + ($errs.Message -join '; ')) }
    $script:Text = [System.IO.File]::ReadAllText($script:ScriptPath) -replace "`r`n", "`n"
}

Describe 'Install-Hooks contract' {
    It 'Copies the tracked pre-commit and pre-push hooks into the common hooks dir' {
        $script:Text | Should -Match '\$hookNames = @'
        $script:Text | Should -Match "'pre-commit', 'pre-push'"
        $script:Text | Should -Match 'rev-parse --git-common-dir'
        $script:Text | Should -Match 'Join-Path \$commonDir'
        $script:Text | Should -Match '\$script:HooksSourceDirName = ''\.githooks'''
        $script:Text | Should -Match 'Join-Path \(Join-Path \$root \$script:HooksSourceDirName\) \$hookName'
    }

    It 'Preserves the previous hook as .bak before replacing it' {
        $script:Text | Should -Match '\$script:HookBackupSuffix = ''\.bak'''
        $script:Text | Should -Match 'Copy-Item -LiteralPath \$dest -Destination \(\$dest \+ \$script:HookBackupSuffix\) -Force'
        $script:Text | Should -Match '\[bak\]'
    }

    It 'Fails on a missing tracked source instead of skipping silently' {
        $script:Text | Should -Match 'tracked hook source missing'
        $script:Text | Should -Match '\[FAIL\]'
    }

    It 'Verifies byte identity under -Check and reports every state' {
        $script:Text | Should -Match '\[switch\]\$Check'
        $script:Text | Should -Match 'Get-FileHash -LiteralPath'
        $script:Text | Should -Match '\[MISSING\]'
        $script:Text | Should -Match '\[DIFF\]'
        $script:Text | Should -Match '\[ok\]'
    }

    It 'Never points core.hooksPath at .githooks and removes that override' {
        $script:Text | Should -Not -Match 'config\s+(--local\s+)?core\.hooksPath\s+\.githooks'
        $script:Text | Should -Match '\$script:HooksPathSetting = ''core\.hooksPath'''
        $script:Text | Should -Not -Match 'config\s+(--local\s+)?\$script:HooksPathSetting\s+\$script:HooksSourceDirName'
        $script:Text | Should -Match 'config --local --unset \$script:HooksPathSetting'
    }

    It 'Never self-elevates' {
        $script:Text | Should -Not -Match 'RunAs|Start-Process|-Verb RunAs'
    }
}

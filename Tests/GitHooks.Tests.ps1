# The bundled pre-push hook must run the same local gate CI declares, not only
# the commit-message encoding check.

BeforeAll {
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:Hook = Join-Path $script:RepoRoot '.githooks/pre-push'
    $script:Gate = Join-Path $script:RepoRoot 'Tools/Invoke-Gate.ps1'
}

Describe 'Pre-push gate invariants' {
    It 'Keeps the tracked hook and gate files' {
        Test-Path -LiteralPath $script:Hook | Should -BeTrue
        Test-Path -LiteralPath $script:Gate | Should -BeTrue
    }

    It 'Runs the local gate after the per-ref mojibake checks' {
        $text = [IO.File]::ReadAllText($script:Hook)
        $text | Should -Match 'GIT=git'
        $text | Should -Match 'PS7=pwsh'
        $text | Should -Match 'PS51=powershell'
        $text | Should -Match 'MOJIBAKE_CHECK=Tools/Check-Mojibake\.ps1'
        $text | Should -Match '-Commits -CommitRange'
        $text | Should -Match 'GATE=Tools/Invoke-Gate\.ps1'
        $mojibakeAt = $text.IndexOf('$MOJIBAKE_CHECK" -Commits')
        $gateAt = $text.IndexOf('$root/$GATE')
        $gateAt | Should -BeGreaterThan $mojibakeAt
        $text | Should -Match 'pre-push: local gate failed'
    }

    It 'Fails the push when the gate fails' {
        $text = [IO.File]::ReadAllText($script:Hook)
        $text | Should -Match 'if ! "\$PS" -NoProfile -File "\$root/\$GATE"'
        $text | Should -Match 'failed=1'
    }

    It 'Rejects an unsigned or lightweight tag push' {
        $text = [IO.File]::ReadAllText($script:Hook)
        $text | Should -Match 'refs/tags/\*'
        $text.Contains('"$GIT" tag -v') | Should -BeTrue
        $text | Should -Match 'not an annotated tag'
        $text | Should -Match 'no valid GPG signature'
        $tagAt = $text.IndexOf('refs/tags/*')
        $tagAt | Should -BeGreaterThan -1
        $text.IndexOf('failed=1', $tagAt) | Should -BeGreaterThan $tagAt
    }
}

Describe 'Pre-commit secret scan invariants' {
    BeforeAll {
        $script:PreCommit = Join-Path $script:RepoRoot '.githooks/pre-commit'
        $script:PreCommitText = [IO.File]::ReadAllText($script:PreCommit)
    }

    It 'Keeps the tracked pre-commit hook' {
        Test-Path -LiteralPath $script:PreCommit | Should -BeTrue
    }

    It 'Starts with the sh shebang and stays ASCII with LF endings' {
        $bytes = [IO.File]::ReadAllBytes($script:PreCommit)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
        ($script:PreCommitText -split "`n")[0].TrimEnd("`r") | Should -BeExactly '#!/bin/sh'
        $script:PreCommitText | Should -Not -Match "`r`n"
    }

    It 'Runs the mojibake staged check before the secret scan' {
        $mojibakeAt = $script:PreCommitText.IndexOf('$MOJIBAKE_CHECK" -Files -Staged')
        $gitleaksAt = $script:PreCommitText.IndexOf('"$GITLEAKS" git --staged')
        $mojibakeAt | Should -BeGreaterThan 0
        $gitleaksAt | Should -BeGreaterThan $mojibakeAt
    }

    It 'Fails closed with the measured staged gitleaks mode' {
        # Regression: the hook used the deprecated protect mode and only
        # warned when gitleaks was missing, so a host without the binary
        # committed unscanned. The staged git mode is the measured one; the
        # dedicated pre-commit mode scanned 0 bytes and passed planted
        # secrets, so it must never appear as a command here.
        $script:PreCommitText | Should -Match 'GITLEAKS=gitleaks'
        $script:PreCommitText.Contains('"$GITLEAKS" git --staged --redact=100 --exit-code 1 .') | Should -BeTrue
        $script:PreCommitText | Should -Match 'gitleaks not found; secret scan cannot run, refusing the commit'
        $script:PreCommitText | Should -Not -Match 'gitleaks\s+git\s+--pre-commit'
        $script:PreCommitText | Should -Not -Match '\$GITLEAKS"?\s+git\s+--pre-commit'
        $script:PreCommitText | Should -Not -Match 'gitleaks protect'
        $script:PreCommitText | Should -Not -Match '\$GITLEAKS"?\s+protect'
        $script:PreCommitText | Should -Not -Match 'secret scan skipped'
    }
}

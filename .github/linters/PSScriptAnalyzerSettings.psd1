# PSScriptAnalyzer settings for this repository.
# The default rule set stays in force except for the rules below, each of which
# fires on a pattern this project keeps on purpose. Every other rule is a gate:
# Invoke-Gate.ps1 runs the analyzer over every tracked .ps1 with this file, and
# validate.yml / the GitLab validate job run the same command in CI.
@{
    Severity = @('Error', 'Warning')
    ExcludeRules = @(
        # Console output IS the product UI in the launchers and engines; they
        # write visible lines with Write-Host on purpose.
        'PSAvoidUsingWriteHost'
        # A best-effort cleanup path (delete the unverified copy, restore a
        # preference) has nothing useful to report when it fails.
        'PSAvoidUsingEmptyCatchBlock'
        # Function names are established product vocabulary (Get-BraveNightlyProcesses,
        # Show-PlanItems); renaming them would churn call sites and tests.
        'PSUseSingularNouns'
        # These are interactive scripts, not cmdlets: each state-changing step is
        # gated by its own explicit consent prompt, not by ShouldProcess.
        'PSUseShouldProcessForStateChangingFunctions'
        # A parameter can be read only on one branch or kept for a stable command
        # line; the analyzer cannot see that use.
        'PSReviewUnusedParameter'
        # Established verbs used across the project (Run-Command, Clean-OldReports,
        # Normalize-Text, Walk-Json).
        'PSUseApprovedVerbs'
        # Write-Log is a project-wide convention implemented by each script.
        'PSAvoidOverwritingBuiltInCmdlets'
        # Write-Log and Pester's shared scope make the analyzer's static view
        # wrong here: a variable assigned in one scope is read dynamically or
        # from another It block.
        'PSUseDeclaredVarsMoreThanAssignments'
        # Invoke-Expression appears only in tests, to evaluate the project's own
        # constant lines and fixture text; Invoke-Gate.Tests.ps1 forbids it in
        # the shipped scripts and tools.
        'PSAvoidUsingInvokeExpression'
    )
}

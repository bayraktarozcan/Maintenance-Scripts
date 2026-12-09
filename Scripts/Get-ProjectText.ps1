<#
.SYNOPSIS
    Resolves the product language and selects the matching message text.

.DESCRIPTION
    English is the default. Turkish is enabled only when Scripts/Config.ini
    contains a Language=TR entry. A missing, unreadable, or malformed config
    keeps English.

    Scripts/Config.ini is local-only: it is git-ignored and never committed.
    The batch launchers call Get-ProjectLanguage so both surfaces share this
    single resolution rule; the tests pin their results to identical values.
#>

$script:ProjectTextConfigPath = Join-Path $PSScriptRoot 'Config.ini'

function Get-ProjectLanguage {
    param([string]$ConfigPath)

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        $ConfigPath = $script:ProjectTextConfigPath
    }

    $language = 'EN'
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return $language }
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return $language }

    try {
        foreach ($line in [System.IO.File]::ReadAllLines($ConfigPath)) {
            if ($line -match '^\s*Language\s*=\s*(?<value>[^;#]*?)\s*(?:[;#].*)?$') {
                if ($Matches['value'].Trim().ToUpperInvariant() -ceq 'TR') {
                    $language = 'TR'
                } else {
                    $language = 'EN'
                }
            }
        }
    } catch {
        return 'EN'
    }

    return $language
}

function Get-ProjectText {
    param(
        [Parameter(Mandatory = $true)][string]$English,
        [Parameter(Mandatory = $true)][string]$Turkish,
        [string]$Language
    )

    if ([string]::IsNullOrWhiteSpace($Language)) { $Language = Get-ProjectLanguage }
    if ($Language -eq 'TR') { return $Turkish }
    return $English
}

function T {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$English,
        [Parameter(Mandatory = $true, Position = 1)][string]$Turkish
    )

    return (Get-ProjectText -English $English -Turkish $Turkish)
}

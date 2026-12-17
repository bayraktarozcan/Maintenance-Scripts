<#
.SYNOPSIS
    Resolves the product language and selects the matching message text.

.DESCRIPTION
    English is the default. Turkish is enabled only when Scripts/Config.ini
    contains a Language=TR entry. A missing, unreadable, or malformed config
    keeps English.

    Initialize-ProjectLanguageConfig confirms the config at startup: when the
    file is absent and a real console can answer, it asks for the language once
    and creates the file with the answer; a noninteractive session (CI, a
    scheduled task) writes nothing and keeps English.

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

function Test-ProjectLanguageInteractive {
    # A prompt is only safe where a person can actually answer it: a CI job or
    # a scheduled task has no console and must keep the English default.
    if (-not [Environment]::UserInteractive) { return $false }
    try {
        if ([Console]::IsInputRedirected) { return $false }
    } catch {
        return $false
    }
    return $true
}

function Read-ProjectLanguageChoice {
    # Bilingual on purpose: no language has been chosen yet.
    Write-Host ''
    Write-Host 'Language / Dil:'
    Write-Host '  [E] English (default)'
    Write-Host '  [T] Türkçe'
    Write-Host 'Scripts\Config.ini was not found. Choose a language and the file is created with your answer.'
    Write-Host 'Scripts\Config.ini bulunamadı. Bir dil seçin; dosya yanıtınızla oluşturulacak.'
    while ($true) {
        Write-Host 'Select / Seçim [E/T] (Enter=English): ' -NoNewline
        $answer = $null
        try {
            $key = [Console]::ReadKey($true)
            $answer = [string]$key.KeyChar
            Write-Host ''
        } catch {
            $answer = Read-Host
        }
        # Drop keys typed ahead or held down: the next prompt in the same
        # console must not read them as its own answer.
        try {
            while ([Console]::KeyAvailable) { $null = [Console]::ReadKey($true) }
        } catch { }
        if ([string]::IsNullOrWhiteSpace($answer)) { return 'EN' }
        $normalized = $answer.Trim().ToUpperInvariant()
        if ($normalized -in @('E', 'EN', 'ENGLISH')) { return 'EN' }
        if ($normalized -in @('T', 'TR', 'TURKCE', 'TURKÇE')) { return 'TR' }
    }
}

function Initialize-ProjectLanguageConfig {
    param([string]$ConfigPath)

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $script:ProjectTextConfigPath }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return 'EN' }
    if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
        return (Get-ProjectLanguage -ConfigPath $ConfigPath)
    }
    if (-not (Test-ProjectLanguageInteractive)) { return 'EN' }

    $language = Read-ProjectLanguageChoice
    try {
        $parent = [IO.Path]::GetDirectoryName($ConfigPath)
        if ($parent) { $null = [IO.Directory]::CreateDirectory($parent) }
        $content = "; Product language: EN (default) or TR.`r`nLanguage=$language`r`n"
        [IO.File]::WriteAllText($ConfigPath, $content, (New-Object System.Text.UTF8Encoding -ArgumentList $false))
        Write-Host ('Language saved / Dil kaydedildi: {0} ({1})' -f $language, $ConfigPath)
    } catch {
        Write-Host ('The language file could not be written; English stays the default. / Dil dosyası yazılamadı; İngilizce varsayılan kalır. {0}' -f $_.Exception.Message)
    }
    return (Get-ProjectLanguage -ConfigPath $ConfigPath)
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

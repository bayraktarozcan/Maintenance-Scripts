<#
.SYNOPSIS
    Resolves the product language and selects the matching message text.

.DESCRIPTION
    English is the default. Turkish is enabled only when Scripts/Config.ini
    contains a Language=TR entry. A missing, unreadable, or malformed config
    keeps English.

    Get-ProjectConfigValue and Set-ProjectConfigValue are the single owner of
    the local config file: entries that cover every script are written as a
    plain Key=Value line, a script-specific preference carries a comment that
    names the script, and the comment is written in the configured language.

    Initialize-ProjectLanguageConfig confirms the config at startup: when the
    language entry is absent and a real console can answer, it asks for the
    language once and saves the answer; a noninteractive session (CI, a
    scheduled task) writes nothing and keeps English.

    Scripts/Config.ini is local-only: it is git-ignored and never committed.
    The batch launchers call Get-ProjectLanguage so both surfaces share this
    single resolution rule; the tests pin their results to identical values.
#>

$script:ProjectTextConfigPath = Join-Path $PSScriptRoot 'Config.ini'

function Get-ProjectConfigPath {
    return $script:ProjectTextConfigPath
}

function Get-ProjectConfigValue {
    # Last active entry wins, exactly like Get-ProjectLanguage; a commented
    # entry never counts. $null means the key is absent or the file cannot be
    # read, an empty string means the key is present with no value.
    param([string]$Key, [string]$ConfigPath)

    if ([string]::IsNullOrWhiteSpace($Key)) { return $null }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $script:ProjectTextConfigPath }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return $null }
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return $null }

    $value = $null
    try {
        $pattern = '^\s*' + [regex]::Escape($Key) + '\s*=\s*(?<value>[^;#]*?)\s*(?:[;#].*)?$'
        foreach ($line in [System.IO.File]::ReadAllLines($ConfigPath)) {
            if ($line -match $pattern) { $value = $Matches['value'].Trim() }
        }
    } catch {
        return $null
    }
    return $value
}

function Set-ProjectConfigValue {
    # Writes one setting as a plain line, preceded by an optional comment that
    # the caller has already resolved in the product language. Every other
    # line is kept; an old active entry for the key is dropped so the
    # last-wins reader cannot see a stale value above the new one.
    param(
        [string]$Key,
        [string]$Value,
        [string]$Comment,
        [string]$ConfigPath
    )

    if ([string]::IsNullOrWhiteSpace($Key)) { return $false }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = $script:ProjectTextConfigPath }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return $false }

    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
        try {
            foreach ($line in [System.IO.File]::ReadAllLines($ConfigPath)) { $lines.Add($line) }
        } catch {
            return $false
        }
    }

    $pattern = '^\s*' + [regex]::Escape($Key) + '\s*='
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        if ($lines[$i] -match $pattern) { $lines.RemoveAt($i) }
    }

    if ($lines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($lines[$lines.Count - 1])) { $lines.Add('') }
    if (-not [string]::IsNullOrWhiteSpace($Comment)) { $lines.Add('; ' + $Comment) }
    $lines.Add(('{0}={1}' -f $Key, $Value))

    try {
        $parent = [IO.Path]::GetDirectoryName($ConfigPath)
        if ($parent) { $null = [IO.Directory]::CreateDirectory($parent) }
        [IO.File]::WriteAllText(
            $ConfigPath,
            (($lines.ToArray()) -join "`r`n") + "`r`n",
            (New-Object System.Text.UTF8Encoding -ArgumentList $false)
        )
    } catch {
        return $false
    }
    return $true
}

function Get-ProjectLanguage {
    param([string]$ConfigPath)

    $value = Get-ProjectConfigValue -Key 'Language' -ConfigPath $ConfigPath
    if ($null -ne $value -and $value.ToUpperInvariant() -ceq 'TR') { return 'TR' }
    return 'EN'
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
    Write-Host 'Scripts\Config.ini has no language setting. Choose a language and it is saved with your answer.'
    Write-Host 'Scripts\Config.ini dosyasında dil ayarı yok. Bir dil seçin; yanıtınızla kaydedilecek.'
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

    # The language entry, not the file, is what matters: a config that exists
    # for another setting still gets the one-time language question.
    $languageValue = Get-ProjectConfigValue -Key 'Language' -ConfigPath $ConfigPath
    if (-not [string]::IsNullOrWhiteSpace($languageValue)) {
        return (Get-ProjectLanguage -ConfigPath $ConfigPath)
    }
    if (-not (Test-ProjectLanguageInteractive)) { return 'EN' }

    $language = Read-ProjectLanguageChoice
    $comment = Get-ProjectText `
        -English 'Product language: EN (default) or TR.' `
        -Turkish 'Ürün dili: EN (varsayılan) veya TR.' `
        -Language $language
    if (Set-ProjectConfigValue -Key 'Language' -Value $language -Comment $comment -ConfigPath $ConfigPath) {
        Write-Host ('Language saved / Dil kaydedildi: {0} ({1})' -f $language, $ConfigPath)
    } else {
        Write-Host 'The language file could not be written; English stays the default. / Dil dosyası yazılamadı; İngilizce varsayılan kalır.'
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

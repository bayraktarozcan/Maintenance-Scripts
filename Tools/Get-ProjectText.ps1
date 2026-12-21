<#
.SYNOPSIS
    Resolves the product language and selects the matching message text.

.DESCRIPTION
    English is the default. Turkish is enabled only when Scripts/Config.ini
    contains a Language=TR entry. A missing, unreadable, or malformed config
    keeps English; an unreadable existing file reports its error and is not
    mistaken for a missing language entry.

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

$script:ProjectTextConfigFileName = 'Config.ini'
$script:ProjectTextConfigFolderName = 'Scripts'
$script:ProjectLanguageKey = 'Language'
$script:ProjectLanguageEnglish = 'EN'
$script:ProjectLanguageTurkish = 'TR'
# The config is user data beside the product launchers, not tooling: it stays
# in Scripts even though this resolver lives in Tools.
$script:ProjectTextConfigPath = Join-Path (Join-Path (Split-Path -Parent $PSScriptRoot) $script:ProjectTextConfigFolderName) $script:ProjectTextConfigFileName

function Get-ProjectConfigPath {
    return $script:ProjectTextConfigPath
}

function Get-ProjectConfigValue {
    # Last active entry wins, exactly like Get-ProjectLanguage; a commented
    # entry never counts. $null means the key is absent or the file cannot be
    # read, an empty string means the key is present with no value. An
    # unreadable existing file is reported through ErrorDetail so a caller
    # cannot mistake it for a missing entry.
    param(
        [string]$Key,
        [string]$ConfigPath,
        [ref]$ErrorDetail
    )

    if ($null -ne $ErrorDetail) { $ErrorDetail.Value = $null }
    if ([string]::IsNullOrWhiteSpace($Key)) { return $null }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Get-ProjectConfigPath }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return $null }
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) { return $null }

    $value = $null
    try {
        $pattern = '^\s*' + [regex]::Escape($Key) + '\s*=\s*(?<value>[^;#]*?)\s*(?:[;#].*)?$'
        foreach ($line in [System.IO.File]::ReadAllLines($ConfigPath)) {
            if ($line -match $pattern) { $value = $Matches['value'].Trim() }
        }
    } catch {
        if ($null -ne $ErrorDetail) { $ErrorDetail.Value = $_.Exception.Message }
        return $null
    }
    return $value
}

function Set-ProjectConfigValue {
    # Writes one setting as a plain line, preceded by an optional comment that
    # the caller has already resolved in the product language. Every other
    # line is kept; an old active entry for the key and its preceding
    # contiguous comment block are dropped so the last-wins reader cannot see
    # a stale value or an orphaned comment above the new one. A failed read or
    # write is reported through ErrorDetail.
    param(
        [string]$Key,
        [string]$Value,
        [string]$Comment,
        [string]$ConfigPath,
        [ref]$ErrorDetail
    )

    if ($null -ne $ErrorDetail) { $ErrorDetail.Value = $null }
    if ([string]::IsNullOrWhiteSpace($Key)) { return $false }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Get-ProjectConfigPath }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return $false }

    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $ConfigPath -PathType Leaf) {
        try {
            foreach ($line in [System.IO.File]::ReadAllLines($ConfigPath)) { $lines.Add($line) }
        } catch {
            if ($null -ne $ErrorDetail) { $ErrorDetail.Value = $_.Exception.Message }
            return $false
        }
    }

    $pattern = '^\s*' + [regex]::Escape($Key) + '\s*='
    $commentPattern = '^\s*[;#]'
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($line in $lines) {
        if ($line -match $pattern) {
            while ($kept.Count -gt 0 -and $kept[$kept.Count - 1] -match $commentPattern) {
                $kept.RemoveAt($kept.Count - 1)
            }
            continue
        }
        $kept.Add($line)
    }
    $lines = $kept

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
        if ($null -ne $ErrorDetail) { $ErrorDetail.Value = $_.Exception.Message }
        return $false
    }
    return $true
}

function Get-ProjectLanguage {
    param([string]$ConfigPath)

    $value = Get-ProjectConfigValue -Key $script:ProjectLanguageKey -ConfigPath $ConfigPath
    $turkish = $script:ProjectLanguageTurkish.ToUpperInvariant()
    if ($null -ne $value -and $value.ToUpperInvariant() -ceq $turkish) { return $script:ProjectLanguageTurkish }
    return $script:ProjectLanguageEnglish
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
    param([string]$ConfigPath)

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Get-ProjectConfigPath }
    Write-Host ''
    Write-Host 'Language / Dil:'
    Write-Host '  [E] English (default)'
    Write-Host '  [T] Türkçe'
    Write-Host ($ConfigPath + ' has no language setting. Choose a language and it is saved with your answer.')
    Write-Host ($ConfigPath + ' dosyasında dil ayarı yok. Bir dil seçin; cevabınızla kaydedilecek.')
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
        if ([string]::IsNullOrWhiteSpace($answer)) { return $script:ProjectLanguageEnglish }
        $normalized = $answer.Trim().ToUpperInvariant()
        if ($normalized -in @('E', 'EN', 'ENGLISH')) { return $script:ProjectLanguageEnglish }
        if ($normalized -in @('T', 'TR', 'TURKCE', 'TURKÇE')) { return $script:ProjectLanguageTurkish }
    }
}

function Initialize-ProjectLanguageConfig {
    param([string]$ConfigPath)

    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath = Get-ProjectConfigPath }
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) { return $script:ProjectLanguageEnglish }

    # The language entry, not the file, is what matters: a config that exists
    # for another setting still gets the one-time language question. An
    # unreadable existing file is reported with its error and keeps English
    # instead of being mistaken for an absent Language entry.
    $readError = $null
    $languageValue = Get-ProjectConfigValue -Key $script:ProjectLanguageKey -ConfigPath $ConfigPath -ErrorDetail ([ref]$readError)
    if (-not [string]::IsNullOrWhiteSpace($readError)) {
        Write-Host ('The language file could not be read; English stays the default. {0} / Dil dosyası okunamadı; İngilizce varsayılan kalır. {0}' -f $readError)
        return $script:ProjectLanguageEnglish
    }
    if (-not [string]::IsNullOrWhiteSpace($languageValue)) {
        return (Get-ProjectLanguage -ConfigPath $ConfigPath)
    }
    if (-not (Test-ProjectLanguageInteractive)) { return $script:ProjectLanguageEnglish }

    $language = Read-ProjectLanguageChoice -ConfigPath $ConfigPath
    $comment = Get-ProjectText `
        -English 'Product language: EN (default) or TR.' `
        -Turkish 'Ürün dili: EN (varsayılan) veya TR.' `
        -Language $language
    $writeError = $null
    if (Set-ProjectConfigValue -Key $script:ProjectLanguageKey -Value $language -Comment $comment -ConfigPath $ConfigPath -ErrorDetail ([ref]$writeError)) {
        Write-Host ('Language saved / Dil kaydedildi: {0} ({1})' -f $language, $ConfigPath)
    } else {
        $detail = ''
        if (-not [string]::IsNullOrWhiteSpace($writeError)) { $detail = ' ' + $writeError }
        Write-Host ('The language file could not be written; English stays the default. / Dil dosyası yazılamadı; İngilizce varsayılan kalır.{0}' -f $detail)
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
    if ($Language -eq $script:ProjectLanguageTurkish) { return $Turkish }
    return $English
}

function Write-ProjectStartupHint {
    param([string]$Parameters = '')

    $configPath = Get-ProjectConfigPath
    $language = Get-ProjectLanguage -ConfigPath $configPath
    $key = $script:ProjectLanguageKey
    $english = 'Language: {0} | Change: open {1} and set {2}=EN or TR' -f $language, $configPath, $key
    $turkish = 'Dil: {0} | Değiştirme: {1} dosyasını açıp {2}=EN veya TR yazın' -f $language, $configPath, $key
    if (-not [string]::IsNullOrWhiteSpace($Parameters)) {
        $english += ' | Parameters: ' + $Parameters
        $turkish += ' | Parametreler: ' + $Parameters
    }
    Write-Host (Get-ProjectText -English $english -Turkish $turkish -Language $language)
}

function T {
    param(
        [Parameter(Mandatory = $true, Position = 0)][string]$English,
        [Parameter(Mandatory = $true, Position = 1)][string]$Turkish
    )

    return (Get-ProjectText -English $English -Turkish $Turkish)
}

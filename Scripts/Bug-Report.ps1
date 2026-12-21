param(
    [ValidateSet('Daily', 'Weekly', 'Monthly')]
    [string]$Period = 'Daily',
    [string]$BasePath
)


[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

$script:ReportPeriodDaily = 'Daily'
$script:ReportPeriodWeekly = 'Weekly'
$script:ReportPeriodMonthly = 'Monthly'
$script:ReportLogFolderName = 'Logs'
$script:ReportFolderName = 'Bug-Report'
$script:ReportLanguageHelperFile = 'Get-ProjectText.ps1'
$script:ReportIndexFileName = 'index.txt'
$script:ReportHtmlExtension = '.html'
$script:ReportHtmlPattern = '*' + $script:ReportHtmlExtension
$script:ReportTimestampFormat = 'yyyyMMdd_HHmmss'
$script:ReportDateDayFormat = 'yyyy-MM-dd'
$script:ReportDateMonthFormat = 'yyyy-MM'
$script:ReportDateDisplayFormat = 'yyyy-MM-dd HH:mm:ss'
$script:ReportSystemLogName = 'System'
$script:ReportApplicationLogName = 'Application'
$script:ReportPrefixBase = 'Bug-Report'
$script:ReportDailyFolderName = 'Daily'
$script:ReportWeeklyFolderName = 'Weekly'
$script:ReportMonthlyFolderName = 'Monthly'
$script:ReportDailyKeep = 30
$script:ReportWeeklyKeep = 4
$script:ReportMonthlyKeep = 3
$script:ReportDailyDays = 1
$script:ReportWeeklyDays = 7
$script:ReportMonthlyDays = 30
$script:ReportHtmlLanguageTurkish = 'TR'
$script:ReportHtmlLangEnglish = 'en'
$script:ReportHtmlLangTurkish = 'tr'
$script:ReportIndexHeaderPrefix = 'Script:'

if ([string]::IsNullOrWhiteSpace($BasePath)) {
    $BasePath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\$script:ReportLogFolderName\$script:ReportFolderName"))
}

# Product text is resolved through the shared language helper. English is the
# default; Scripts/Config.ini selects Turkish with a Language=TR entry. A
# missing config is confirmed at startup: an interactive console is asked once
# and the file is created with the answer.
. (Join-Path $PSScriptRoot $script:ReportLanguageHelperFile)
$null = Initialize-ProjectLanguageConfig
Write-ProjectStartupHint -Parameters '-Period Daily|Weekly|Monthly, -BasePath <path>'

if (-not (Test-Path -LiteralPath $BasePath -PathType Container)) {
    $null = New-Item -ItemType Directory -Force -Path $BasePath
}

$ExcludeProviders = @('Schannel')
$ExcludeEventIds  = @(36882, 36888)

function Format-HtmlSafe {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return [regex]::Replace($Text, '[&<>"\'']', {
        param($m)
        switch ($m.Value) {
            '&'  { '&amp;' }
            '<'  { '&lt;'  }
            '>'  { '&gt;'  }
            '"'  { '&quot;'}
            "'"  { '&#39;' }
        }
    })
}

function Get-CleanEvents {
    param([datetime]$Since, [datetime]$Until = (Get-Date))
    try {
        $all = Get-WinEvent -FilterHashtable @{
            LogName   = @($script:ReportSystemLogName, $script:ReportApplicationLogName)
            Level     = 2
            StartTime = $Since
            EndTime   = $Until
        } -ErrorAction Stop
        return $all | Where-Object {
            ($ExcludeProviders -notcontains $_.ProviderName) -and
            ($ExcludeEventIds -notcontains $_.Id)
        } | Select-Object TimeCreated, LogName, Id, ProviderName, Message
    } catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') {
            return @()
        }
        Write-Warning ((T 'Get-WinEvent failed: ' 'Get-WinEvent başarısız: ') + $_.Exception.Message)
        return @()
    }
}

function New-DarkHtmlReport {
    param(
        [string]$Title,
        [string]$Subtitle,
        [string]$Window,
        [int]$TotalEvents,
        [array]$Events,
        [array]$GroupedByLog,
        [array]$GroupedByProvider,
        [array]$GroupedById,
        [array]$GroupedByDay
    )

    $sb = New-Object System.Text.StringBuilder

    $sTitle = Format-HtmlSafe $Title
    $sSub   = Format-HtmlSafe $Subtitle
    $sWin   = Format-HtmlSafe $Window

    # The report chrome follows the same language switch as the console. Labels
    # are resolved once here so the markup below stays readable.
    $lang = if ((Get-ProjectLanguage) -eq $script:ReportHtmlLanguageTurkish) { $script:ReportHtmlLangTurkish } else { $script:ReportHtmlLangEnglish }

    $lblEvents      = T 'events' 'olay'
    $lblTotalEvents = T 'Total Events' 'Toplam Olay'
    $lblSystemLog   = T 'System Log' 'Sistem Günlüğü'
    $lblAppLog      = T 'Application Log' 'Uygulama Günlüğü'
    $secProviders   = T 'Top Error Providers' 'En Çok Hata Üreten Sağlayıcılar'
    $secIds         = T 'Most Frequent Event Codes' 'En Sık Görülen Olay Kodları'
    $secDays        = T 'Distribution by Day' 'Günlere Göre Dağılım'
    $secAll         = T 'All Events' 'Tüm Olaylar'
    $thProvider     = T 'Provider' 'Sağlayıcı'
    $thCount        = T 'Count' 'Adet'
    $thEventCode    = T 'Event Code' 'Olay Kodu'
    $thDate         = T 'Date' 'Tarih'
    $thEventCount   = T 'Event Count' 'Olay Sayısı'
    $thTime         = T 'Time' 'Zaman'
    $thLog          = T 'Log' 'Günlük'
    $thCode         = T 'Code' 'Kod'
    $thMessage      = T 'Message' 'Mesaj'
    $lblAll         = T 'All' 'Hepsi'
    $lblProvider    = T 'Provider: ' 'Sağlayıcı: '
    $lblEventCode   = T 'Event Code: ' 'Olay Kodu: '
    $phSearch       = T 'Search messages...' 'Mesajda ara...'
    $lblClear       = T 'Clear' 'Temizle'
    $lblSystem      = T 'System' 'Sistem'
    $lblApplication = T 'Application' 'Uygulama'
    $lblStart       = T 'Start' 'Başlangıç'
    $lblEnd         = T 'End' 'Bitiş'
    $lblCreated     = T 'Created: ' 'Oluşturulma: '
    $lblTheme       = T ' &mdash; Dark Theme Report' ' &mdash; Koyu Tema Raporu'

    [void]$sb.Append('<!DOCTYPE html><html lang="' + $lang + '"><head><meta charset="UTF-8">')
    [void]$sb.Append('<meta name="viewport" content="width=device-width,initial-scale=1.0">')
    [void]$sb.Append("<title>$sTitle</title><style>")
    [void]$sb.Append(':root{color-scheme:dark;--color-bg:#000000;--color-surface:#080B09;--color-tint:#101713;--color-text:#C5CDC8;--color-muted:#AEB7B1;--color-subtle:#9AA49E;--color-accent:#9DBFA8;--color-info:#8FB2C9;--color-warn:#C8B07F;--color-border:#242C27;--color-line:#404844;--color-control:#6B756F;--font-sans:"Segoe UI",system-ui,-apple-system,sans-serif;--font-mono:"Cascadia Mono",Consolas,"Courier New",monospace}')
    [void]$sb.Append('*,::before,::after{box-sizing:border-box;margin:0;padding:0}')
    [void]$sb.Append('body{font-family:var(--font-sans);background:var(--color-bg);color:var(--color-text);padding:32px 24px;line-height:1.65;font-size:16px;counter-reset:sec}')
    [void]$sb.Append(':focus-visible{outline:2px solid var(--color-accent);outline-offset:2px}')
    [void]$sb.Append('.hdr{max-width:1200px;margin:0 auto 28px;padding:0 0 24px;display:flex;justify-content:space-between;align-items:center;gap:32px;border-bottom:1px solid var(--color-border)}')
    [void]$sb.Append('.hdr h1{font-size:34px;font-weight:600;letter-spacing:-.5px;line-height:1.2;color:var(--color-text)}')
    [void]$sb.Append('.hdr .m{display:flex;flex-wrap:wrap;align-items:center;gap:8px 20px;margin-top:14px;font-size:14px;color:var(--color-muted)}')
    [void]$sb.Append('.hdr .m span{margin:0}')
    [void]$sb.Append('.bdg{display:inline-flex;align-items:center;gap:8px;padding:5px 14px;border-radius:999px;background:var(--color-tint);border:1px solid var(--color-border);color:var(--color-text);font-size:13px;font-weight:600}')
    [void]$sb.Append('.bdg::before{content:"";width:7px;height:7px;border-radius:50%;background:var(--color-accent)}')
    [void]$sb.Append('.map{flex:none;width:300px;height:auto}')
    [void]$sb.Append('.map .ln{fill:none;stroke:var(--color-line);stroke-width:1.5;stroke-linecap:round;stroke-linejoin:round}')
    [void]$sb.Append('.map .nd{fill:var(--color-bg);stroke:var(--color-accent);stroke-width:1.8}')
    [void]$sb.Append('.map .jn{fill:var(--color-subtle)}')
    [void]$sb.Append('@media (max-width:760px){.map{display:none}}')
    [void]$sb.Append('.g{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:16px;max-width:1200px;margin:0 auto 28px}')
    [void]$sb.Append('.c{position:relative;background:var(--color-surface);border:1px solid var(--color-border);border-radius:8px;padding:22px 20px 16px}')
    [void]$sb.Append('.c::before{content:"";position:absolute;top:-1px;left:20px;width:28px;height:2px;background:var(--color-accent)}')
    [void]$sb.Append('.c .v{font-family:var(--font-mono);font-size:30px;font-weight:600;line-height:1.2;color:var(--color-text)}')
    [void]$sb.Append('.c .l{font-size:13px;font-weight:600;letter-spacing:1px;text-transform:uppercase;color:var(--color-subtle);margin-top:6px}')
    [void]$sb.Append('.s{max-width:1200px;margin:0 auto 28px;background:var(--color-surface);border:1px solid var(--color-border);border-radius:8px;overflow:hidden}')
    [void]$sb.Append('.st{counter-increment:sec;padding:14px 20px;font-size:13px;font-weight:600;letter-spacing:1.3px;text-transform:uppercase;color:var(--color-muted);border-bottom:1px solid var(--color-border)}')
    [void]$sb.Append('.st::before{content:counter(sec,decimal-leading-zero) " / ";color:var(--color-accent)}')
    [void]$sb.Append('table{width:100%;border-collapse:collapse;font-size:14px}')
    [void]$sb.Append('th{color:var(--color-subtle);font-weight:600;text-align:left;padding:10px 14px;border-bottom:1px solid var(--color-border);white-space:nowrap;font-size:13px}')
    [void]$sb.Append('td{padding:10px 14px;border-bottom:1px solid var(--color-border);color:var(--color-text);vertical-align:top}')
    [void]$sb.Append('th:first-child,td:first-child{padding-left:20px}')
    [void]$sb.Append('th:last-child,td:last-child{padding-right:20px}')
    [void]$sb.Append('tbody tr:last-child td{border-bottom:0}')
    [void]$sb.Append('tbody tr:hover td{background:var(--color-tint)}')
    [void]$sb.Append('.sw{overflow-x:auto}')
    [void]$sb.Append('.tp,.te{font-family:var(--font-mono);font-size:13px}')
    [void]$sb.Append('.tp{color:var(--color-info)}')
    [void]$sb.Append('.te{color:var(--color-warn)}')
    [void]$sb.Append('.mc{max-width:480px;word-break:break-word;white-space:pre-wrap;font-size:14px;color:var(--color-text)}')
    [void]$sb.Append('.f{max-width:1200px;margin:0 auto;padding:20px 0 0;color:var(--color-subtle);font-size:13px;border-top:1px solid var(--color-border)}')
    [void]$sb.Append('.filter-bar{max-width:1200px;margin:0 auto 28px;padding:16px 20px;background:var(--color-surface);border:1px solid var(--color-border);border-radius:8px}')
    [void]$sb.Append('.fb-r{display:flex;flex-wrap:wrap;gap:12px;align-items:center}')
    [void]$sb.Append('.fb-r+.fb-r{margin-top:12px}')
    [void]$sb.Append('.filter-bar input[type=text],.filter-bar input[type=datetime-local]{background:var(--color-bg);border:1px solid var(--color-control);border-radius:5px;padding:8px 12px;color:var(--color-text);font-size:14px;font-family:inherit;flex:1;min-width:120px}')
    [void]$sb.Append('.filter-bar input[type=text]::placeholder{color:var(--color-subtle);opacity:1}')
    [void]$sb.Append('.filter-bar input[type=text]:focus,.filter-bar input[type=datetime-local]:focus{border-color:var(--color-accent)}')
    [void]$sb.Append('.filter-bar input[type=datetime-local]{flex:none;min-width:0;color:var(--color-subtle);font-style:italic}')
    [void]$sb.Append('.filter-bar input[type=datetime-local].on{color:var(--color-text);font-style:normal;border-color:var(--color-accent)}')
    [void]$sb.Append('.filter-bar label{color:var(--color-muted);font-size:14px;cursor:pointer;display:inline-flex;align-items:center;gap:8px}')
    [void]$sb.Append('.filter-bar input[type=checkbox]{width:16px;height:16px;accent-color:var(--color-accent);cursor:pointer}')
    [void]$sb.Append('.fcnt{font-family:var(--font-mono);color:var(--color-text);font-size:13px;font-weight:600;margin-left:auto}')
    [void]$sb.Append('.clr{background:transparent;border:1px solid var(--color-control);color:var(--color-text);border-radius:5px;padding:7px 14px;font-size:13px;font-family:inherit;cursor:pointer}')
    [void]$sb.Append('.clr:hover{border-color:var(--color-accent);color:var(--color-accent)}')
    [void]$sb.Append('.dd{position:relative;min-width:200px}')
    [void]$sb.Append('.dd-btn{width:100%;background:var(--color-bg);border:1px solid var(--color-control);border-radius:5px;padding:8px 12px;color:var(--color-text);font-size:14px;font-family:inherit;text-align:left;cursor:pointer;display:flex;justify-content:space-between;align-items:center;gap:12px}')
    [void]$sb.Append('.dd-btn:hover{border-color:var(--color-accent)}')
    [void]$sb.Append('.dd-menu{position:absolute;top:100%;left:0;right:0;background:var(--color-tint);border:1px solid var(--color-line);border-radius:5px;margin-top:4px;padding:6px;max-height:240px;overflow-y:auto;z-index:10;display:none}')
    [void]$sb.Append('.dd.open .dd-menu{display:block}')
    [void]$sb.Append('.dd-menu label{display:flex;align-items:center;gap:8px;padding:6px 8px;color:var(--color-text);font-size:14px;cursor:pointer}')
    [void]$sb.Append('.dd-menu label:hover{background:var(--color-border)}')
    [void]$sb.Append('.dd-menu .dd-all{border-bottom:1px solid var(--color-border);margin-bottom:6px;font-weight:600}')
    [void]$sb.Append('.dd-menu input[type=checkbox]{flex:none}')
    [void]$sb.Append('.dd-arrow{font-size:10px}')
    [void]$sb.Append('.dd.open .dd-arrow{transform:rotate(180deg)}')

    [void]$sb.Append('</style></head><body><div class="hdr"><div class="hd-t"><h1>')
    [void]$sb.Append($sTitle)
    [void]$sb.Append('</h1><div class="m"><span>')
    [void]$sb.Append($sSub)
    [void]$sb.Append('</span><span>')
    [void]$sb.Append($sWin)
    [void]$sb.Append('</span><span class="bdg bdg-err">')
    [void]$sb.Append($TotalEvents)
    [void]$sb.Append(' ' + $lblEvents + '</span></div></div>')
    [void]$sb.Append('<svg class="map" viewBox="810 62 336 124" aria-hidden="true" focusable="false"><path class="ln" d="M822 76 H896 V104 H951"/><path class="ln" d="M896 104 V142 H1012 V119 H1090"/><path class="ln" d="M951 104 V78 H1032"/><path class="ln" d="M1012 142 H1070 V174 H1125"/><path class="ln" d="M1090 119 V82 H1131"/><path class="ln" d="M896 142 H865 V169 H918"/><circle class="nd" cx="822" cy="76" r="4.2"/><circle class="nd" cx="951" cy="104" r="4.2"/><circle class="nd" cx="1032" cy="78" r="4.2"/><circle class="nd" cx="1090" cy="119" r="4.2"/><circle class="nd" cx="1125" cy="174" r="4.2"/><circle class="nd" cx="918" cy="169" r="4.2"/><circle class="jn" cx="896" cy="104" r="2.2"/><circle class="jn" cx="896" cy="142" r="2.2"/><circle class="jn" cx="1012" cy="142" r="2.2"/><circle class="jn" cx="1070" cy="142" r="2.2"/></svg></div>')

    [void]$sb.Append('<div class="g">')
    [void]$sb.Append('<div class="c"><div class="v">')
    [void]$sb.Append($TotalEvents)
    [void]$sb.Append('</div><div class="l">' + $lblTotalEvents + '</div></div>')

    if ($TotalEvents -gt 0 -and $Events -and $GroupedByLog) {
        $sys = (($GroupedByLog | Where-Object Name -eq $script:ReportSystemLogName) | Select-Object -First 1 -ExpandProperty Count) -as [int]
        $app = (($GroupedByLog | Where-Object Name -eq $script:ReportApplicationLogName) | Select-Object -First 1 -ExpandProperty Count) -as [int]
        if (-not $sys) { $sys = 0 }; if (-not $app) { $app = 0 }
        [void]$sb.Append('<div class="c"><div class="v">')
        [void]$sb.Append($sys)
        [void]$sb.Append('</div><div class="l">' + $lblSystemLog + '</div></div>')
        [void]$sb.Append('<div class="c"><div class="v">')
        [void]$sb.Append($app)
        [void]$sb.Append('</div><div class="l">' + $lblAppLog + '</div></div>')
    }
    [void]$sb.Append('</div>')

    if ($GroupedByProvider) {
        [void]$sb.Append('<div class="s"><div class="st">' + $secProviders + '</div><div class="sw"><table><thead><tr><th>#</th><th>' + $thProvider + '</th><th>' + $thCount + '</th></tr></thead><tbody>')
        $i = 1
        foreach ($g in $GroupedByProvider) {
            $sn = Format-HtmlSafe $g.Name
            [void]$sb.Append("<tr><td>$i</td><td><span class=""tp"">$sn</span></td><td>$($g.Count)</td></tr>")
            $i++
        }
        [void]$sb.Append('</tbody></table></div></div>')
    }

    if ($GroupedById) {
        [void]$sb.Append('<div class="s"><div class="st">' + $secIds + '</div><div class="sw"><table><thead><tr><th>#</th><th>' + $thEventCode + '</th><th>' + $thCount + '</th></tr></thead><tbody>')
        $i = 1
        foreach ($g in $GroupedById) {
            [void]$sb.Append("<tr><td>$i</td><td><span class=""te"">$($g.Name)</span></td><td>$($g.Count)</td></tr>")
            $i++
        }
        [void]$sb.Append('</tbody></table></div></div>')
    }

    if ($GroupedByDay) {
        [void]$sb.Append('<div class="s"><div class="st">' + $secDays + '</div><div class="sw"><table><thead><tr><th>' + $thDate + '</th><th>' + $thEventCount + '</th></tr></thead><tbody>')
        foreach ($g in $GroupedByDay) {
            [void]$sb.Append("<tr><td>$($g.Name)</td><td>$($g.Count)</td></tr>")
        }
        [void]$sb.Append('</tbody></table></div></div>')
    }

    if ($TotalEvents -gt 0 -and $Events) {
        $uniqueProviders = $Events | Select-Object -ExpandProperty ProviderName -Unique | Sort-Object
        $uniqueIds = $Events | Select-Object -ExpandProperty Id -Unique | Sort-Object

        [void]$sb.Append('<div class="filter-bar"><div class="fb-r">')

        # Event ID dropdown
        [void]$sb.Append('<div class="dd" id="dd-eid">')
        [void]$sb.Append('<button type="button" class="dd-btn" onclick="toggleDD(''dd-eid'',event)">' + $lblEventCode + $lblAll + ' <span class="dd-arrow">▼</span></button>')
        [void]$sb.Append('<div class="dd-menu">')
        [void]$sb.Append('<label class="dd-all"><input type="checkbox" id="dd-eid-all" onchange="toggleAllDD(''dd-eid'',''f-eid-'')"> ' + $lblAll + '</label>')
        foreach ($id in $uniqueIds) {
            [void]$sb.Append("<label><input type='checkbox' class='f-eid-item' value='$id'> $id</label>")
        }
        [void]$sb.Append('</div></div>')

        # Provider dropdown
        [void]$sb.Append('<div class="dd" id="dd-pr">')
        [void]$sb.Append('<button type="button" class="dd-btn" onclick="toggleDD(''dd-pr'',event)">' + $lblProvider + $lblAll + ' <span class="dd-arrow">▼</span></button>')
        [void]$sb.Append('<div class="dd-menu">')
        [void]$sb.Append('<label class="dd-all"><input type="checkbox" id="dd-pr-all" onchange="toggleAllDD(''dd-pr'',''f-pr-'')"> ' + $lblAll + '</label>')
        foreach ($prov in $uniqueProviders) {
            $sProv = Format-HtmlSafe $prov
            [void]$sb.Append("<label><input type='checkbox' class='f-pr-item' value='$sProv'> $sProv</label>")
        }
        [void]$sb.Append('</div></div>')

        # Message text filter (stays as text input)
        [void]$sb.Append('<input type="text" id="f-msg" placeholder="' + $phSearch + '">')
        [void]$sb.Append('<button class="clr" onclick="cf()">' + $lblClear + '</button>')
        [void]$sb.Append('</div><div class="fb-r">')
        [void]$sb.Append('<label><input type="checkbox" id="f-sys" checked> ' + $lblSystem + '</label>')
        [void]$sb.Append('<label><input type="checkbox" id="f-app" checked> ' + $lblApplication + '</label>')
        [void]$sb.Append('<label>' + $lblStart + ' <input type="datetime-local" id="f-t1"></label>')
        [void]$sb.Append('<label>' + $lblEnd + ' <input type="datetime-local" id="f-t2"></label>')
        [void]$sb.Append('<span class="fcnt" id="fcnt"></span>')
        [void]$sb.Append('</div></div>')

        [void]$sb.Append('<div class="s"><div class="st">' + $secAll + '</div><div class="sw"><table id="tbl-events"><thead><tr><th>' + $thTime + '</th><th>' + $thLog + '</th><th>' + $thCode + '</th><th>' + $thProvider + '</th><th>' + $thMessage + '</th></tr></thead><tbody>')
        $fmt = $script:ReportDateDisplayFormat
        foreach ($evt in $Events) {
            $sLog   = Format-HtmlSafe $evt.LogName
            $sProv  = Format-HtmlSafe $evt.ProviderName
            $sMsg   = ''
            if ($evt.Message) {
                $sMsg = Format-HtmlSafe $evt.Message
                $sMsg = [regex]::Replace($sMsg, '\r\n?|\n', '<br>')
            }
            [void]$sb.Append("<tr data-lg=""$sLog"" data-pr=""$sProv"" data-eid=""$($evt.Id)""><td style=""white-space:nowrap"">$($evt.TimeCreated.ToString($fmt))</td><td>$sLog</td><td><span class=""te"">$($evt.Id)</span></td><td><span class=""tp"">$sProv</span></td><td class=""mc"">$sMsg</td></tr>")
        }
        [void]$sb.Append('</tbody></table></div></div>')
    }

    $now = (Get-Date).ToString($script:ReportDateDisplayFormat)
    [void]$sb.Append('<div class="f">' + $lblCreated)
    [void]$sb.Append($now)
    [void]$sb.Append($lblTheme + '</div>')

if ($TotalEvents -gt 0) {
    [void]$sb.Append('<script>')
    [void]$sb.Append('function getCheckedValues(prefix){return Array.from(document.querySelectorAll("."+prefix+"-item:checked")).map(function(c){return c.value})}')
    [void]$sb.Append('function af(){var providers=getCheckedValues("f-pr"),ids=getCheckedValues("f-eid"),m=document.getElementById("f-msg").value.toLowerCase(),cs=document.getElementById("f-sys").checked,ca=document.getElementById("f-app").checked,t1=document.getElementById("f-t1").value,t2=document.getElementById("f-t2").value;document.getElementById("f-t1").classList.toggle("on",!!t1);document.getElementById("f-t2").classList.toggle("on",!!t2);var r=document.querySelectorAll("#tbl-events tbody tr"),v=0;for(var i=0;i<r.length;i++){var w=r[i],s=true,g=w.getAttribute("data-lg");if(g==="' + $script:ReportSystemLogName + '"&&!cs)s=false;if(g==="' + $script:ReportApplicationLogName + '"&&!ca)s=false;if(s&&providers.length){var n=(w.getAttribute("data-pr")||"");if(providers.indexOf(n)===-1)s=false}if(s&&ids.length){var d=(w.getAttribute("data-eid")||"");if(ids.indexOf(d)===-1)s=false}if(s&&(t1||t2)){var tm=(w.cells[0].textContent||"").trim().replace(" ","T");if(t1&&tm<t1)s=false;if(t2&&tm>t2+":59")s=false}if(s&&m){var t=(w.cells[4].textContent||"").toLowerCase();if(t.indexOf(m)===-1)s=false}w.style.display=s?"":"none";if(s)v++}')
    [void]$sb.Append('var fc=document.getElementById("fcnt");if(fc)fc.textContent=v+" / "+r.length+" ' + $lblEvents + '"}')
    [void]$sb.Append('function cf(){document.getElementById("f-msg").value="";document.getElementById("f-t1").value="";document.getElementById("f-t2").value="";document.querySelectorAll(".f-pr-item,.f-eid-item").forEach(function(c){c.checked=false});document.getElementById("f-sys").checked=true;document.getElementById("f-app").checked=true;updateDDLabel("dd-pr");updateDDLabel("dd-eid");af()}')
    [void]$sb.Append('function toggleDD(id,e){e.stopPropagation();var dd=document.getElementById(id);dd.classList.toggle("open");document.addEventListener("click",function f(ev){if(!dd.contains(ev.target)){dd.classList.remove("open");document.removeEventListener("click",f)}})}')
    [void]$sb.Append('function updateDDLabel(id){var dd=document.getElementById(id);var pre=id==="dd-pr"?"' + $lblProvider + '":"' + $lblEventCode + '";var checked=dd.querySelectorAll("input.f-pr-item:checked,input.f-eid-item:checked").length;var total=dd.querySelectorAll("input.f-pr-item,input.f-eid-item").length;var btn=dd.querySelector(".dd-btn");var allCb=document.getElementById(id+"-all");var txt=(checked===0||checked===total)?"' + $lblAll + '":checked+"/"+total;btn.innerHTML=pre+txt+" <span class=\"dd-arrow\">▼</span>";if(allCb){allCb.checked=(total>0&&checked===total);allCb.indeterminate=(checked>0&&checked<total)}}')
    [void]$sb.Append('function toggleAllDD(ddId,prefix){var allCb=document.getElementById(ddId+"-all");var items=document.querySelectorAll("."+prefix+"item");var newState=allCb?allCb.checked:true;for(var i=0;i<items.length;i++){items[i].checked=newState}updateDDLabel(ddId);af()}')
    [void]$sb.Append('document.addEventListener("DOMContentLoaded",function(){updateDDLabel("dd-pr");updateDDLabel("dd-eid");af();document.getElementById("f-msg").addEventListener("input",af);document.getElementById("f-sys").addEventListener("change",af);document.getElementById("f-app").addEventListener("change",af);document.getElementById("f-t1").addEventListener("input",af);document.getElementById("f-t2").addEventListener("input",af);document.querySelectorAll(".f-pr-item,.f-eid-item").forEach(function(c){c.addEventListener("change",function(){updateDDLabel(c.closest(".dd").id);af()})})})')
    [void]$sb.Append('</script></body></html>')
    }

    return $sb.ToString()
}

function Clean-OldReports {
    param([string]$Path, [int]$Keep)
    try {
        $files = @(Get-ChildItem -LiteralPath $Path -Filter $script:ReportHtmlPattern -Recurse | Sort-Object LastWriteTime -Descending)
        if ($files.Count -gt $Keep) {
            $files | Select-Object -Skip $Keep | Remove-Item -Force
            Write-Host (T ('[~] {0} old file(s) removed' -f ($files.Count - $Keep)) ('[~] {0} eski dosya temizlendi' -f ($files.Count - $Keep))) -ForegroundColor Yellow
            # The index lists every report ever written; without pruning it
            # keeps pointing at files retention just deleted (56 Daily and 20
            # Weekly entries were stale), so rewrite it to the kept files.
            $indexFile = Join-Path $Path $script:ReportIndexFileName
            if (Test-Path -LiteralPath $indexFile) {
                $keptNames = @($files | Select-Object -First $Keep | ForEach-Object { $_.Name })
                $keptLines = @()
                foreach ($line in @(Get-Content -LiteralPath $indexFile)) {
                    if ($line -match ('^' + [regex]::Escape($script:ReportIndexHeaderPrefix))) { $keptLines += $line; continue }
                    $entryName = ($line -split '\s+')[-1]
                    if ($keptNames -contains $entryName) { $keptLines += $line }
                }
                Set-Content -LiteralPath $indexFile -Value $keptLines -Encoding utf8
            }
        }
    } catch {
        Write-Warning ((T 'Cleanup failed: ' 'Temizlik başarısız: ') + $_.Exception.Message)
    }
}

function Get-ReportConfig {
    param(
        [ValidateSet('Daily', 'Weekly', 'Monthly')]
        [string]$Period,
        [datetime]$Until
    )
    if ($Period -eq $script:ReportPeriodWeekly) {
        $Since = $Until.AddDays(-$script:ReportWeeklyDays)
        return @{
            Days = $script:ReportWeeklyDays; Folder = $script:ReportWeeklyFolderName; Prefix = ($script:ReportPrefixBase + '-' + $script:ReportWeeklyFolderName); Keep = $script:ReportWeeklyKeep
            Title = T 'WEEKLY REPORT - ERROR RECORDS' 'HAFTALIK RAPOR - HATA KAYITLARI'
            Subtitle = (T ('Range: {0} - {1}' -f $Since.ToString($script:ReportDateDayFormat), $Until.ToString($script:ReportDateDayFormat)) ('Aralık: {0} - {1}' -f $Since.ToString($script:ReportDateDayFormat), $Until.ToString($script:ReportDateDayFormat)))
            Window = T 'Last 7 days' 'Son 7 gün'
        }
    }
    if ($Period -eq $script:ReportPeriodMonthly) {
        return @{
            Days = $script:ReportMonthlyDays; Folder = $script:ReportMonthlyFolderName; Prefix = ($script:ReportPrefixBase + '-' + $script:ReportMonthlyFolderName); Keep = $script:ReportMonthlyKeep
            Title = T 'MONTHLY REPORT - ERROR RECORDS' 'AYLIK RAPOR - HATA KAYITLARI'
            Subtitle = (T ('Month: {0}' -f $Until.ToString($script:ReportDateMonthFormat)) ('Ay: {0}' -f $Until.ToString($script:ReportDateMonthFormat)))
            Window = T 'Last 30 days' 'Son 30 gün'
        }
    }
    return @{
        Days = $script:ReportDailyDays; Folder = $script:ReportDailyFolderName; Prefix = ($script:ReportPrefixBase + '-' + $script:ReportDailyFolderName); Keep = $script:ReportDailyKeep
        Title = T 'DAILY REPORT - ERROR RECORDS' 'GÜNLÜK RAPOR - HATA KAYITLARI'
        Subtitle = (T ('Date: {0}' -f $Until.ToString($script:ReportDateDayFormat)) ('Tarih: {0}' -f $Until.ToString($script:ReportDateDayFormat)))
        Window = T 'Last 24 hours' 'Son 24 saat'
    }
}

try {
    $Until = Get-Date
    $Cfg = Get-ReportConfig -Period $Period -Until $Until
    $Since = $Until.AddDays(-$Cfg.Days)

    $OutPath = Join-Path $BasePath $Cfg.Folder
    $null = New-Item -ItemType Directory -Force -Path $OutPath

    $Events = Get-CleanEvents -Since $Since -Until $Until
    $Total = if ($Events) { @($Events).Count } else { 0 }

    $Stamp = $Until.ToString($script:ReportTimestampFormat)
    $OutFile = Join-Path $OutPath ("$($Cfg.Prefix)_{0}$($script:ReportHtmlExtension)" -f $Stamp)
    $IndexFile = Join-Path $OutPath $script:ReportIndexFileName
    if (-not (Test-Path -LiteralPath $IndexFile)) {
        Set-Content -LiteralPath $IndexFile -Value ("$script:ReportIndexHeaderPrefix $script:ReportFolderName $Period - Dir: $OutPath - Created: " + $Until.ToString($script:ReportTimestampFormat)) -Encoding utf8
    }
    Add-Content -LiteralPath $IndexFile -Value ($Stamp + ' ' + [System.IO.Path]::GetFileName($OutFile)) -Encoding utf8
    Write-Host (T ('[+] Index: {0}' -f $IndexFile) ('[+] Dizin: {0}' -f $IndexFile)) -ForegroundColor Green

    Write-Host (T ('[*] {0} event(s) found' -f $Total) ('[*] {0} olay bulundu' -f $Total)) -ForegroundColor Cyan

    $html = New-DarkHtmlReport `
        -Title $Cfg.Title `
        -Subtitle $Cfg.Subtitle `
        -Window $Cfg.Window `
        -TotalEvents $Total `
        -Events $Events `
        -GroupedByLog       ($Events | Group-Object LogName       | Sort-Object Count -Descending) `
        -GroupedByProvider  ($Events | Group-Object ProviderName  | Sort-Object Count -Descending) `
        -GroupedById        ($Events | Group-Object Id            | Sort-Object Count -Descending) `
        -GroupedByDay       ($Events | Group-Object { $_.TimeCreated.ToString($script:ReportDateDayFormat) } | Sort-Object Name)

    [System.IO.File]::WriteAllText($OutFile, $html, (New-Object System.Text.UTF8Encoding $true))
    Write-Host (T ('[+] Report saved: {0}' -f $OutFile) ('[+] Rapor kaydedildi: {0}' -f $OutFile)) -ForegroundColor Green

    Clean-OldReports -Path (Join-Path $BasePath $Cfg.Folder) -Keep $Cfg.Keep
    try { while ($Host.UI.RawUI.KeyAvailable) { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } } catch { }
} catch {
    Write-Host ((T '[!] FATAL ERROR: ' '[!] ÖLÜMCÜL HATA: ') + $_) -ForegroundColor Red
    exit 1
}

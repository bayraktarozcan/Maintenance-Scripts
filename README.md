# Maintenance Scripts

Personal Windows maintenance scripts — minimal, traceable, Turkish and English.

Kişisel Windows bakım betikleri — sade, izlenebilir, Türkçe ve İngilizce.

[![License](https://img.shields.io/badge/License-MIT-22C55E?style=flat-square)](LICENSE)
[![Validate](https://img.shields.io/github/actions/workflow/status/bayraktarozcan/Maintenance-Scripts/validate.yml?branch=main&label=Validate&style=flat-square&logo=github)](https://github.com/bayraktarozcan/Maintenance-Scripts/actions/workflows/validate.yml)
[![Secret Scan](https://img.shields.io/github/actions/workflow/status/bayraktarozcan/Maintenance-Scripts/secret-scan.yml?branch=main&label=Secret%20Scan&style=flat-square&logo=github)](https://github.com/bayraktarozcan/Maintenance-Scripts/actions/workflows/secret-scan.yml)
[![Quality](https://img.shields.io/github/actions/workflow/status/bayraktarozcan/Maintenance-Scripts/quality.yml?branch=main&label=Quality&style=flat-square&logo=github)](https://github.com/bayraktarozcan/Maintenance-Scripts/actions/workflows/quality.yml)
[![Hygiene](https://img.shields.io/github/actions/workflow/status/bayraktarozcan/Maintenance-Scripts/hygiene.yml?branch=main&label=Hygiene&style=flat-square&logo=github)](https://github.com/bayraktarozcan/Maintenance-Scripts/actions/workflows/hygiene.yml)
[![Link Check](https://img.shields.io/github/actions/workflow/status/bayraktarozcan/Maintenance-Scripts/link-check.yml?branch=main&label=Link%20Check&style=flat-square&logo=github)](https://github.com/bayraktarozcan/Maintenance-Scripts/actions/workflows/link-check.yml)
[![Text Audit](https://img.shields.io/github/actions/workflow/status/bayraktarozcan/Maintenance-Scripts/text-audit.yml?branch=main&label=Text%20Audit&style=flat-square&logo=github)](https://github.com/bayraktarozcan/Maintenance-Scripts/actions/workflows/text-audit.yml)
[![GitLab CI](https://img.shields.io/gitlab/pipeline/bayraktarozcan/Maintenance-Scripts/main?branch=main&style=flat-square&logo=gitlab&label=GitLab%20CI)](https://gitlab.com/bayraktarozcan/Maintenance-Scripts/-/pipelines)

> **Language / Dil:** [English](#en) · [Türkçe](#tr)

---

<a id="en"></a>

## English

### What Is This?

Each script does one job: it runs commands in order and writes output both to the console and to its own log folder. No nested menus. `Repair-Windows.bat` asks once at startup which component-store cleanup mode to use, and `Brave-Internal-Nightly-Updater.bat` asks for consent before it installs an update; otherwise the only startup question is the one-time language confirmation when `Scripts/Config.ini` or its `Language` entry is missing. Console text is English by default; an interactive start asks once and saves the answer, or create `Scripts/Config.ini` with `Language=TR` to switch every launcher, the report, and both updater engines to Turkish. Every user-facing script then prints a short startup line naming the active language, the resolved config file, how to change it, and the parameters it accepts. A noninteractive session (CI, a scheduled task) writes nothing and keeps English, and an unreadable existing config reports its error without prompting and keeps English. That file is machine-local and never committed.

### Scripts

| Script | Does |
|---|---|
| `Repair-Windows.bat` | DISM + SFC + WinSxS maintenance; choose Standard or ResetBase at startup |
| `Reset-Windows-Update.bat` | Reset Windows Update components |
| `Clear-DnsClientCache.bat` | Flush DNS cache |
| `WinGet-Upgrade.bat` | Upgrade all packages (winget) |
| `Update-Components.bat` | Upgrade Python/pip, pipx itself and pipx-managed packages, and Node.js/npm global packages |
| `Brave-Internal-Nightly-Updater.bat` | Update Brave Internal Nightly (Windows x64) on demand; `-Check` dry-run |
| `Bug-Report.ps1` | Event log HTML report (`-Period Daily, Weekly, Monthly`) |

### Usage
 
1. Run `Scripts/<name>.bat` normally; only `Repair-Windows.bat` and `Reset-Windows-Update.bat` require an elevated prompt. The Brave updater runs in user scope, and its installer may raise its own Windows consent when Nightly is installed machine-wide.
   `Repair-Windows.bat` asks once at startup: `1` Standard (`/StartComponentCleanup`, keeps the ability to uninstall existing updates) or `2` ResetBase (adds `/ResetBase`; existing update packages can no longer be uninstalled). Empty or invalid input selects Standard; the choice and warning are written to the log.
2. Each script logs under `Logs/<Script-Name>/`; every folder keeps an `index.txt` run ledger.
3. `Bug-Report.ps1` runs on a schedule:
   `pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "Scripts\Bug-Report.ps1" -Period Daily`
   (use `powershell.exe` on a host without PowerShell 7)
4. `Update-Components.bat` upgrades Python/pip, pipx itself and pipx-managed packages, and Node.js/npm global packages (user scope). It forwards arguments to `Tools/Update-Components.ps1`.
   Dry-run: `Scripts\Update-Components.bat -Check` or `powershell -NoProfile -File Tools/Update-Components.ps1 -Check`
   JSON report (CI/CD): add `-ReportPath Logs\Update-Components\run.json` (schema v1; works with `-Check` or a real run).
   Note: global npm packages are upgraded to the latest available version (including major versions) after `npm outdated -g` is rechecked; review `-Check` output first because major upgrades can change global CLI behavior.
5. `Brave-Internal-Nightly-Updater.bat` updates an existing Brave Internal Nightly installation (Windows x64) only when you run it. It reads the Internal version from `versions.brave.com`, requires the matching GitHub Nightly release, verifies the installer's size, SHA-256 and Brave Authenticode signature, asks for consent, then runs the full interactive installer. For a real update it resolves the saved `BraveAutoMode` preference in `Scripts/Config.ini` at startup: `Yes` enables Auto mode without asking, announces it before the first stage with a short hint to set `BraveAutoMode=No` in that file, shows `Update (Auto mode)` on the mode line, and tags every stage heading with `(Auto mode)`, and a notice for a running Nightly names Auto mode's close and reopen step. `No` keeps the per-run question, and an absent, empty, or unrecognized entry gets one permanent bilingual offer before the download whose answer is saved with a comment naming this script (the answer applies to this run only if the save fails). Approval answers every later updater question in this run with its default (Yes, including closing Nightly, creating or skipping the profile backup, and permanently deleting the full backup), declining keeps every question separate, and Auto mode never bypasses the version, hash, signature, or process checks. A noninteractive session cancels a real update with exit `2` before reading or saving the preference, and `-Check` never resolves or offers Auto mode. Auto mode also cannot answer a Windows administrator (UAC) prompt from the installer; that approval stays with the user. Silent installers are never used: any package whose name contains `Silent` is rejected before download. If Nightly is open, it asks for permission to close it for that run: it requests a normal window close first, then terminates only the remaining main browser process in one batch after a grace period so helper processes exit with it (if the root is already gone and only helpers such as crashpad remain, those helpers are terminated in one batch), and reopens Nightly when it was running at the start. After that consent, the tool waits (bounded) for all Nightly processes to exit before the profile backup, and a process that is still running cancels the run; after the install the Brave installer may have started the browser again, which is reported as a skipped critical-file comparison rather than a failed update. After that consent, the full profile is backed up file by file to `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup` (each copied file is verified by SHA-256; only a complete verified copy removes the previous backup; a file that stays locked is skipped and listed with its reason in `_Updater-SkippedFiles.txt` inside the partial backup, which is kept without rotating older backups; if no file can be copied and verified the tool asks whether to continue without a backup) and six critical profile files are copied to `...\Temp-Backup`, then SHA-256-verified as unchanged after installation — verified copies are removed, differences are reported and kept. The cache is cleared after a completed run; when this run created a full backup, the tool then asks whether to delete that backup permanently — Enter or Y/E accepts, Backspace or N/H keeps it. It never touches the other Brave channels, never self-elevates, and never changes Omaha or registry update entries. Every prompt accepts Enter or Y/E for yes and Backspace or N/H for no. Dry-run: `Scripts\Brave-Internal-Nightly-Updater.bat -Check`. Logs: `Logs/Brave-Internal-Nightly-Updater/`.

### Rules

- Runtime artifacts are excluded from version control (see `.gitignore`); scripts create and use their `Logs/` folder at runtime.
- Console and log output are identical.
- A mojibake/encoding gate (`Tools/Check-Mojibake.ps1`) blocks double-encoded text and invalid UTF-8 in files, commits, and release text; run `powershell -NoProfile -File Tools/Install-Hooks.ps1` to arm the bundled local hooks: it copies `.githooks/pre-commit` and `.githooks/pre-push` into `.git/hooks` (a previous hook is kept as `.bak`), so with a global ggshield `core.hooksPath` wrapper the local hook runs first and `ggshield secret scan` second, and it removes a local override that would bypass the wrapper.
- See [CONTRIBUTING.md](CONTRIBUTING.md) for contributions, [SUPPORT.md](SUPPORT.md) for help, [PRIVACY.md](PRIVACY.md) for data handling, and [SECURITY.md](SECURITY.md) for security.
- Docs index: [CHANGELOG.md](CHANGELOG.md) (version history), [NOTICE](NOTICE) (attribution), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) (conduct), [CODEOWNERS](CODEOWNERS) (reviewers), [RELEASE-NOTE-TEMPLATE.md](RELEASE-NOTE-TEMPLATE.md) (release skeleton), [AGENTS.md](AGENTS.md) (agent working rules), [LOW-GLOW-DESIGN-CORE.md](LOW-GLOW-DESIGN-CORE.md) (design principles).
- Guides: [Docs/Overview-And-Setup.md](Docs/Overview-And-Setup.md), [Docs/Architecture.md](Docs/Architecture.md), [Docs/Troubleshooting.md](Docs/Troubleshooting.md).

---

<a id="tr"></a>

## Türkçe

### Nedir?

Her betik tek iş yapar: komutları sırayla çalıştırır, çıktıyı hem ekrana hem de kendi günlük klasörüne yazar. İç içe menü yok; yalnızca `Repair-Windows.bat` açılışta bileşen deposu temizlik kipini sorar, `Brave-Internal-Nightly-Updater.bat` ise güncellemeyi kurmadan önce onay ister; bunun dışındaki tek açılış sorusu, `Scripts/Config.ini` dosyası veya `Language` girdisi yokken sorulan bir kerelik dil teyididir. Konsol metni varsayılan olarak İngilizcedir; etkileşimli açılış bir kez sorar ve cevabı kaydeder ya da tüm başlatıcıları, raporu ve iki güncelleyici motorunu Türkçeye geçirmek için `Scripts/Config.ini` dosyasını `Language=TR` ile oluşturun. Ardından her kullanıcıya dönük betik kısa bir açılış satırıyla etkin dili, çözümlenen yapılandırma dosyasını, nasıl değiştirileceğini ve kabul ettiği parametreleri yazar. Etkileşimsiz oturum (CI, zamanlanmış görev) hiçbir şey yazmaz ve İngilizce kalır; okunamayan var olan yapılandırma ise soru sormadan hatasını bildirir ve İngilizce kalır. Bu dosya makineye özeldir ve asla commitlenmez.

### Betikler

| Betik | İş |
|---|---|
| `Repair-Windows.bat` | DISM + SFC + WinSxS bakımı; açılışta Standart veya ResetBase seçimi |
| `Reset-Windows-Update.bat` | Windows Update bileşenlerini sıfırlama |
| `Clear-DnsClientCache.bat` | DNS önbelleğini temizleme |
| `WinGet-Upgrade.bat` | Tüm paketleri yükseltme (winget) |
| `Update-Components.bat` | Python/pip, pipx ve Node.js/npm global paketlerini yükseltme |
| `Brave-Internal-Nightly-Updater.bat` | Brave Internal Nightly (Windows x64) güncellemesini istek üzerine kurma; `-Check` kuru çalıştırma |
| `Bug-Report.ps1` | Olay günlüğü HTML raporu (`-Period Daily, Weekly, Monthly`) |

### Kullanım
 
1. `Scripts/` klasöründeki betiği normal olarak çalıştırın; yalnızca `Repair-Windows.bat` ve `Reset-Windows-Update.bat` yönetici onayı gerektirir. Brave güncelleyici kullanıcı kapsamında koşar; Nightly makine genelinde kuruluysa yükleyicisi kendi Windows onayını isteyebilir.
   `Repair-Windows.bat` açılışta bir kez sorar: `1` Standart (`/StartComponentCleanup`, mevcut güncelleştirmelerin kaldırılabilirliğini korur) veya `2` ResetBase (`/ResetBase` ekler; mevcut güncelleştirme paketleri artık kaldırılamaz). Boş veya geçersiz girdi Standart'ı seçer; seçim ve uyarı günlüğe yazılır.
2. Her betik günlüğünü `Logs/<Betik-Adı>/` altına yazar; her klasörde `index.txt` koşu dökümünü tutar.
3. `Bug-Report.ps1` Zamanlayıcı ile koşar:
   `pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "Scripts\Bug-Report.ps1" -Period Daily`
   (PowerShell 7 yoksa `powershell.exe` kullanın)
4. `Update-Components.bat`, Python/pip, pipx kendi kendine ve pipx yönetimli paketleri, ve Node.js/npm global paketlerini yükseltir (kullanıcı kapsamı). Bağımsız değişkenleri `Tools/Update-Components.ps1` betiğine iletir.
   Kuru çalıştırma: `Scripts\Update-Components.bat -Check` veya `powershell -NoProfile -File Tools/Update-Components.ps1 -Check`
   JSON raporu (CI/CD): `-ReportPath Logs\Update-Components\run.json` ekleyin (şema v1; `-Check` veya gerçek çalıştırmayla kullanılabilir).
   Not: global npm paketleri, `npm outdated -g` yeniden kontrol edildikten sonra en son sürüme yükseltilir (major sürümler dâhil); major yükseltmeler global CLI davranışını değiştirebileceği için önce `-Check` çıktısını gözden geçirin.
5. `Brave-Internal-Nightly-Updater.bat`, var olan bir Brave Internal Nightly kurulumunu (Windows x64) yalnızca siz çalıştırdığınızda günceller. Internal sürümü `versions.brave.com` üzerinden okur, eşleşen GitHub Nightly sürümünü zorunlu tutar, kurulum paketinin boyutunu, SHA-256 değerini ve Brave Authenticode imzasını doğrular, onay ister ve tam etkileşimli kurulum programını çalıştırır. Gerçek bir güncellemede `Scripts/Config.ini` içindeki kayıtlı `BraveAutoMode` tercihini açılışta çözer: `Yes` Otomatik kipi sormadan etkinleştirir, ilk aşamadan önce kısa bir `BraveAutoMode=No` ipucuyla birlikte bildirir, mod satırında `Güncelleme (Otomatik kip)` yazar, her aşama başlığını `(Otomatik kip)` ile işaretler ve çalışan Nightly için bildirim Otomatik kipin kapatma ve yeniden açma adımını adlandırır. `No` koşu başına soruyu korur, satır yoksa, boşsa ya da tanınmıyorsa indirmeden önce bu betiği adlandıran bir yorumla cevabı kaydedilen iki dilli tek bir kalıcı teklif alır (kayıt başarısız olursa cevap yalnızca o koşu için geçerli olur). Onay, bu koşudaki sonraki her güncelleyici sorusunu varsayılanıyla (Evet; Nightly'yi kapatma, profil yedeğini oluşturma veya atlama ve tam yedeği kalıcı olarak silme dahil) cevaplar; reddetme her soruyu ayrı tutar ve Otomatik kip sürüm, karma, imza veya süreç denetimlerini asla atlamaz. Etkileşimsiz oturum, tercihi okumadan veya kaydetmeden gerçek güncellemeyi `2` çıkış koduyla iptal eder ve `-Check` Otomatik kipi hiç çözmez veya önermez. Otomatik kip, kurulum programının Windows yönetici (UAC) istemini de cevaplayamaz; o onay kullanıcıda kalır. Sessiz kurulumlar asla kullanılmaz: adında `Silent` geçen paket indirilmeden reddedilir. Nightly açıksa yalnızca o koşu için kapatma izni ister: önce normal pencere kapatması ister; bekleme süresinden sonra kalan ana tarayıcı sürecini tek seferde sonlandırır ve yardımcı süreçlerin kökle birlikte çıkmasına izin verir (kök zaten kapanmışsa ve yalnızca crashpad gibi yardımcılar kaldıysa bu yardımcılar tek seferde sonlandırılır); koşu başında açıksa Nightly'yi yeniden açar. Kapatma sonrası araç, profil yedeğinden önce (sınırlı bekleme ile) tüm Nightly süreçlerinin çıkmasını bekler; hâlâ çalışan bir süreç koşuyu iptal eder. Kurulumdan sonra Brave yükleyicisi tarayıcıyı yeniden başlatmış olabilir; bu durum bildirilir ve kritik dosya karşılaştırması atlanır, güncelleme başarısız sayılmaz. Bu onaydan sonra tam profil dosya dosya `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup` altına yedeklenir (kopyalanan her dosya SHA-256 ile doğrulanır; önceki yedeği yalnızca eksiksiz doğrulanmış kopya kaldırır; kilitli kalan dosya atlanır ve nedeniyle kısmi yedek içindeki `_Updater-SkippedFiles.txt` dosyasında listelenir, kısmi yedek korunur ve eski yedekler döndürülmez; hiçbir dosya kopyalanıp doğrulanamazsa araç yedeksiz devam edilip edilmeyeceğini sorar) ve altı kritik profil dosyası `...\Temp-Backup` altına kopyalanır; kurulumdan sonra SHA-256 ile değişmedikleri doğrulanır — doğrulananlar silinir, farklar bildirilir ve tutulur. Önbellek tamamlanan koşudan sonra temizlenir; bu koşu bir tam yedek oluşturduysa araç bu yedeği kalıcı olarak silinebileceğini sorar (Enter veya E/Y kabul, Backspace veya H/N tutar). Diğer Brave kanallarına dokunmaz, kendini yükseltmez ve Omaha ya da kayıt defteri güncelleme kayıtlarını değiştirmez. Her istemde Enter veya E/Y evet, Backspace veya H/N hayır demektir. Kuru çalıştırma: `Scripts\Brave-Internal-Nightly-Updater.bat -Check`. Günlükler: `Logs/Brave-Internal-Nightly-Updater/`.

### Kurallar

- Çalışma zamanı yapıları sürüm kontrolünün dışındadır (ayrıntı `.gitignore`); betikler `Logs/` klasörünü çalışırken kendileri açar ve kullanır.
- Çıktı hem ekranda hem günlükte birebir aynıdır.
- Katkı için [CONTRIBUTING.md](CONTRIBUTING.md), destek için [SUPPORT.md](SUPPORT.md), gizlilik için [PRIVACY.md](PRIVACY.md) ve güvenlik için [SECURITY.md](SECURITY.md) dosyasına bakın.
- Belge dizini: [CHANGELOG.md](CHANGELOG.md) (sürüm geçmişi), [NOTICE](NOTICE) (atıflar), [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) (davranış), [CODEOWNERS](CODEOWNERS) (gözden geçirenler), [RELEASE-NOTE-TEMPLATE.md](RELEASE-NOTE-TEMPLATE.md) (yayın iskeleti), [AGENTS.md](AGENTS.md) (ajan çalışma kuralları), [LOW-GLOW-DESIGN-CORE.md](LOW-GLOW-DESIGN-CORE.md) (tasarım ilkeleri).
- Kılavuzlar: [Docs/Overview-And-Setup.md](Docs/Overview-And-Setup.md), [Docs/Architecture.md](Docs/Architecture.md), [Docs/Troubleshooting.md](Docs/Troubleshooting.md).
- Dosyalarda, commitlerde ve yayın metinlerinde çift kodlanmış metni ve geçersiz UTF-8'i engelleyen bir bozuk-kodlama geçidi (`Tools/Check-Mojibake.ps1`) vardır; paketlenmiş yerel kancaları kurmak için `powershell -NoProfile -File Tools/Install-Hooks.ps1` çalıştırın: izlenen `.githooks/pre-commit` ve `.githooks/pre-push` dosyalarını `.git/hooks` içine kopyalar (önceki kanca `.bak` olarak saklanır); global bir ggshield `core.hooksPath` sarmalayıcısı varsa yerel kanca önce, `ggshield secret scan` sonra koşar ve kurucu, sarmalayıcıyı atlayacak yerel bir geçersizleştirmeyi kaldırır.

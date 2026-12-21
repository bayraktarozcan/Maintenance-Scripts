# Troubleshooting / Sorun Giderme

> **Language / Dil:** [English](#en) · [Türkçe](#tr)

<a id="en"></a>

## English

### A Step Fails with "Access Denied"

`Repair-Windows.bat` and `Reset-Windows-Update.bat` must run as
administrator (right-click → Run as administrator). The log file shows
which numbered step failed; re-run elevated.

Do not elevate `WinGet-Upgrade.bat` or `Clear-DnsClientCache.bat` to work
around failures; they are designed to run standard. If a package needs
elevation, the tool or installer raises it externally.

### `Bug-Report.ps1` Exits Immediately or Shows No Events

- Run it from an account that can read the System and Application event
  logs; otherwise `Get-WinEvent` returns nothing.
- An empty result is normal on a quiet machine: the report still renders
  with zero events. `NoMatchingEventsFound` is handled, not an error.
- Do not pass `-ExecutionPolicy Bypass` from the `.bat` launchers; call
  the script directly as shown in
  [Overview and Setup](Overview-And-Setup.md).

### Logs Go to `%TEMP%` Instead of `Logs/`

The launcher falls back to `%TEMP%\<Name>` when it cannot create
`Logs/<Name>/` (read-only checkout, missing rights). Check the
`Index:` line (`Dizin:` in Turkish mode) at the top of the console output for
the actual folder.

### Output Looks Garbled

Logs are UTF-8 with BOM. Open them in an editor that honors the BOM
(VS Code, Notepad). The console side uses `chcp 65001`; on very old
consoles, redirect to the log file and read it there.

### Output Stays English

Check that `Scripts/Config.ini` exists next to the launchers, contains a
`Language=TR` entry, and is readable. Every launcher and engine confirms the
config at startup: when the file or its `Language` entry is missing and the
console is interactive, one bilingual question asks for the language and
saves the answer without losing other settings, so a config that exists
without `Language` is still prompted for. A noninteractive session (CI, a
scheduled task) writes nothing and keeps English by design. An existing file
that cannot be read reports the underlying error without prompting and keeps
English, and a failed write reports its error and leaves English. The key is
case-insensitive and the last `Language` entry wins; an absent, unreadable,
malformed, or unknown entry keeps English. `Get-ProjectLanguage` in
`Scripts/Get-ProjectText.ps1` is the single reader, so the same config drives
all launchers and all PowerShell engines.

### `winget` Not Found

`WinGet-Upgrade.bat` needs the App Installer (`winget`) from the
Microsoft Store. Install it, then re-run; the log captures the exact
`winget` error text.

### `Update-Components.ps1` Reports "Python Launcher (Py) Not Found" / "npm Not Found" / "winget Not Found"

- The script checks for `py`, `npm`, and `winget` via `Get-Command`. If one is missing, that component is skipped and marked `Atlandı` (Skipped) in the plan/result tables.
- Install the missing tool: Python from winget (`Python.Python.3.15`), Node.js from winget (`OpenJS.NodeJS.LTS`), or winget itself from the Microsoft Store.
- The script exits 0 only if all requested components succeed; missing tools mark the overall run as failed unless `-Check` is used.

### `pip index versions` Fallback / `--use-feature=fast-deps`

- `pip index versions pip` is used only as a fallback when `pip install --upgrade --dry-run --ignore-installed --report` cannot determine the latest pip version (network/index issues). `Get-LatestFromIndexVersions` parses `Available versions: <latest>, ...` (verified on pip 26.x).
- `--use-feature=fast-deps` is not supported on pip 26.x (`pip install --help` shows no `fast-deps` feature); the script does not pass speculative `--use-feature` flags.

### `pip list --outdated --format=json` Fails or Returns Nothing

- The script tries `pip list --outdated --format=json` first. If JSON is unavailable or empty, it falls back to text output and parses the `Package / Version / Latest / Type` table.
- Older pip versions (< 21.2) do not support `--format=json`; the script falls back to text parsing automatically.
- A proxy, an offline environment, or a stale index can produce an empty result; run `py -m pip index versions <package>` to verify connectivity.
- If the fallback also returns nothing, all pip packages are up to date.

### `Update-Components.ps1` JSON Report for CI/CD

- Use `-ReportPath <file>` to write a UTF-8 JSON report (`schemaVersion` 1) with `mode` (`check`/`execute`), `executionCompleted`, `host`, `plan`, `result`, `success`, and `exitCode`. `-Check -ReportPath ...` produces a check-mode report without applying changes.

### `npm outdated -g` Shows Packages but They Remain After an Update-Components Run

- `Update-Components.ps1` upgrades `npm` with `npm install --global npm@latest`, then upgrades each outdated global package with `npm install --global <pkg>@<latest>` (including major versions). After that it rechecks `npm outdated -g`.
- A package still listed in `Results` as `Partially updated` means the latest install did not make that package current. Review the package detail in the log/report (for example native build failures, permissions, or a package that cannot be satisfied globally) and run `npm install -g <pkg>@latest` manually for diagnosis.
- Major-version upgrades can change global CLI behavior; review the plan/details before running without `-Check`.

### `Brave-Internal-Nightly-Updater.ps1` Stops Before Installing

- Exit `1`: the log or cache folder could not be created, or `LOCALAPPDATA` is unavailable. Check folder permissions; unlike the other launchers this tool fails instead of writing to `%TEMP%`.
- Exit `2`: you declined the install or close consent, or Brave Nightly could not be closed after you approved it. A noninteractive session also cancels with `2` before the Auto mode preference is read or saved, because consent cannot be obtained. Nothing was installed; if the browser was closed by your approval or Auto mode, it is reopened automatically. The verified installer stays in `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache`. The log names whether a surviving main browser process or leftover helper processes were terminated; if a Nightly process is still running after the bounded verification wait, or the close prompt keeps returning, close Nightly manually and re-run.
- Exit `3`: `versions.brave.com` was unreachable or its reply was not a clean four-part version. Check the connection and retry.
- Exit `4`: GitHub does not expose the matching `v<version>` Nightly release with exactly one full `BraveBrowserStandaloneNightlySetup.exe`. This is a publisher-side gap; do not bypass it.
- Exit `5`: the SHA-256 or Authenticode check failed, or Brave's thumbprint sources were unreachable. Nothing was installed; do not reuse a cached copy that fails verification.
- Exit `6`: the installer could not be started. Re-run; the installer may ask for Windows consent itself.
- Exit `7`: the installer ran but the target version, path, architecture, product identity or profile presence did not verify. Review the log before retrying.
- Exit `8`: no single x64 Brave Nightly installation was found. The tool updates an existing installation only; it does not install Nightly on a clean machine.
- Exit `9`: the Internal version is older than the installed version. Automatic rollback is blocked by design.

### Full Profile Backup Is Partial / Lists Skipped Files

The full backup copies the profile file by file and verifies every copied
file by SHA-256. A file that stays locked or cannot be verified is skipped
instead of aborting the backup: the copied and verified files stay in
`%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup\UserData_yyyyMMdd_HHmmss`,
the skipped entries and their reasons are written to
`_Updater-SkippedFiles.txt` in that folder, and the log warns with the
location and the first skipped files. The partial backup is kept, older
backups are not rotated, and no deletion is offered for it. Close Brave
Nightly completely (including background processes that still hold files)
and run the update again if you need a complete backup. When no file can be
copied and verified, the destination is removed and you are asked whether to
continue without a backup.

### Brave Update Log Stops Abruptly Without the Trailer

A complete Brave Nightly updater log ends with the total time, the log path
and the batch trailer (`Exit code:` and `Log:`). A log that stops earlier —
for example right after the `Omaha records were not modified.` line and
without the trailer — means the console or process tree was terminated from
outside before the script finished; it is not evidence of a script failure.
The script logs a `Checking post-install browser state and critical profile
files.` marker right after the Omaha line and before it waits for the
browser state, so the exact last completed step is visible. Re-run the
updater and review the new log.

<a id="tr"></a>

## Türkçe

### Bir Adım "Erişim Engellendi" ile Başarısız Oluyor

`Repair-Windows.bat` ve `Reset-Windows-Update.bat` yönetici olarak
çalışmalıdır (sağ tık → Yönetici olarak çalıştır). Hangi numaralı adımın
başarısız olduğu günlükte görünür; yükseltilmiş olarak yeniden çalıştırın.

Arızaları aşmak için `WinGet-Upgrade.bat` veya `Clear-DnsClientCache.bat`
dosyasını yükseltmeyin; standart koşmak üzere tasarlandılar. Bir paket
yükseltme isterse araç ya da yükleyici haricen yükseltir.

### `Bug-Report.ps1` Hemen Çıkıyor Ya Da Olay Göstermiyor

- System ve Application olay günlüklerini okuyabilen bir hesapla
  çalıştırın; yoksa `Get-WinEvent` boş döner.
- Sakin bir makinede boş sonuç normaldir: rapor sıfır olayla yine de
  çizilir. `NoMatchingEventsFound` durumu ele alınır, hata değildir.
- `.bat` başlatıcılardan `-ExecutionPolicy Bypass` geçirmeyin; betiği
  [Genel Bakış ve Kurulum](Overview-And-Setup.md) bölümündeki gibi
  doğrudan çağırın.

### Günlükler `Logs/` Yerine `%TEMP%` Altına Gidiyor

`Logs/<Ad>/` açılamadığında (salt okunur ödeme, yetersiz hak)
başlatıcı `%TEMP%\<Ad>` yedeğine düşer. Gerçek klasör için ekran
çıktısının başındaki `Index:` (`Dizin:`) satırına bakın.

### Çıktı Bozuk Görünüyor

Günlükler BOM'lu UTF-8'dir. BOM'a saygı duyan bir düzenleyicide açın
(VS Code, Not Defteri). Ekran tarafı `chcp 65001` kullanır; çok eski
konsollarda çıktıyı günlük dosyasına yönlendirip oradan okuyun.

### Çıktı İngilizce Kalıyor

`Scripts/Config.ini` dosyasının başlatıcıların yanında bulunduğunu, okunabildiğini ve bir `Language=TR` girdisi içerdiğini denetleyin. Her başlatıcı ve motor yapılandırmayı açılışta teyit eder: dosya veya `Language` girdisi yoksa ve konsol etkileşimliyse tek bir iki dilli soru dili sorar ve diğer ayarları kaybetmeden cevabı kaydeder; bu yüzden `Language` girdisi olmadan var olan bir yapılandırmada da soru sorulur. Etkileşimsiz oturum (CI, zamanlanmış görev) hiçbir şey yazmaz ve tasarım gereği İngilizce kalır. Var olan bir dosya okunamıyorsa soru sormadan altındaki hatayı bildirir ve İngilizce kalır; yazma başarısız olursa hatasını bildirir ve İngilizce kalır. Anahtar büyük/küçük harfe duyarsızdır ve son `Language` girdisi geçerlidir; girdi yoksa, okunamıyorsa, bozuksa ya da bilinmeyen bir değer taşıyorsa İngilizce kalır. `Scripts/Get-ProjectText.ps1` içindeki `Get-ProjectLanguage` tek okuyucudur; aynı yapılandırma tüm başlatıcıları ve tüm PowerShell motorlarını yönetir.

### `winget` Bulunamıyor

`WinGet-Upgrade.bat`, Microsoft Store'dan App Installer (`winget`)
ister. Kurup yeniden çalıştırın; tam `winget` hata metni günlükte
yakalanır.

### `Update-Components.ps1` "Python Launcher (Py) Not Found" / "npm Not Found" / "winget Not Found" Bildiriyor

- Betik `py`, `npm` ve `winget` komutlarını `Get-Command` ile kontrol eder. Biri yoksa ilgili bileşen atlanır ve plan/sonuç tablolarında `Atlandı` olarak işaretlenir.
- Eksik aracı kurun: Python winget'ten (`Python.Python.3.15`), Node.js winget'ten (`OpenJS.NodeJS.LTS`), veya winget'i Microsoft Store'dan.
- Betik, tüm istenen bileşenler başarılı olduğunda 0 ile çıkar; eksik araçlar `-Check` kullanılmadıkça genel çalışmayı başarısız sayar.

### `pip index versions` Fallback / `--use-feature=fast-deps`

- `pip index versions pip`, yalnızca `pip install --upgrade --dry-run --ignore-installed --report` ile en son pip sürümü belirlenemediğinde (ağ/index) fallback olarak kullanılır. `Get-LatestFromIndexVersions`, `Available versions: <en son>, ...` biçimini ayrıştırır (pip 26.x’te doğrulandı).
- `--use-feature=fast-deps`, pip 26.x’te desteklenmez; betik spekülatif `--use-feature` bayrakları geçmez.

### `pip list --outdated --format=json` Başarısız Oluyor Ya Da Boş Dönüyor

- Betik önce `pip list --outdated --format=json` dener. JSON kullanılamazsa veya boş dönerse metin çıktısına düşer ve `Package / Version / Latest / Type` tablosunu ayrıştırır.
- Proxy, çevrimdışı ortam veya eski indeks boş sonuç verebilir; bağlantıyı doğrulamak için `py -m pip index versions <paket>` çalıştırın.
- 21.2'den eski pip sürümleri `--format=json` desteklemez; betik otomatik olarak metin ayrıştırmaya düşer.
- Fallback de boş dönerse tüm pip paketleri günceldir.

### `Update-Components.ps1` CI/CD JSON Raporu

- `-ReportPath <dosya>` UTF-8 JSON raporu (şema v1) üretir: `mode` (`check`/`execute`), `executionCompleted`, `host`, `plan`, `result`, `success`, `exitCode`. `-Check -ReportPath ...` değişiklik uygulamadan check modu raporu üretir.

### `npm outdated -g` Paketleri Gösteriyor Ama Update-Components Çalıştıktan Sonra Kalıyor

- `Update-Components.ps1`, `npm`’i `npm install --global npm@latest` ile yükseltir; sonra eski kalan her global paketi `npm install --global <pkg>@<latest>` ile günceller (major sürümler dâhil). Ardından `npm outdated -g` ile yeniden kontrol eder.
- `Results` içinde `Partially updated` olarak kalan bir paket, en son kurulumun o paketi güncel yapamadığı anlamına gelir. Günlük/rapordaki paket ayrıntısını inceleyin (ör. yerel derleme hatası, izin sorunu veya global olarak karşılanamayan paket) ve tanı için `npm install -g <pkg>@latest` komutunu el ile çalıştırın.
- Major sürüm yükseltmeleri global CLI davranışını değiştirebilir; `-Check` olmadan çalıştırmadan önce plan/ayrıntıları gözden geçirin.

### `Brave-Internal-Nightly-Updater.ps1` Kurulumdan Önce Duruyor

- Çıkış `1`: günlük veya önbellek klasörü oluşturulamadı ya da `LOCALAPPDATA` yok. Klasör izinlerini denetleyin; diğer başlatıcıların aksine bu araç `%TEMP%` altına yazmak yerine başarısız olur.
- Çıkış `2`: kurulum veya kapatma onayını reddettiniz ya da onayınıza rağmen Brave Nightly kapatılamadı. Etkileşimsiz oturum da onay alınamadığı için Otomatik kip tercihi okunmadan veya kaydedilmeden `2` ile iptal eder. Hiçbir şey kurulmadı; onayınızla ya da Otomatik kipte kapatıldıysa tarayıcı kendiliğinden yeniden açılır. Doğrulanmış kurulum paketi `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` altında kalır. Günlük, kalan ana tarayıcı sürecinin mi yoksa kalan yardımcı süreçlerin mi sonlandırıldığını adlandırır; sınırlı doğrulama beklemesinden sonra hâlâ çalışan bir Nightly süreci varsa ya da kapatma istemi yeniden geliyorsa Nightly'yi elle kapatıp yeniden çalıştırın.
- Çıkış `3`: `versions.brave.com` erişilemedi veya cevap temiz dört parçalı sürüm değildi. Bağlantıyı denetleyip yeniden deneyin.
- Çıkış `4`: GitHub, eşleşen `v<sürüm>` Nightly sürümünü tam olarak bir adet `BraveBrowserStandaloneNightlySetup.exe` ile sunmuyor. Bu yayımcı tarafındaki eksikliktir; atlatmayın.
- Çıkış `5`: SHA-256 veya Authenticode denetimi başarısız oldu ya da Brave parmak izi kaynaklarına erişilemedi. Hiçbir şey kurulmadı; doğrulamadan geçmeyen önbellek kopyasını kullanmayın.
- Çıkış `6`: kurulum programı başlatılamadı. Yeniden çalıştırın; yükleyici Windows onayını kendisi isteyebilir.
- Çıkış `7`: kurulum çalıştı ancak hedef sürüm, yol, mimari, ürün kimliği veya profil varlığı doğrulanamadı. Yeniden denemeden önce günlüğü inceleyin.
- Çıkış `8`: tek bir x64 Brave Nightly kurulumu bulunamadı. Araç yalnızca var olan kurulumu günceller; temiz bir makineye Nightly kurmaz.
- Çıkış `9`: Internal sürüm kurulu sürümden eski. Otomatik geri alma tasarım gereği engellidir.

### Tam Profil Yedeği Kısmi / Atlanan Dosyaları Listeliyor

Tam yedek profili dosya dosya kopyalar ve kopyalanan her dosyayı SHA-256 ile
doğrular. Kilitli kalan veya doğrulanamayan dosya yedeği kesmek yerine
atlanır: kopyalanıp doğrulanan dosyalar
`%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup\UserData_yyyyMMdd_HHmmss`
altında kalır, atlanan girdiler ve nedenleri o klasördeki
`_Updater-SkippedFiles.txt` dosyasına yazılır ve günlük konumla birlikte ilk
atlanan dosyaları uyarı olarak bildirir. Kısmi yedek korunur, eski yedekler
döndürülmez ve bu yedek için silme teklif edilmez. Eksiksiz bir yedek
gerekiyorsa Brave Nightly'yi başka dosyaları tutan artık süreçler dahil
tamamen kapatıp güncellemeyi yeniden çalıştırın. Hiçbir dosya kopyalanıp
doğrulanamazsa hedef kaldırılır ve yedeksiz devam edilip edilmeyeceği
sorulur.

### Brave Güncelleme Günlüğü Son Bölüm Olmadan Aniden Bitiyor

Eksiksiz bir Brave Nightly güncelleyici günlüğü toplam süre, günlük yolu ve
toplu iş sonu (`Exit code:` ve `Log:`) satırlarıyla biter. Daha önce biten
bir günlük — örneğin `Omaha kayıtları değiştirilmedi.` satırından hemen sonra
ve son bölüm olmadan — betik bitmeden konsolun veya süreç ağacının dışarıdan
sonlandırıldığını gösterir; betik hatasının delili değildir. Betik Omaha
satırından hemen sonra ve tarayıcı durumunu beklemeden önce
`Kurulum sonrası tarayıcı durumu ve kritik profil dosyaları denetleniyor.`
işaretini günlüğe yazar; böylece son tamamlanan adım görünür olur.
Güncelleyiciyi yeniden çalıştırıp yeni günlüğü inceleyin.

# Overview and Setup / Genel Bakış ve Kurulum

> **Language / Dil:** [English](#en) · [Türkçe](#tr)

<a id="en"></a>

## English

### What This Project Is
 
A personal Windows maintenance collection: `.bat` launchers that run
system tools inline, plus one PowerShell HTML report engine
(`Scripts/Bug-Report.ps1`), one PowerShell package updater
(`Tools/Update-Components.ps1`), one PowerShell Brave Internal Nightly
updater (`Tools/Brave-Internal-Nightly-Updater.ps1`), and the runtime
streaming helper used by `WinGet-Upgrade.bat`
(`Tools/Invoke-StreamedCommand.ps1`). See [README.md](../README.md)
for the script table and [Architecture](Architecture.md) for how they work.

### Requirements
 
- Windows with `cmd.exe`, PowerShell 5.1+, and (for `WinGet-Upgrade.bat` and `Update-Components.bat`) `winget`. The launchers prefer `pwsh` (the app alias under
  `%LOCALAPPDATA%\Microsoft\WindowsApps` first, then `PATH`) and fall back
  to Windows PowerShell 5.1; PowerShell 7+ is the recommended `pwsh` line and
  the setup command installs the latest 7.x from winget without pinning to a
  single release, so the host is not tied to a build that can go end-of-life.
  The full host manifest and setup live in the project layer
  (`Dependencies`):
  `powershell -NoProfile -File Tools/Install-Dependencies.ps1`.
- Administrator rights for `Repair-Windows.bat` and
  `Reset-Windows-Update.bat` only; the other scripts run as a normal user.
- Elevation posture: no launcher self-elevates; run everything standard
  except the two admin scripts above (see [SECURITY.md](../SECURITY.md)).
- `Bug-Report.ps1` reads the System and Application event logs, so the
  scheduling account needs permission to read them.
- `Update-Components.ps1` requires `py` (Python launcher), `npm`, `pipx` (installed via `py -m pip install pipx`), and optionally `winget` (for Node.js runtime and host-tool upgrades) plus `pymanager` (for Python runtime upgrades when the running runtime is managed by, or untracked by winget and served through, the Python install manager); it runs entirely in user scope and never self-elevates. The same Python installation runs `Tools/verify_mirror.py`, the mirror verifier (`--selftest` runs its fixture suite; two paths plus optional `--allow-missing` verify a pair).
- `Brave-Internal-Nightly-Updater.ps1` requires an existing Brave Internal Nightly installation for Windows x64 and outbound HTTPS access to `versions.brave.com`, `api.github.com`, `github.com`, and `brave-browser-downloads.s3.brave.com`. It runs in user scope; the Brave installer may show its own Windows consent prompt, but the tool never self-elevates.
- CI installs Python 3.11+ together with the latest 3.x interpreter so the mirror verifier tests actually run in every job. A weekly PowerShell check reads the upstream Python EOL calendar and raises the declared floor automatically when the oldest supported minor advances.

### Setup
 
No installation step exists. Clone the repository and run a launcher from
`Scripts/`, or schedule `Bug-Report.ps1`:
 
```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "Scripts\Bug-Report.ps1" -Period Daily
```
 
PowerShell 7 is recommended; on a host without it, use `powershell.exe` with the same arguments.
 
`-Period` accepts `Daily`, `Weekly`, or `Monthly`. Each run creates its log
folder on first use; runtime output lives under `Logs/<Name>/` and is never
committed (see [`.gitignore`](../.gitignore)). For local development hooks,
see [CONTRIBUTING.md](../CONTRIBUTING.md).
 
`Update-Components.ps1` runs directly (dry-run with `-Check`) and updates every host tool, runtime, and package — including Pester, gitleaks, actionlint, lychee, and PowerShell 7 — to the latest version. It can also emit a JSON report for CI/CD (`schemaVersion` 1, `mode`, `plan`, `result`, `success`):

```powershell
powershell -NoProfile -File Tools/Update-Components.ps1 -Check
powershell -NoProfile -File Tools/Update-Components.ps1 -Check -ReportPath Logs/Update-Components/report.json
```

`Brave-Internal-Nightly-Updater.ps1` is user-triggered and only updates an
existing Brave Internal Nightly installation; it never installs Nightly on a
machine that does not already have it and never runs in the background.
If Nightly is running when a real update starts, the tool asks separately
whether it may close the browser for that run. It requests a normal window
close first, then after a grace period terminates only the remaining main
browser process in one batch and lets helpers exit with it; if the browser
root is already gone and only helper processes remain (for example crashpad),
it terminates those helpers in one batch. It reopens Nightly at the end when
it was running at the start. Declining the close leaves the browser and its
processes untouched, and other Brave channels are never targeted. In every
prompt, Enter or Y/E means yes and
Backspace or N/H means no. For a real update, the tool resolves the saved
`BraveAutoMode` preference in `Scripts/Config.ini` at startup: `Yes` enables
Auto mode without asking, announces it before the first stage with a short hint
to set `BraveAutoMode=No` in that file, shows `Update (Auto mode)` on the mode
line, and tags every stage heading with `(Auto mode)`; a notice for a running
Nightly names Auto mode's close and reopen step. `No` keeps the per-run
question, and an absent, empty, or unrecognized entry gets one permanent
bilingual offer before the download whose answer is saved with a comment naming
this script (the answer applies to this run only if the save fails). Approving
Auto mode answers every later updater question in the run with its default
(Yes, including closing Nightly, the profile backup, and permanent full-backup
deletion), declining keeps every question separate, and Auto mode never
bypasses the version, hash, signature or process checks. A noninteractive
session cancels a real update with exit `2` before reading or saving the
preference, and `-Check` never resolves or offers Auto mode. Auto mode cannot
answer a Windows administrator (UAC) prompt: if the installer shows one during
installation, you must approve it yourself. Preview the comparison and release lookup without
downloading or installing:

```powershell
Scripts\Brave-Internal-Nightly-Updater.bat -Check
powershell -NoProfile -File Tools/Brave-Internal-Nightly-Updater.ps1 -Check
```

Logs go to `Logs/Brave-Internal-Nightly-Updater/`; a verified installer is kept
in `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` and the cache is cleared
after a completed run. With your approval the full profile is backed up to
`...\BraveInternalNightlyUpdater\Full-Backup` file by file, and each copied
file is verified by SHA-256; only a complete verified backup rotates the
previous one. A file that stays locked is skipped and listed with its reason
in `_Updater-SkippedFiles.txt` inside the backup; the partial backup is kept,
older backups are not rotated, and the log warns with the backup location and
the first skipped entries. If no profile file can be copied and verified, the
destination is removed and the tool asks whether to continue without a backup.
Six critical profile files are always copied to
`...\BraveInternalNightlyUpdater\Temp-Backup` and compared by SHA-256 after
installation; verified copies are removed, differences are reported and kept.
Before the profile backup the tool waits (bounded) for all Nightly processes to
exit, and a process that is still running cancels the run. After the install,
the Brave installer may already have started the browser: a running Nightly is
then reported, the comparison is skipped because open files cannot be proven
unchanged, and the temporary copy is kept. That is not a failed update; the
version check is the proof, and the exit code stays `0`. After the Omaha line
the tool logs a post-install check marker before it waits for the browser
state, so a log that stops earlier has a visible cause.
After a completed run that created a complete full backup, the tool asks
whether to delete that newest backup permanently; Enter or Y/E accepts,
Backspace or N/H keeps it.

### Language

Visible output is English by default. Every launcher and engine confirms
`Scripts/Config.ini` at startup before its language probe: when the file or
its `Language` entry is missing and a console is interactive, one bilingual
question asks for the language and the answer is saved without losing the
other settings (a noninteractive run writes nothing and keeps English). An
existing file that cannot be read reports its underlying error without
prompting and keeps English, and a failed write reports its error and leaves
English. To switch afterwards, edit the file to a single line:

```ini
Language=TR
```

Every `.bat` launcher, `Bug-Report.ps1`, `Tools/Update-Components.ps1`, and
`Tools/Brave-Internal-Nightly-Updater.ps1` then render their messages in
Turkish. An absent, unreadable, or malformed entry is treated as missing, the
key is read case-insensitively and the last `Language` entry wins, and any
value other than `TR` keeps English. The file is machine-local and
git-ignored, so it is never committed.

The same file keeps script-specific preferences. An entry that covers every
script is written directly; a script-specific preference is written under a
comment that names the script it applies to and is written in the configured
language. The Brave updater stores the answer to the permanent Auto mode offer
as `BraveAutoMode=Yes` or `BraveAutoMode=No`: `Yes` enables Auto mode without
asking, `No` keeps the per-run question, and an absent, empty, or unrecognized
value triggers the permanent offer again. Re-saving replaces the old active
entry and its preceding contiguous comment block, so no duplicate or orphaned
comment is left behind. Delete the line to be asked again.

<a id="tr"></a>

## Türkçe

### Bu Proje Nedir

Kişisel bir Windows bakım koleksiyonu: sistem araçlarını satır içi çalıştıran
`.bat` başlatıcıları ile bir PowerShell HTML rapor motoru
(`Scripts/Bug-Report.ps1`), bir PowerShell paket güncelleyici
(`Tools/Update-Components.ps1`), bir PowerShell Brave Internal Nightly
güncelleyici (`Tools/Brave-Internal-Nightly-Updater.ps1`) ve `WinGet-Upgrade.bat`
tarafından kullanılan çalışma zamanı akış yardımcısı
(`Tools/Invoke-StreamedCommand.ps1`). Betik tablosu için
[README.md](../README.md), çalışma biçimi için [Mimari](Architecture.md)
dosyasına bakın.

### Gereksinimler
 
- `cmd.exe`, PowerShell 5.1+ ve (`WinGet-Upgrade.bat` ve `Update-Components.bat` için) `winget`
  bulunan Windows. Başlatıcılar `pwsh'yi (önce `%LOCALAPPDATA%\Microsoft\WindowsApps`
  altındaki uygulama kısayolu, sonra `PATH`) yeğler, yoksa Windows PowerShell 5.1'e
  düşer; önerilen `pwsh` hattı 7+'dır ve kurulum komutu tek bir releases'e
  sabitlemeden winget'ten en son 7.x'i kurur, böylece host bir sona erme
  tarihi olan builds'e bağlanmaz.
  Tam konak bildirimi ve kurulum proje katmanındadır (`Dependencies`):
  `powershell -NoProfile -File Tools/Install-Dependencies.ps1`.
- Yalnızca `Repair-Windows.bat` ve `Reset-Windows-Update.bat` yönetici
  hakkı ister; diğer betikler normal kullanıcı olarak koşar.
- Yükseltme duruşu: hiçbir başlatıcı kendini yükseltmez; yukarıdaki iki
  yönetici betiği dışında her şeyi standart çalıştırın (bkz.
  [SECURITY.md](../SECURITY.md)).
- `Bug-Report.ps1`, System ve Application olay günlüklerini okur; bu yüzden
  zamanlayan hesabın bunları okuma izni olmalıdır.
- `Update-Components.ps1` için `py` (Python başlatıcı), `npm`, `pipx` (`py -m pip install pipx` ile kurulur) ve isteğe bağlı olarak `winget` (Node.js çalışma zamanı ve ana makine aracı yükseltmeleri için) ile `pymanager` (koşan çalışma zamanı Python Install Manager tarafından yönetiliyorsa veya winget'te izlenmiyorsa Python çalışma zamanı yükseltmeleri için) gerekir; tamamen kullanıcı kapsamında koşur ve asla kendini yükseltmez. Aynı Python kurulumu, ayna doğrulayıcısı `Tools/verify_mirror.py` dosyasını da çalıştırır (`--selftest` yerleşik fixture takımını koşar; iki yol ve isteğe bağlı `--allow-missing` bir çifti doğrular).
- `Brave-Internal-Nightly-Updater.ps1` için Windows x64 üzerinde var olan bir Brave Internal Nightly kurulumu ve `versions.brave.com`, `api.github.com`, `github.com` ile `brave-browser-downloads.s3.brave.com` adreslerine giden HTTPS erişimi gerekir. Kullanıcı kapsamında koşar; Brave yükleyicisi kendi Windows onay istemini gösterebilir, ancak araç asla kendini yükseltmez.
- CI, ayna doğrulayıcısı testlerinin her işte gerçekten çalışması için Python 3.11+ ve en son 3.x yorumlayıcısını kurar. Haftalık PowerShell denetimi Python EOL takvimini okur ve desteklenen en eski küçük sürüm ilerlediğinde bildirilen tabanı otomatik yükseltir.

### Kurulum
 
Kurulum adımı yoktur. Depoyu klonlayıp `Scripts/` içinden bir başlatıcı
çalıştırın ya da `Bug-Report.ps1` dosyasını zamanlayın:
 
```powershell
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "Scripts\Bug-Report.ps1" -Period Daily
```
 
PowerShell 7 önerilir; kurulu değilse aynı bağımsız değişkenlerle `powershell.exe` kullanın.
 
`-Period` değeri `Daily`, `Weekly` veya `Monthly` olur. Her betik günlük
klasörünü ilk kullanımda kendisi açar; çalışma zamanı çıktısı
`Logs/<Ad>/` altında yaşar ve asla commitlenmez (bkz.
[`.gitignore`](../.gitignore)). Yerel geliştirme kancaları için
[CONTRIBUTING.md](../CONTRIBUTING.md) dosyasına bakın.
 
`Update-Components.ps1` doğrudan çalıştırılabilir (kuru çalıştırma için `-Check`); Pester, gitleaks, actionlint, lychee ve PowerShell 7 dâhil tüm ana makine araçlarını, çalışma zamanlarını ve paketleri en güncel sürüme günceller:

```powershell
powershell -NoProfile -File Tools/Update-Components.ps1 -Check
```

`Brave-Internal-Nightly-Updater.ps1` kullanıcı tetiklemesiyle çalışır ve yalnızca var olan bir Brave Internal Nightly kurulumunu günceller; Nightly olmayan bir makineye Nightly kurmaz ve arka planda çalışmaz. Gerçek bir güncelleme başladığında Nightly açıksa araç, tarayıcıyı yalnızca o koşu için kapatıp kapatamayacağını ayrıca sorar. Onaydan sonra pencereye kapatma isteği gönderir ve beklemeden kalan ana tarayıcı sürecini tek seferde sonlandırır ve yardımcı süreçlerin kökle birlikte çıkmasına izin verir; tarayıcı kökü zaten kapanmış ve yalnızca yardımcı süreçler kalmışsa (örneğin crashpad) o yardımcıları tek seferde sonlandırır ve koşu başında açıksa sonunda Nightly'yi yeniden açar. Kapatmayı reddetmek tarayıcıya ve süreçlerine dokunmaz; diğer Brave kanalları hiçbir zaman hedef alınmaz. Her istemde Enter veya E/Y evet, Backspace veya H/N hayır demektir. Gerçek bir güncellemede araç, `Scripts/Config.ini` içindeki kayıtlı `BraveAutoMode` tercihini açılışta çözer: `Yes` Otomatik kipi sormadan etkinleştirir, ilk aşamadan önce kısa bir `BraveAutoMode=No` ipucuyla birlikte bildirir, mod satırında `Güncelleme (Otomatik kip)` yazar ve her aşama başlığını `(Otomatik kip)` ile işaretler; çalışan Nightly için bildirim Otomatik kipin kapatma ve yeniden açma adımını adlandırır. `No` koşu başına soruyu korur, satır yoksa, boşsa ya da tanınmıyorsa indirmeden önce bu betiği adlandıran bir yorumla cevabı kaydedilen iki dilli tek bir kalıcı teklif alır (kayıt başarısız olursa cevap yalnızca o koşu için geçerli olur). Otomatik kipin onaylanması koşudaki sonraki her güncelleyici sorusunu varsayılanıyla (Evet; Nightly'yi kapatma, profil yedeği ve tam yedeğin kalıcı olarak silinmesi dahil) cevaplar, reddetme her soruyu ayrı tutar ve Otomatik kip sürüm, karma, imza veya süreç denetimlerini asla atlamaz. Etkileşimsiz oturum, tercihi okumadan veya kaydetmeden gerçek güncellemeyi `2` çıkış koduyla iptal eder ve `-Check` Otomatik kipi hiç çözmez veya önermez. Otomatik kip bir Windows yönetici (UAC) istemini cevaplayamaz; kurulum programı kurulum sırasında bir tane gösterirse onayı kendiniz vermelisiniz. Karşılaştırmayı ve sürüm sorgusunu indirme ya da kurulum yapmadan önizleyin:

```powershell
Scripts\Brave-Internal-Nightly-Updater.bat -Check
powershell -NoProfile -File Tools/Brave-Internal-Nightly-Updater.ps1 -Check
```

Günlükler `Logs/Brave-Internal-Nightly-Updater/` altına yazılır; doğrulanmış kurulum paketi `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` altında tutulur ve tamamlanan koşudan sonra önbellek temizlenir. Onayınızla tam profil `...\BraveInternalNightlyUpdater\Full-Backup` altına dosya dosya yedeklenir ve kopyalanan her dosya SHA-256 ile doğrulanır; önceki yedeği yalnızca eksiksiz doğrulanmış yedek döndürür. Kilitli kalan dosya atlanır ve nedeniyle yedek içindeki `_Updater-SkippedFiles.txt` dosyasında listelenir; kısmi yedek korunur, eski yedekler döndürülmez ve günlük yedek konumunu ve ilk atlanan dosyaları uyarı olarak yazar. Hiçbir profil dosyası kopyalanıp doğrulanamazsa hedef kaldırılır ve araç yedeksiz devam edilip edilmeyeceğini sorar. Altı mühim profil dosyası her koşulda `...\BraveInternalNightlyUpdater\Temp-Backup` altına kopyalanıp kurulumdan sonra SHA-256 ile karşılaştırılır; doğrulanan kopyalar silinir, farklar bildirilir ve tutulur. Profil yedeği öncesinde araç (sınırlı bekleme ile) tüm
Nightly süreçlerinin çıkmasını bekler; hâlâ çalışan bir süreç koşuyu
iptal eder. Kurulumdan sonra Brave yükleyicisi tarayıcıyı çoktan başlatmış
olabilir: bu durumda çalışan Nightly bildirilir, açık dosyaların değişmediği
delillendirilemediği için karşılaştırma atlanır ve geçici kopya tutulur. Bu
başarısız bir güncelleme değildir; delil sürüm denetimidir ve çıkış kodu `0`
kalır. Omaha satırından sonra araç tarayıcı durumunu beklemeden önce kurulum
sonrası denetim işaretini günlüğe yazar; böylece daha önce biten bir günlüğün
görünür bir nedeni olur. Bu koşu eksiksiz bir tam yedek oluşturduysa araç bu
yeni yedeği kalıcı olarak silinebileceğini sorar; Enter veya E/Y kabul,
Backspace veya H/N tutar.

### Dil

Görünen çıktı varsayılan olarak İngilizcedir. Her başlatıcı ve motor açılışta,
dil probundan önce `Scripts/Config.ini` dosyasını teyit eder: dosya veya
`Language` girdisi yoksa ve konsol etkileşimliyse iki dilli tek bir soru dili
sorar ve cevap diğer ayarlar kaybolmadan kaydedilir (etkileşimsiz koşu hiçbir
şey yazmaz ve İngilizce kalır). Var olan bir dosya okunamıyorsa soru sormadan
altındaki hatayı bildirir ve İngilizce kalır; yazma başarısız olursa hatasını
bildirir ve İngilizce kalır. Sonradan değiştirmek için dosyayı tek satırla
düzenleyin:

```ini
Language=TR
```

Bundan sonra her `.bat` başlatıcı, `Bug-Report.ps1`, `Tools/Update-Components.ps1` ve `Tools/Brave-Internal-Nightly-Updater.ps1` iletilerini Türkçe gösterir. Girdi yoksa, okunamıyorsa veya bozuksa eksik sayılır, anahtar büyük/küçük harfe duyarsız okunur ve son `Language` girdisi geçerlidir; değer `TR` dışında bir şeyse İngilizce kalır. Dosya makineye özeldir ve git tarafından yok sayılır; bu yüzden asla commitlenmez.

Aynı dosya betiğe özel tercihleri de tutar. Tüm betikleri kapsayan girdiler doğrudan yazılır; betiğe özel bir tercih ise uygulandığı betiği adlandıran ve ayarlı dilde yazılan bir yorumun altına yazılır. Brave güncelleyici kalıcı Otomatik kip teklifinin cevabını `BraveAutoMode=Yes` veya `BraveAutoMode=No` olarak tutar: `Yes` Otomatik kipi sormadan etkinleştirir, `No` koşu başına soruyu korur, değer yoksa, boşsa ya da tanınmıyorsa kalıcı teklif yeniden sorulur. Yeniden kaydetmek eski etkin girdiyi ve ondan hemen önceki bitişik yorum bloğunu değiştirir; böylece yinelenen veya sahipsiz yorum kalmaz. Yeniden sorulması için satırı silin.

# Changelog / Değişiklik Günlüğü

> **Language / Dil:** [English](#en) · [Türkçe](#tr)

---

<a id="en"></a>

## English

### Unreleased — 2026-11-22

Post-release fix and cleanup-mode choice: the execution report no longer collapses to an empty row when packages are updated, and `Repair-Windows.bat` asks which component-store cleanup mode to use.

**Changed:**
- The Brave updater now gates termination behind a second explicit consent that covers only the current run: if Nightly is running, it asks whether it may be closed, requests a normal window close (`CloseMainWindow`) first, terminates the whole remaining Nightly process tree from that installation in one batch after a grace period, and reopens Nightly in a `finally` block when it was running at the start and was actually terminated. The install consent is asked before the close step, the backup question keeps the exact destination in the prompt, and declining the close cancels with exit `2` without touching any process. All consent prompts now read a single key, with Enter or `Y`/`E` for yes and Backspace or `N`/`H` for no; Turkish prompts mirror this as `E/H`.
- The Brave launcher, engine, and tests are standardized on `Brave-Internal-Nightly-Updater`: `Scripts/Brave-Internal-Nightly-Updater.bat`, `Tools/Brave-Internal-Nightly-Updater.ps1`, `Tests/Brave-Internal-Nightly-Updater.Tests.ps1`, and `Tests/Brave-Internal-Nightly-UpdaterBat.Tests.ps1`; logs live under `Logs/Brave-Internal-Nightly-Updater/`. The existing log folder was moved to the new name with its index entry preserved, and no log was lost. The failed run of 8 December 2026 was caused by a merged statement line that bound the consent check to the close helper's timeout parameter; the line is split again and a regression test pins the separation.
- The Brave updater now explicitly refuses silent installers: any release asset whose name contains `Silent` (for example `BraveBrowserStandaloneSilentNightlySetup.exe`) is rejected with exit `4` before anything is downloaded, the plan prints `Installer type: Full interactive`, and the log states that silent setups are never run, because they can bypass the interactive consent (Brave issue https://github.com/brave/brave-browser/issues/61998#issuecomment-7520502958).
- The user-approved full profile backup moved to `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup\UserData_yyyyMMdd_HHmmss`; after a verified copy the previous `UserData_*` backup in that folder is removed in a controlled rotation, so only the newest full backup is kept. Both backups now run only after the close consent and the actual termination, because files held open by a running browser cannot be backed up completely.
- Six critical profile files (`Bookmarks`, `Bookmarks.bak`, `Favicons`, `Favicons-journal`, `Preferences`, `Secure Preferences`) are always copied from `User Data\Default` to `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Temp-Backup` before installation with their SHA-256 recorded. After installation every file is compared against the recorded hash; when all are proven unchanged the temporary copy is removed, and otherwise each difference is reported as a warning and the copy is kept at `Temp-Backup` for manual comparison.
- The cache folder `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` is cleared after a completed run; a cancelled or failed run keeps the verified installer so a retry does not re-download.
- Every user-facing script now renders in English by default and switches fully to Turkish when `Scripts/Config.ini` contains `Language=TR`. The `.bat` launchers keep an adjacent English/Turkish `MSG_*` pair for each visible line, `Tools/Update-Components.ps1`, `Tools/Brave-Internal-Nightly-Updater.ps1`, and `Scripts/Bug-Report.ps1` route every visible string through `T` from the new `Scripts/Get-ProjectText.ps1`, and the report engine also sets `<html lang>` from the resolved language. Internal tokens, JSON report fields, and English literals used in comparisons stay English; only display text is translated. A missing, unreadable, malformed, or unknown config keeps English, and the config file is git-ignored and never committed.
- `Repair-Windows.bat` now centralizes its visible text in a `:SetMessages` block and maps internal results (`OVERALL`, `RESULT`, `SVC_STATE`, `CLEANUP_STATE`, `WUG_RESULT`) to display variables, so the log keeps stable English tokens while the console follows the selected language.
- `Repair-Windows.bat` now offers two startup modes: `1` Standard (`/StartComponentCleanup`) and `2` ResetBase (`/StartComponentCleanup /ResetBase`). Empty, invalid, or closed input selects Standard; ResetBase shows an explicit warning that existing update packages can no longer be uninstalled. The choice, warning, command line, and summary line are logged, so the selected mode is auditable. The previous flow always ran `/ResetBase` without asking.
- All six launchers now publish the workload exit code with `exit /b %EXITCODE%`. Multi-step launchers return 1 when any step fails. `Update-Components.bat` invokes the updater directly, so the captured code is the updater's rather than the logger's.
- `Update-Components` output is now live. The launcher passes `-LogPath` to `Tools/Update-Components.ps1`, which appends every rendered line to the log as it prints it instead of buffering the whole run in a scratch file. Console colors mark steps (cyan), update-available rows (magenta), successes (green), warnings (yellow), and errors (red); the log stays plain UTF-8, so it remains diffable.
- `Update-Components` now closes phase 1 with the number of updates found and their component names, and closes phase 2 with how many planned component updates were applied successfully. `Update available` rows and the phase 1 closing line are magenta, so the actionable lines stand out from the neutral plan.
- `Update-Components` now prints one live line per component as soon as its check or update step ends, instead of staying silent through the long winget/pip/Pester commands and then dumping the plan and result tables at once. The closing plan/result tables were removed because they repeated every line; only the `1/2 Found ...` and `2/2 ... applied successfully` totals remain. Phase 2 emits a result line only for components with a planned update, so up-to-date components are not printed twice. Detected package names are printed once at detection time (`Show-PlanItems`), and the JSON report still carries the full plan/result data.

**Fixed:**
- `Update-Components` no longer treats the Python install manager's own winget package version as the Python runtime's update target. When the running runtime is managed by the Python install manager (or is untracked by winget), the target version comes from the manager's online index (`pymanager list --online`), the plan shows the real release (for example `3.15.2 -> 3.15.3` with `pymanager tag 3.15-64; source: pymanager index`), and phase 2 upgrades the runtime with `pymanager install --update <tag>` instead of `winget upgrade --id Python.PythonInstallManager`. The run of 9 December 2026 compared the runtime 3.15.2 against the manager package 26.5.240.0, upgraded only the manager, and the follow-up run then reported the runtime as up to date while Python 3.15.3 had already been released (8 December 2026). A winget row is now trusted only when its installed version equals the running runtime, and a regression test forbids the manager package id inside the updater.
- `Update-Components` now tracks pipx itself and its managed packages in separate plan/result rows. The header no longer repeats the package list as a count (`1 package(s) + pipx ...`): each outdated package is printed once as `name current -> latest`, and pipx itself uses its real `pipx --version` values. Phase 2 upgrades pipx with `pipx upgrade pipx` and each managed package with its own `pipx upgrade <name>` call instead of `pipx upgrade-all`, so a failure names its package and successful updates stay applied. The result collector has thirteen rows.
- `Update-Components` summary now says `All operations completed successfully` instead of `All updates completed successfully`. With an empty plan there are no updates to report, so the former claim was misleading; the failure line likewise says `Some operations failed or were skipped`. Exit codes and the JSON `success` field are unchanged.
- `WinGet-Upgrade.bat` no longer claims `Downloading: available winget packages...` when winget finds nothing. The step now announces `Checking for available winget packages...` before the command, then reports the real result from the captured output: `No updates available` for winget's no-match/no-upgrade messages, otherwise `Updates applied` (or a failure note when the step exit code is nonzero). Both lines go to console and log.
- `Clear-DnsClientCache.bat` now prints `Clear-DnsClientCache step finished.` between the command output and the exit-code line, so a successful step with no cmdlet output is still visibly acknowledged.
- `Update-Components` prints `2/2 Applying...` only when the plan has at least one `Update available` row. With an empty plan the phase consists solely of the `2/2 No component updates to apply` total, and the extra blank line before it is suppressed.
- `Update-Components` now prints `Downloading: <component>...` (cyan) before each package-manager download, so the screen is not silent while winget/pip/npm/Pester fetch and install. The raw command stays on the dim DEBUG line. `-Check` mode never prints a download line because it runs no installers.
- `Update-Components.bat` no longer drains buffered keystrokes before `pause`. That drain consumed the first press, so the exit prompt appeared only after a press and a second press was needed. The prompt now appears immediately and one press exits.
- All six launchers now follow the same exit rule: no `KeyAvailable`/`ReadKey` drain before `pause`, so the prompt appears immediately and one press exits. `Repair-Windows.bat` had the drain before `goto :End`; `Clear-DnsClientCache.bat` before its optional `pause`; `Reset-Windows-Update.bat` and `WinGet-Upgrade.bat` directly before `pause`. A shared Pester invariant now checks all six. `WinGet-Upgrade.bat` also prints a progress line to screen and log before its two network steps (`Downloading: winget source metadata...` and `Checking for available winget packages...`).
- `Show-PlanItems` no longer emits a blank `      - ` line when a plan row has no `Items` or the component is unknown. `@($null)` is a one-element array in PowerShell, so the previous unguarded `foreach` rendered an empty bullet; a runtime regression test plants the removed guard and confirms the defect is detected.
- `.editorconfig` now declares `end_of_line = lf` for `*.py`, matching the `eol=lf` attribute in `.gitattributes`; an editor honoring the old declaration would have written CRLF into Python files. `Tools/Check-LineEndings.ps1` also fails when the two declarations disagree, including brace-glob sections such as `*.{yml,yaml}`, and a planted disagreement is covered by a named test.
- Script-scope `$result` assignments in the execution phase rebound `$script:Result` (PowerShell variable names are case-insensitive). The twelve-row result collector was replaced by an exit code, so every update run rendered `* : []` while still claiming success. Renamed those locals to `$commandExit` and the winget probe local to `$wingetStatus`.
- `Set-Result` now validates the collector before each update, and `Assert-ResultCollector` checks the complete twelve-row shape plus non-empty `Component`/`Status` fields before the final total. A broken collector fails closed instead of reporting success; the run terminates before rendering and before the JSON report, so `-ReportPath` writes no file in that failure mode and the `[ResultCollector]` error plus a nonzero exit are the CI signal.
- `Tools/Invoke-Gate.ps1` now runs `lychee` over tracked `*.md` files instead of the whole working tree, so git-ignored local documents cannot fail a local gate that mirrors CI. `Tests/Invoke-Gate.Tests.ps1` pins the tracked-file scope.
- Release verification no longer requires the GitHub pre-release flag. Brave published `v1.103.19` on 8 December 2026 with `prerelease: false`, so the 9 December 2026 run stopped with exit `4` even though the Nightly release, tag and full installer were all correct. The `draft` check, the tag match, the Nightly release-name check and the exact full-installer asset check remain, so verification rests on the fields that actually identify the release; a regression test proves both flag values are accepted.
- The Brave updater now reads `--user-data-dir` from a quote-aware command-line tokenization and lets only the main browser process define the profile, ignoring helper processes such as `--type=crashpad-handler`. Crashpad passes the switch as `"--user-data-dir=C:\...\User Data"`, and the previous pattern truncated the value at the first space; the 9 December 2026 log therefore reported `...\Brave-Browser-Nightly\User`, skipped both profile backups against the real `User Data` folder, and would have reopened Nightly on an empty profile. Regression tests cover the quoted whole-token form, a quoted value, an unquoted value, helper-process isolation, and the ambiguity stop.
- The Brave updater now terminates the remaining Nightly process tree in one `Stop-Process` call with the browser root first, instead of killing each process id on its own. The 10 December 2026 run printed nine `A Nightly process could not be terminated: ... no process with the identifier ... was found` warnings, because every one of those processes had already exited between the liveness check and its own kill. An exited process is no longer a failure: the tree is derived from `Win32_Process.ParentProcessId` (Windows PowerShell 5.1 exposes only `Process.Kill()`, so the .NET Core entire-tree overload is out of reach), the batch discards its error stream, and the closing verification loop is the evidence of success. A process that is still alive but whose path cannot be read keeps counting as a target, so the safe side is preserved; only a process that vanished while its path was read is skipped. The same run also printed the restored browser state twice (`Brave Nightly is already running; no second instance was started.`); the start helper is now silent on that path and the caller reports the state once.
- Nine tracked PowerShell files carried non-ASCII text without a UTF-8 byte order mark. Windows PowerShell decodes a BOM-less script with the legacy ANSI code page, so on any host whose ANSI page is not UTF-8 the Turkish text inside a string or a regex character class changed meaning, and a heading-case or language check would have compared the wrong characters without failing. Those nine files now carry the BOM, and `Tests/SourceEncoding.Tests.ps1` fails by name when a non-ASCII script loses it. The guard reads the tracked tree, keeps its non-ASCII test to ordinal matching because a case-insensitive range folds `I` into the dotless `i` under a Turkish culture, and assembles its damaged sample at run time so no damaged file lives in the repository.

**Added:**
- `Scripts/Get-ProjectText.ps1` — the single product language owner: `Get-ProjectLanguage` reads the anchored `Scripts/Config.ini`, `Get-ProjectText` selects English or Turkish, and `T <English> <Turkish>` is the positional wrapper used by every engine. `Tests/Get-ProjectText.Tests.ps1` covers absent, unreadable, malformed, and commented configs, case-insensitive `TR`, the last-entry rule, and the English fallback.
- `Tests/LauncherLanguage.Tests.ps1` — one shared contract over every `.bat` launcher: it resolves the language through `Get-ProjectText.ps1`, defaults to English, defines each `MSG_*` message as an adjacent English/Turkish pair, and asserts that Turkish characters appear only on the Turkish lines.
- `Scripts/Brave-Internal-Nightly-Updater.bat` and `Tools/Brave-Internal-Nightly-Updater.ps1` — user-triggered updater for an existing Brave Internal Nightly installation (Windows x64). It reads the Internal version from `versions.brave.com`, requires the exact `v<version>` GitHub release (`draft: false`, Nightly release name), selects `BraveBrowserStandaloneNightlySetup.exe`, requires at least one SHA-256 source and cross-checks the GitHub API digest with the published `.sha256` sidecar when both exist, verifies the installer against Brave's published Authenticode thumbprints, asks for explicit consent, runs the full interactive installer with `-Wait`, and re-verifies version, install path, architecture, product identity and profile presence afterwards. `-Check` performs the read-only comparison and release lookup without downloading or installing. The tool never self-elevates, closes the browser only with explicit consent for the current run and reopens it when it was running at the start, never changes Omaha/registry update entries, and never writes to the browser profile. Exit codes 0–9 separate environment, cancellation, network, release, integrity, install, post-install, detection and rollback outcomes.
- `Tests/Brave-Internal-Nightly-Updater.Tests.ps1` and `Tests/Brave-Internal-Nightly-UpdaterBat.Tests.ps1` — Pester coverage for the updater: version normalization and numeric comparison, release/asset selection, official URL and digest/sidecar checks, thumbprint validation, mocked signature and process detection, profile backup boundaries, post-install verification, plus the launcher's log-folder, argument-forwarding and exit-prompt contract. No test downloads a package, launches the installer or touches a live Brave installation.
- Executable Pester regression that extracts the collector and guard from source, reproduces the case-insensitive collision and asserts the guard rejects it; a static test forbids new generic `$result` assignments.
- `Tools/Check-LineEndings.ps1` and `Tools/Repair-LineEndings.ps1`: the local gate now has a `LineEndings` check that fails on mixed endings or on a working-tree ending that disagrees with the declared `eol` attribute; the repair tool changes only supplied or changed files and preserves BOM and encoding. `Tests/LineEndings.Tests.ps1` plants both defect classes in a throwaway git fixture, and the CI validate jobs mirror the check.
- GitHub `quality.yml` also runs the full Pester suite on `windows-latest`, so the five CMD-based cleanup-mode tests execute in CI instead of being skipped on Ubuntu. The Linux job keeps running every platform-neutral check.

### V0.1.1.2 — 2026-11-21

Post-release hardening: dotted versions compare numerically, the GitLab link check resolves its Rust tool from a verified release, and the bilingual documentation and mirror verifier no longer drift.

**Added:**
- `Tests/Update-Components.Tests.ps1` — host-tool coverage that extracts and runs `Compare-ToolVersion` from the updater source.
- `Tests/Invoke-Gate.Tests.ps1` — GitLab CI parity test: every gate job exists, images and Go tools stay on latest, and lychee never returns as a Go module.
- Two mirror-verifier fixtures for checklist items without a backticked anchor (18/18 cases).

**Changed:**
- `Tools/Update-Components.ps1` compares dotted versions component-wise with missing components read as zero, so winget's four-part version and PowerShell's three-part version agree (`7.7.0` equals `7.7.0.0`). An update is claimed only when the target is strictly newer.
- `Docs/Architecture.md` documents host tools, PowerShell 7, Pester, numeric version comparison, and `-ReportPath` in both languages.
- `Docs/Troubleshooting.md` is back to ten sections per language.
- `.gitignore` ignores Python bytecode cache (`__pycache__/`, `*.pyc`).

**Fixed:**
- `.gitlab-ci.yml` link check resolves the latest lychee release for the runner architecture, verifies its published SHA-256, and installs the binary; the previous `go install .../lychee` could never build a Rust tool.
- `Tools/Install-Dependencies.ps1` keeps `--exact` on the winget ID probe in `Install-Winget`, so a similarly named package cannot be mistaken for the intended one.
- `CHANGELOG.md` English sections were restored to full symmetry with the Turkish ones; the historical PowerShell 7.6.9 reference was corrected to 7.6.7.
- `Tools/verify_mirror.py` no longer compares prose for checklist items without a backticked anchor, so a correct translation cannot report false drift.
- `Docs/Troubleshooting.md` Turkish sections moved out of the English block; the missing English section was restored.

### V0.1.1.1 — 2026-11-21

Latest-version policy across CI and tooling: third-party actions resolve current code via default-branch refs, images and CLI tools track latest, host dependencies install at latest, and a mirror verifier with a fixture suite guards the bilingual AGENTS.md mirror.

**Added:**
- `Tools/verify_mirror.py` — developer-side mirror verifier: sync-sha plus structure parity (sections, heading depths, top-level rules, fences, tables, ordered checklist anchors), `--selftest` fixture suite, `--allow-missing` for CI; `Tests/Verify-Mirror.Tests.ps1` covers it.
- `Update-Components.ps1` also updates Pester, gitleaks, actionlint, lychee, and PowerShell 7 to latest alongside Python/pip/pipx/Node/npm.

**Changed:**
- Third-party GitHub Actions use their default branch (`@main`, `@master` where that is the default) instead of SHA pins; GitLab base images use `latest` tags and CLI tools use `go install @latest`; gitleaks resolves the latest release at run time with checksum verification.
- Host dependencies (`Install-Dependencies.ps1`, manifest, docs) install and report at latest instead of exact versions.
- `sha_pinning_required` is disabled for the repository; documented in AGENTS.md with the default-branch rationale.

**Fixed:**
- AGENTS.md CodeQL/auto-approve rules matched reality (GitHub default setup; no auto-approve workflow); stale "pinned" comments removed from CI files.
- Dependency tables and command docs no longer name retired exact versions.
- Markdown headings follow title case with fully uppercase abbreviations; a `Heading and abbreviation case` rule was added (code, anchors and literal strings untouched).
- Retired `IPConfig-FlushDNS.bat` name in the release-note template replaced with `Clear-DnsClientCache.bat`; dead local shortcut removed.

### V0.1.1.0 — 2026-11-09

**Added:**
- `Update-Components.bat` / `Tools/Update-Components.ps1` — user-scope updater for Python/pip, pipx itself and pipx-managed packages, and Node.js/npm global packages, with `-Check` dry-run, plan/result tables, `-ReportPath <file>` JSON report (schema v1, `check`/`execute`, `plan`/`result`), and `Scripts/Update-Components.bat -Check` argument forwarding.
- Static Pester coverage for `Update-Components.ps1` and `Update-Components.bat` launcher contract.

**Changed:**
- `Update-Components.ps1` detects pipx itself via `pipx --version` and pipx-managed packages via `pipx list --json` + `pip index versions`; upgrades pipx itself via `pipx upgrade pipx` and all pipx-managed packages via `pipx upgrade-all`. Component appears as `pipx` to match `pip`/`npm` naming.
- The recommended and pinned PowerShell line is 7.6.9; the setup command requests this exact version from winget.
- `Update-Components.ps1` winget detection uses a hybrid path (optional `Microsoft.WinGet.Client`, fixed-width table parsing, `--upgrade-available`) and resolves Python winget IDs via candidates/query fallback; unparseable target versions are reported honestly (`Unknown`) instead of claiming up-to-date.
- `Update-Components.ps1` pip target detection prefers `pip install --dry-run --ignore-installed --report` JSON and falls back to `pip index versions` parsing (verified on pip 26.x); `--use-feature=fast-deps` is not used on pip 26.x.
- `Update-Components.ps1` upgrades `npm` itself and upgrades each outdated global npm package to the latest available version via `npm install --global <pkg>@<latest>` (including major versions), then rechecks `npm outdated -g`; stale/ambiguous results are avoided by parsing `npm outdated -g --json` as an object keyed by package name.
- `Update-Components.ps1` console output is English-only and includes live checking progress markers (including `Node.js/winget`).
- Network-activity policy updated to list `WinGet-Upgrade.bat` and `Update-Components.bat` (via `Tools/Update-Components.ps1`) as the only exceptions; user-facing docs, architecture, and troubleshooting updated.

### V0.1.0.1 — 2026-10-23

Reliability and hardening release: one PowerShell engine per launcher, evidence-based Repair reporting, a modern DNS command, a seven-check local gate, and complete bilingual documentation.

**Added:**
- `Clear-DnsClientCache.bat` — flushes the DNS cache with the `Clear-DnsClientCache` cmdlet; replaces `IPConfig-FlushDNS.bat`, needs no elevation, and supports `/nopause`.
- `Bug-Report.ps1` filters — searchable text, System/Application toggles, date range, and dropdown checkbox lists for event IDs and providers, with a select-all control and live labels.
- `Tools/Invoke-Gate.ps1` — one local gate running the seven checks CI declares: Syntax, Whitespace, Mojibake, Commits, Pester, Hygiene, LinkCheck.
- `Tools/Check-Mojibake.ps1` — encoding gate for tracked files, commit messages, and JSON payloads; bundled Git hooks and CI text audits use it.
- `Tools/Install-Dependencies.ps1` — one host dependency setup command with `-Check` verification.
- Bilingual guides under `Docs/` (overview/setup, architecture, troubleshooting), repository policy and ownership files, pull request template, and local Git hooks.
- GitLab CI mirror, weekly Dependabot updates, scheduled release-text audit, and Pester suites for the repair, report, gate, encoding, dependency, and WinGet helpers.

**Changed:**
- `.bat` launchers resolve one PowerShell engine per run (`pwsh` app alias, `pwsh` from PATH, then Windows PowerShell 5.1) and reuse it for timestamps, BOM checks, workload, and drain calls.
- `Repair-Windows.bat` records per-stage start/end timestamps (UTC+03:00), exit codes, and elapsed milliseconds, then prints a nine-line summary, total time, and overall status; missing evidence reports `INDETERMINATE`, `net start` code 2 is accepted only when `sc query` reports the service running, and a DISM cleanup recommendation requires review.
- `Clear-DnsClientCache.bat` clears an inherited `NOPAUSE` variable before parsing `/nopause`.
- Link Check runs on Markdown pushes to `main` as well as weekly and on pull requests.
- The recommended PowerShell release is 7.6.7; setup documentation names the dependency manifest and keeps WinGet at user scope.
- Documentation and governance now cover the project layer, release deprecation, the full root-document set, and Türkiye-pinned timestamps.

**Removed:**
- `Scripts/IPConfig-FlushDNS.bat` — replaced by the UAC-free `Clear-DnsClientCache.bat`.

**Fixed:**
- Launcher timestamps no longer break when the PowerShell path contains `(` or `&`.
- The local gate fails when `actionlint` or `lychee` is missing instead of reporting a skipped check and exiting 0; its header now states that LinkCheck fetches URLs.
- `Invoke-Gate.Tests.ps1` maps every gate check to its workflow step and pins the workflow file set.
- `Repair-Windows.bat` exits `1` for every overall status except `SUCCESS` and `SUCCESS (restart required)`; its SFC output is decoded from UTF-16LE before being appended, eliminating NUL bytes in the log.
- `Bug-Report.ps1` writes reports as UTF-8 with BOM again, matching the v0.1.0.0 behavior.
- Documentation security posture, launcher claims, Turkish grammar, and Windows Update / WinGet guidance are corrected.
- `Update-Components.ps1` `ConvertFrom-WingetTable` no longer returns empty rows when winget's separator line is one continuous run of dashes; column boundaries are now derived from the header line's whitespace gaps, and `Get-WingetPackageStatus` adds a regex fallback that extracts the Available version from raw output, so Node.js (and other packages) are detected instead of reporting `Unknown`.

### V0.1.0.0 — 2026-09-16

First release: personal Windows maintenance script collection.

**Added:**
- `Repair-Windows.bat` — DISM + SFC + WinSxS maintenance (includes ResetBase).
- `Reset-Windows-Update.bat` — reset Windows Update components.
- `IPConfig-FlushDNS.bat` — flush DNS cache.
- `WinGet-Upgrade.bat` — upgrade all packages.
- `Bug-Report.ps1` — single-file daily/weekly/monthly HTML report engine (`-Period`).

**Infrastructure:**
- Each script creates its own `Logs/<Name>/` folder and keeps an `index.txt` run ledger.
- Console and log output are identical; logs are written as UTF-8 with BOM.
- `Logs/` contents stay out of version control.

---

<a id="tr"></a>

## Türkçe

### Unreleased — 2026-11-22

Yayın sonrası düzeltme ve temizlik kipi seçimi: paket güncellendiğinde yürütme raporu artık boş satıra çökmüyor ve `Repair-Windows.bat` bileşen deposu temizlik kipini soruyor.

**Değişen:**
- Brave güncelleyici artık sonlandırmayı yalnızca geçerli koşuyu kapsayan ikinci bir açık onaya bağlıyor: Nightly açıksa kapatılıp kapatılamayacağını soruyor, önce normal pencere kapatması ister (`CloseMainWindow`), bekleme süresinden sonra o Nightly kurulumundan kalan tüm süreç ağacını tek seferde sonlandırır ve koşu başında açıksa gerçekten sonlandırıldığında Nightly'yi `finally` bloğunda yeniden açar. Kurulum onayı kapatma adımından önce sorulur, yedek sorusu tam hedef yolu istemde taşır ve kapatmayı reddetmek hiçbir sürece dokunmadan `2` ile iptal eder. Tüm onay istemleri artık tek tuş okur: evet için Enter veya `Y`/`E`, hayır için Backspace veya `N`/`H`; Türkçe istemler bunu `E`/`H` olarak yansıtır.
- Brave başlatıcısı, motoru ve testleri `Brave-Internal-Nightly-Updater` adında standartlaştırıldı: `Scripts/Brave-Internal-Nightly-Updater.bat`, `Tools/Brave-Internal-Nightly-Updater.ps1`, `Tests/Brave-Internal-Nightly-Updater.Tests.ps1` ve `Tests/Brave-Internal-Nightly-UpdaterBat.Tests.ps1`; günlükler `Logs/Brave-Internal-Nightly-Updater/` altına yazılır. Var olan günlük klasörü yeni adla taşındı ve index girdisi korundu; hiçbir günlük kaybolmadı. 8 Aralık 2026'daki başarısız koşuya yol açan, onay denetimini kapatma yardımcısının zaman aşımı parametresine bağlayan birleşik satır yeniden ayrıldı ve ayrımı saptayan bir regresyon testi eklendi.
- Brave güncelleyici artık sessiz kurulum paketlerini açıkça reddediyor: adında `Silent` geçen herhangi bir sürüm varlığı (örneğin `BraveBrowserStandaloneSilentNightlySetup.exe`) hiçbir şey indirilmeden `4` ile reddedilir, plan `Installer type: Full interactive` satırını yazar ve günlük sessiz kurulumların asla çalıştırılmadığını bildirir; çünkü etkileşimli onayı atlayabilirler (Brave sorunu https://github.com/brave/brave-browser/issues/61998#issuecomment-7520502958).
- Kullanıcı onaylı tam profil yedeği `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup\UserData_yyyyMMdd_HHmmss` konumuna taşındı; doğrulanmış kopyadan sonra o klasördeki önceki `UserData_*` yedeği kontrollü biçimde kaldırılır, böylece yalnızca en yeni tam yedek kalır. Her iki yedek de artık yalnızca kapatma onayı ve gerçek sonlandırmadan sonra alınır; çünkü açık tarayıcının tuttuğu dosyalar eksiksiz yedeklenemez.
- Altı kritik profil dosyası (`Bookmarks`, `Bookmarks.bak`, `Favicons`, `Favicons-journal`, `Preferences`, `Secure Preferences`) kurulumdan önce her koşulda `User Data\Default` altından `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Temp-Backup` klasörüne SHA-256 değerleriyle kopyalanır. Kurulumdan sonra her dosya kaydedilen özetle karşılaştırılır; tümü değişmeden kanıtlanırsa geçici kopya kaldırılır, aksi durumda her fark uyarı olarak bildirilir ve kopya elle karşılaştırma için `Temp-Backup` altında tutulur.
- `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` önbellek klasörü tamamlanan koşudan sonra temizlenir; iptal edilen veya başarısız bir koşu, yeniden denemenin paketi yeniden indirmemesi için doğrulanmış paketi tutar.
- Artık tüm kullanıcıya dönük betikler varsayılan olarak İngilizce gösteriyor, `Scripts/Config.ini` içinde `Language=TR` varsa tamamen Türkçeye geçiyor. `.bat` başlatıcıları görünen her satır için bitişik bir İngilizce/Türkçe `MSG_*` çifti tutuyor; `Tools/Update-Components.ps1`, `Tools/Brave-Internal-Nightly-Updater.ps1` ve `Scripts/Bug-Report.ps1` görünen her dizgiyi yeni `Scripts/Get-ProjectText.ps1` dosyasındaki `T` üzerinden geçiriyor, rapor motoru ayrıca `<html lang>` değerini çözülen dilden kuruyor. İç belirteçler, JSON rapor alanları ve karşılaştırmalarda kullanılan İngilizce değişmezler İngilizce kalıyor; yalnızca görünen metin çevriliyor. Dosya yoksa, okunamıyorsa, bozuksa ya da bilinmeyen bir değer taşıyorsa İngilizce kalıyor ve yapılandırma dosyası git tarafından yok sayıldığı için asla commitlenmiyor.
- `Repair-Windows.bat` görünen metnini artık `:SetMessages` bloğunda topluyor ve iç sonuçları (`OVERALL`, `RESULT`, `SVC_STATE`, `CLEANUP_STATE`, `WUG_RESULT`) görüntü değişkenlerine eşliyor; böylece günlük kararlı İngilizce belirteçleri korurken konsol seçilen dili izliyor.
- `Repair-Windows.bat` artık açılışta iki kiş sunar: `1` Standart (`/StartComponentCleanup`) ve `2` ResetBase (`/StartComponentCleanup /ResetBase`). Boş, geçersiz veya kapalı girdide Standart seçilir; ResetBase, mevcut güncelleştirme paketleri artık kaldırılamayacağına dair açık uyarı gösterir. Seçim, uyarı, komut satırı ve özet satırı günlüğe yazılır; böylece hangi kipin kullanıldığı denetlenebilir. Önceki akış `/ResetBase` komutunu sormadan her zaman çalıştırıyordu.
- Altı başlatıcının tamamı iş yükü çıkış kodunu `exit /b %EXITCODE%` ile yayımlıyor. Çok adımlı başlatıcılar herhangi bir adım başarısız olduğunda 1 döndürüyor. `Update-Components.bat` güncelleyiciyi doğrudan çağırıyor; böylece yakalanan kod logger'ın değil güncelleyicinin kodu oluyor.
- `Update-Components` çıktısı artık canlı akıyor. Başlatıcı `Tools/Update-Components.ps1` betiğine `-LogPath` iletiyor; betik tüm koşuyu geçici dosyada tamponlamak yerine her satırı bastığı anda günlüğe ekliyor. Konsol renkleri adımları (camgöbeği), güncelleme bulunan satırları (macenta), başarıları (yeşil), uyarıları (sarı) ve hataları (kırmızı) işaretliyor; günlük düz UTF-8 kalıyor, böylece karşılaştırılabilirliği korunuyor.
- `Update-Components` 1/2 aşamasını bulunan güncelleme sayısı ve bileşen adlarıyla, 2/2 aşamasını planlanan bileşen güncellemelerinden kaçının başarıyla uygulandığıyla kapatıyor. `Update available` satırları ve 1/2 kapanış satırı macenta; böylece eylem gerektiren satırlar nötr plandan ayrışıyor.
- `Update-Components` artık uzun winget/pip/Pester komutları boyunca sessiz kalmak ve plan/sonuç tablolarını tek seferde dökmek yerine, her bileşenin kontrolü veya güncelleme adımı biter bitmez o bileşen için tek canlı satır yazıyor. Aynı satırları tekrarlayan kapanış plan/sonuç tabloları kaldırıldı; yalnızca `1/2 Found ...` ve `2/2 ... applied successfully` özetleri kalıyor. 2/2 aşaması yalnızca planlanmış güncellemesi olan bileşenler için sonuç satırı yazıyor, böylece güncel bileşenler iki kez basılmıyor. Tespit edilen paket adları tespit anında bir kez yazılıyor (`Show-PlanItems`); JSON raporu tam plan/sonuç verisini taşıyor.

**Düzeltildi:**
- `Update-Components` artık Python Install Manager'ın kendi winget paketi sürümünü Python çalışma zamanının hedef sürümü saymıyor. Koşan çalışma zamanı Python Install Manager tarafından yönetiliyorsa (veya winget'te izlenmiyorsa) hedef sürüm yöneticinin çevrimiçi dizininden okunuyor (`pymanager list --online`), plan gerçek sürümü gösteriyor (örneğin `3.15.2 -> 3.15.3` ve `pymanager tag 3.15-64; source: pymanager index`), 2. aşama ise çalışma zamanını `winget upgrade --id Python.PythonInstallManager` yerine `pymanager install --update <tag>` ile yükseltiyor. 9 Aralık 2026 koşusu çalışma zamanı 3.15.2'yi yönetici paketi 26.5.240.0 ile karşılaştırıp yalnızca yöneticiyi yükseltti; ardından gelen koşu, Python 3.15.3 çoktan yayımlanmışken (8 Aralık 2026) çalışma zamanını güncel bildirdi. Bir winget satırına artık yalnızca kurulu sürümü koşan çalışma zamanına eşitse güveniliyor ve bir regresyon testi yönetici paket kimliğini güncelleyicinin içinde yasaklıyor.
- `Update-Components` artık pipx'in kendisini ve yönettiği paketleri ayrı plan/sonuç satırlarında izliyor. Başlık paket listesini sayı olarak tekrarlamıyor (`1 package(s) + pipx ...`); eski her paket `ad mevcut -> en son` biçiminde bir kez yazılıyor, pipx'in kendisi ise gerçek `pipx --version` değerlerini kullanıyor. 2/2 aşaması pipx'i `pipx upgrade pipx`, her yönetilen paketi ayrı bir `pipx upgrade <ad>` çağrısıyla yükseltiyor (`pipx upgrade-all` yerine); böylece başarısız paket adıyla belirtiliyor, başarılı güncellemeler uygulanmış kalıyor. Sonuç toplayıcısı artık on üç satır.
- `Update-Components` özet satırı artık `All updates completed successfully` yerine `All operations completed successfully` diyor. Plan boşken bildirilecek güncelleme yoktu; eski ifade yanıltıcıydı. Hata satırı da benzer şekilde `Some operations failed or were skipped` oldu. Çıkış kodları ve JSON `success` alanı değişmedi.
- `WinGet-Upgrade.bat` artık winget güncelleme bulmadığında `Downloading: available winget packages...` demiyor. Adım, komuttan önce `Checking for available winget packages...` satırını basıyor; komutun yakalanan çıktısına göre gerçek sonuç bildiriliyor: winget'in eşleşme/güncelleme yok mesajlarında `No updates available`, aksi halde `Updates applied` (adım çıkış kodu sıfırdan farklıysa hata notu). İki satır da ekrana ve günlüğe yazılıyor.
- `Clear-DnsClientCache.bat` artık komut çıktısı ile çıkış kodu satırı arasında `Clear-DnsClientCache step finished.` satırını basıyor; cmdlet çıktı üretmeyen başarılı bir adım bile görünür şekilde onaylanıyor.
- `Update-Components`, planda en az bir `Update available` satırı varsa `2/2 Applying...` başlığını basıyor. Plan boşsa faz yalnızca `2/2 No component updates to apply` toplamından oluşuyor ve önündeki ek boş satır bastırılıyor.
- `Update-Components` artık her paket yöneticisi indirmesinden önce `Downloading: <bileşen>...` (camgöbeği) satırı basıyor; böylece winget/pip/npm/Pester indirip kurarken ekran sessiz kalmıyor. Ham komut sönük DEBUG satırında kalıyor. `-Check` kipinde kurulum çalışmadığı için indirme satırı hiç basılmıyor.
- `Update-Components.bat` artık `pause` öncesinde birikmiş tuşları temizlemiyor. Bu temizleme ilk tuş vuruşunu yutuyordu; çıkış isteği yalnızca bir tuştan sonra görünüyor ve çıkmak için ikinci tuş gerekiyordu. Artık istek hemen görünüyor ve tek tuşla çıkılıyor.
- Altı başlatıcının tamamı aynı çıkış kuralını izliyor: `pause` öncesinde `KeyAvailable`/`ReadKey` temizlemesi yok, böylece istek hemen görünüyor ve tek tuşla çıkılıyor. `Repair-Windows.bat` içindeki drain `goto :End` öncesinde, `Clear-DnsClientCache.bat` içindeki isteğe bağlı `pause` öncesinde, `Reset-Windows-Update.bat` ve `WinGet-Upgrade.bat` içindekiler doğrudan `pause` öncesindeydi. Paylaşılan Pester değişmezi altısını da denetliyor. `WinGet-Upgrade.bat` ayrıca iki ağ adımından önce ekrana ve günlüğe bir ilerleme satırı yazıyor (`Downloading: winget source metadata...` ve `Checking for available winget packages...`).
- `Show-PlanItems` artık plan satırında `Items` olmadığında veya bileşen bilinmediğinde boş `      - ` satırı basmıyor. PowerShell'de `@($null)` tek öğeli dizi olduğu için eski korumasız `foreach` boş bir madde çiziyordu; çalışma zamanı regresyon testi korumayı kaldırıp kusurun tespit edildiğini doğruluyor.
- `.editorconfig` artık `*.py` için `end_of_line = lf` bildiriyor; `.gitattributes` içindeki `eol=lf` ile uyuşuyordu. Eski bildirimi dikkate alan bir düzenleyici Python dosyalarına CRLF yazabilirdi. `Tools/Check-LineEndings.ps1` artık iki bildirim uyuşmadığında da başarısız oluyor (`*.{yml,yaml}` gibi süslü glob'lar dâhil); eklenen plant testi bu ihlali doğruluyor.
- Yürütme aşamasındaki betik kapsamındaki `$result` atamaları `$script:Result` dosyasını yeniden bağlıyordu (PowerShell değişken adları büyük/küçük harfe duyarsızdır). On iki satırlık sonuç toplayıcı bir çıkış koduna dönüşüyor, dolayısıyla her güncelleme çalışmasında başarı bildirilmesine karşın `* : []` basılıyordu. Bu yerel değişkenler `$commandExit`, winget sorgusu yereli ise `$wingetStatus` olarak yeniden adlandırıldı.
- `Set-Result` her güncellemeden önce toplayıcıyı doğruluyor; `Assert-ResultCollector` son toplamdan önce on iki satırlık tam yapıyı ve boş olmayan `Component`/`Status` alanlarını denetliyor. Bozulan toplayıcı artık başarı bildirmek yerine işlemi durduruyor; çalışma son toplam ve JSON raporundan önce sonlandığı için bu hata modunda `-ReportPath` dosya yazmıyor, CI sinyali `[ResultCollector]` hatası ve sıfırdan farklı çıkış kodudur.
- `Tools/Invoke-Gate.ps1` artık `lychee` aracını tüm çalışma ağacı yerine izlenen `*.md` dosyaları üzerinde çalıştırıyor; böylece git tarafından yok sayılan yerel belgeler CI'ı yansıtan yerel kapıyı düşüremiyor. `Tests/Invoke-Gate.Tests.ps1` izlenen dosya kapsamını sabitliyor.
- Sürüm doğrulama artık GitHub ön sürüm (pre-release) işaretini zorunlu tutmuyor. Brave 8 Aralık 2026'da `v1.103.19` sürümünü `prerelease: false` ile yayımladığı için 9 Aralık 2026 koşusu, Nightly sürümü, etiketi ve tam kurulum paketi doğru olmasına karşın `4` ile durdu. `draft` denetimi, etiket eşleşmesi, Nightly sürüm adı denetimi ve tam kurulum paketi denetimi korunuyor; böylece doğrulama sürümü gerçekten tanımlayan alanlara dayanıyor. Bir regresyon testi iki işaret değerinin de kabul edildiğini kanıtlıyor.
- Brave güncelleyici artık `--user-data-dir` değerini tırnak farkındalıklı komut satırı belirteçlemesiyle okuyor ve profili yalnızca ana tarayıcı sürecinin tanımlamasına izin veriyor; `--type=crashpad-handler` gibi yardımcı süreçleri yok sayıyor. Crashpad anahtarı `"--user-data-dir=C:\...\User Data"` biçiminde ilettiği ve eski desen değeri ilk boşlukta kestiği için 9 Aralık 2026 günlüğü `...\Brave-Browser-Nightly\User` yolunu bildirdi, gerçek `User Data` klasörüne karşı iki profil yedeğini de atladı ve Nightly'yi boş bir profille yeniden açacaktı. Regresyon testleri tırnaklı tam belirteç biçimini, tırnaklı değeri, tırnaksız değeri, yardımcı süreç yalıtımını ve belirsizlik duruşunu kapsıyor.
- Brave güncelleyici artık kalan Nightly süreç ağacını tek tek öldürmek yerine tarayıcı kökü önce gelecek biçimde tek bir `Stop-Process` çağrısıyla sonlandırıyor. 10 Aralık 2026 koşusu dokuz kez `A Nightly process could not be terminated: ... no process with the identifier ... was found` uyarısı bastı; çünkü bu süreçlerin her biri canlılık denetimi ile kendi öldürme çağrısı arasında zaten çıkmıştı. Çıkmış süreç artık hata sayılmıyor: ağaç `Win32_Process.ParentProcessId` üzerinden türetiliyor (Windows PowerShell 5.1 yalnızca `Process.Kill()` sunar, .NET Core'un tüm ağaç aşırı yüklemesi erişilemez), toplu çağrı hata akışını atıyor ve başarının kanıtı kapanış doğrulama döngüsü oluyor. Hâlâ ayakta olup yolu okunamayan süreç hedef sayılmaya devam ediyor, böylece güvenli taraf korunuyor; yalnızca yolu okunurken kaybolan süreç atlanıyor. Aynı koşu geri yüklenen tarayıcı durumunu iki kez bastı (`Brave Nightly is already running; no second instance was started.`); başlatma yardımcısı bu yolda artık sessiz ve durumu çağıran bir kez bildiriyor.
- Dokuz izlenen PowerShell dosyası UTF-8 bayt sırası işareti (BOM) olmadan ASCII dışı metin taşıyordu. Windows PowerShell BOM'suz bir betiği eski ANSI kod sayfasıyla çözdüğü için, ANSI sayfası UTF-8 olmayan her makinede bir dizgi ya da düzenli ifade karakter sınıfı içindeki Türkçe metin anlam değiştiriyordu; başlık büyüklüğü veya dil denetimi yanlış karakterleri karşılaştırıp yine de geçerdi. Bu dokuz dosya artık BOM taşıyor ve ASCII dışı bir betik BOM'unu kaybettiğinde `Tests/SourceEncoding.Tests.ps1` adıyla düşüyor. Denetim izlenen ağacı okur, ASCII dışı sınamasını sıralı (ordinal) tutar çünkü Türk kültüründe büyük/küçük harfe duyarsız bir aralık `I` harfini noktasız `ı` ile eşler, ve hasarlı örneğini koşu anında üretir; böylece depoda hasarlı dosya durmaz.

**Eklendi:**
- `Scripts/Get-ProjectText.ps1` — tek ürün dili sahibi: `Get-ProjectLanguage` köklenmiş `Scripts/Config.ini` dosyasını okur, `Get-ProjectText` İngilizce veya Türkçeyi seçer, `T <İngilizce> <Türkçe>` ise tüm motorların kullandığı konumsal sarmalayıcıdır. `Tests/Get-ProjectText.Tests.ps1` dosyanın yok, okunamaz, bozuk ve yorumlu hallerini, büyük/küçük harfe duyarsız `TR` değerini, son girdi kuralını ve İngilizce geri dönüşü kapsar.
- `Tests/LauncherLanguage.Tests.ps1` — her `.bat` başlatıcısı için tek ortak sözleşme: dili `Get-ProjectText.ps1` üzerinden çözer, varsayılanın İngilizce olduğunu doğrular, her `MSG_*` iletisinin bitişik bir İngilizce/Türkçe çift olarak tanımlandığını denetler ve Türkçe karakterlerin yalnızca Türkçe satırlarda görünmesini şart koşar.
- `Scripts/Brave-Internal-Nightly-Updater.bat` ve `Tools/Brave-Internal-Nightly-Updater.ps1` — var olan Brave Internal Nightly kurulumu (Windows x64) için kullanıcı tetiklemeli güncelleyici. Internal sürümü `versions.brave.com` üzerinden okur, tam `v<sürüm>` GitHub sürümünü zorunlu tutar (`draft: false`, Nightly sürüm adı), `BraveBrowserStandaloneNightlySetup.exe` paketini seçer, en az bir SHA-256 kaynağı zorunlu tutar; GitHub API digest değeri ile yayımlanan `.sha256` yan dosyası birlikte varsa ikisini karşılaştırır, kurulum paketini Brave'in yayımladığı Authenticode parmak izleriyle doğrular, açık kullanıcı onayı ister, tam etkileşimli kurulum programını `-Wait` ile çalıştırır ve sonrasında sürümü, kurulum yolunu, mimariyi, ürün kimliğini ve profil varlığını yeniden doğrular. `-Check` indirme ve kurulum yapmadan salt okunur karşılaştırma ile sürüm sorgusunu çalıştırır. Araç kendini yükseltmez, tarayıcıyı yalnızca geçerli koşu için açık onayla kapatır ve koşu başında açıksa yeniden açar, Omaha/kayıt defteri güncelleme kayıtlarını değiştirmez ve tarayıcı profiline yazmaz. 0–9 çıkış kodları ortam, iptal, ağ, sürüm, bütünlük, kurulum, kurulum sonrası, algılama ve geri alma sonuçlarını ayırır.
- `Tests/Brave-Internal-Nightly-Updater.Tests.ps1` ve `Tests/Brave-Internal-Nightly-UpdaterBat.Tests.ps1` — güncelleyici için Pester kapsamı: sürüm normalleştirme ve sayısal karşılaştırma, sürüm/varlık seçimi, resmî URL ile digest/yan dosya denetimleri, parmak izi doğrulaması, taklit edilmiş imza ve süreç algılama, profil yedeği sınırları, kurulum sonrası doğrulama ve başlatıcının günlük klasörü, bağımsız değişken iletimi ve çıkış isteği sözleşmesi. Hiçbir test paket indirmez, kurulum programını başlatmaz veya canlı Brave kurulumuna dokunmaz.
- Kaynaktan toplayıcıyı ve korumayı çıkarıp büyük/küçük harf çarpışmasını yeniden üreten ve korumanın reddini doğrulayan çalıştırılabilir Pester regresyon testi; yeni genel `$result` atamalarını yasaklayan statik test.
- `Tools/Check-LineEndings.ps1` ve `Tools/Repair-LineEndings.ps1`: yerel gate artık karışık satır sonlarını veya bildirilen `eol` özniteliğiyle uyuşmayan çalışma ağacı sonunu yakalayan `LineEndings` kontrolünü çalıştırıyor. Onarım aracı yalnızca verilen/değişen dosyalara dokunuyor, BOM ve kodlamayı koruyor. `Tests/LineEndings.Tests.ps1` geçici bir git fixture'ında iki hata sınıfını da ekleyip kontrolün düştüğünü kanıtlıyor; CI validate işleri kontrolü yansıtıyor.
- GitHub `quality.yml` artık Pester setini `windows-latest` üzerinde de çalıştırıyor; böylece `cmd` kullanan beş temizlik kipi testi Ubuntu'da atlanmak yerine CI'da gerçekten koşuyor. Linux job'u platform bağımsız kontrollerin tamamını çalıştırmaya devam ediyor.

### V0.1.1.2 — 2026-11-21

Yayın sonrası sağlamlaştırma: noktalı sürümler sayısal karşılaştırılır, GitLab bağlantı denetimi Rust aracını doğrulanmış sürümden çözümler ve iki dilli belgeler ile ayna doğrulayıcısı sapma üretmez.

**Eklenen:**
- `Tests/Update-Components.Tests.ps1` — güncelleyici kaynağından `Compare-ToolVersion` işlevini ayırıp çalıştıran ana makine aracı kapsamı.
- `Tests/Invoke-Gate.Tests.ps1` — GitLab CI eşlik testi: her geçit işi var, görüntüler ve Go araçları latest kalıyor, lychee bir Go modülü olarak geri dönmüyor.
- Çapası olmayan kontrol maddeleri için iki ayna doğrulayıcı fixture'ı (18/18 durum).

**Değişen:**
- `Tools/Update-Components.ps1` noktalı sürümleri bileşen bileşen karşılaştırır, eksik bileşenler sıfır sayılır; winget'in dört parçalı ve PowerShell'in üç parçalı sürümü böylece uyuşur (`7.7.0` ile `7.7.0.0` eşittir). Güncelleme yalnızca hedef kesin olarak daha yeniyse iddia edilir.
- `Docs/Architecture.md` iki dilde ana makine araçlarını, PowerShell 7'yi, Pester'ı, sayısal sürüm karşılaştırmasını ve `-ReportPath` seçeneğini belgeler.
- `Docs/Troubleshooting.md` her dilde on bölüme döndü.
- `.gitignore` Python bayt kodu önbelleğini (`__pycache__/`, `*.pyc`) yok sayar.

**Düzeltilen:**
- `.gitlab-ci.yml` bağlantı denetimi, koşucu mimarisi için en son lychee sürümünü çözer, yayımlanmış SHA-256'yı doğrular ve ikiliyi kurar; önceki `go install .../lychee` bir Rust aracını hiçbir zaman derleyemezdi.
- `Tools/Install-Dependencies.ps1`, `Install-Winget` içindeki winget kimlik sorgusunda `--exact` seçeneğini korur; benzer adlı bir paket hedef paketle karışmaz.
- `CHANGELOG.md` İngilizce bölümleri Türkçeleriyle tam simetrik olacak şekilde geri getirildi; tarihsel PowerShell 7.6.9 ifadesi 7.6.7 olarak düzeltildi.
- `Tools/verify_mirror.py`, çapası olmayan kontrol maddelerinin metnini artık karşılaştırmıyor; doğru bir çeviri yanlış sapma bildiremez.
- `Docs/Troubleshooting.md` Türkçe bölümleri İngilizce bloktan çıkarıldı; eksik İngilizce bölüm geri getirildi.

### V0.1.1.1 — 2026-11-21

CI ve araçlarda en güncel sürüm ilkesi: üçüncü taraf eylemler varsayılan dal referanslarıyla güncel kodu çözümler, görüntüler ve CLI araçları latest sürümleri izler, ana makine bağımlılıkları latest kurulur ve iki dilli AGENTS.md aynasını bir doğrulayıcı + fixture takımı korur.

**Eklenen:**
- `Tools/verify_mirror.py` — geliştirici tarafı ayna doğrulayıcısı: sync-sha + yapı eşleşmesi (bölümler, başlık derinlikleri, üst-düzey kurallar, fence'ler, tablolar, sıralı kontrol listesi anchor'ları), `--selftest` fixture takımı, CI için `--allow-missing`; `Tests/Verify-Mirror.Tests.ps1` kapsamı.
- `Update-Components.ps1` artık Python/pip/pipx/Node/npm yanında Pester, gitleaks, actionlint, lychee ve PowerShell 7'yi de latest'e günceller.

**Değişen:**
- Üçüncü taraf GitHub eylemleri SHA pin yerine varsayılan dalını (`@main`, depo varsayılanı `@master`) kullanır; GitLab taban görüntüleri `latest` etiketi, CLI araçları `go install @latest` kullanır; gitleaks çalışma zamanında en son sürümü çözüp sağlama toplamını doğrular.
- Ana makine bağımlılıkları (`Install-Dependencies.ps1`, bildirim, belgeler) tam sürüm yerine latest kurar/raporlar.
- Depo için `sha_pinning_required` kapatıldı; gerekçesi AGENTS.md'de yazılı.

**Düzeltilen:**
- AGENTS.md CodeQL/otomatik onay kuralları gerçeklikle uyumlu hale getirildi (GitHub varsayılan kurulumu; otomatik onay iş akışı yok); CI dosyalarındaki bayat "pinned" yorumları kaldırıldı.
- Bağımlılık tabloları ve komut belgeleri artık emekli olmuş tam sürümleri adlandırmıyor.
- Markdown başlıkları, kısaltmalar tamamen büyük harfle olacak şekilde başlık büyüklüğü kuralına uyarlandı; `Başlık ve kısaltma büyüklüğü` kuralı eklendi (kod, çapalar ve değişmez dizelere dokunulmadı).
- Yayın notu şablonundaki emekli `IPConfig-FlushDNS.bat` adı `Clear-DnsClientCache.bat` ile değiştirildi; ölü yerel kısayol kaldırıldı.

### V0.1.1.0 — 2026-11-09

**Eklenen:**
- `Update-Components.bat` / `Tools/Update-Components.ps1` — Python/pip, pipx kendi kendine ve pipx yönetimli paketleri, ve Node.js/npm global paketleri için kullanıcı kapsamı güncelleyici; `-Check` kuru çalıştırma, plan/sonuç tabloları, `-ReportPath <dosya>` JSON raporu (şema v1, `check`/`execute`, `plan`/`result`) ve `.bat` bağımsız değişken iletimi.
- `Update-Components.ps1` ve başlatıcı sözleşmesi için statik Pester kapsamı.

**Değişen:**
- `Update-Components.ps1`, `pipx --version` ile pipx kendi kendini, `pipx list --json` + `pip index versions` ile pipx yönetimli paketleri algılar; pipx kendisini `pipx upgrade pipx`, tüm pipx yönetimli paketleri `pipx upgrade-all` ile yükseltir. Bileşen `pip`/`npm`'e uygun olarak `pipx` olarak görünür.
- Önerilen ve sabitlenen PowerShell satırı 7.6.9'dur; kurulum komutu bu tam sürümü winget'ten ister.
- `Update-Components.ps1` winget algılaması hibrit yol kullanır (opsiyonel `Microsoft.WinGet.Client`, sabit genişlikli tablo ayrıştırma, `--upgrade-available`) ve Python winget ID’lerini aday/sorgu fallback’iyle çözümler; ayrıştırılamayan hedef sürümler “güncel” iddia edilmez, `Unknown` olarak raporlanır.
- `Update-Components.ps1` pip hedef sürümü önce `pip install --dry-run --ignore-installed --report` JSON’una, sonra `pip index versions` ayrıştırmasına bakar (pip 26.x’te doğrulandı); pip 26.x’te `--use-feature=fast-deps` kullanılmaz.
- `Update-Components.ps1`, `npm install --global npm@latest` ile `npm`'yi yükseltir, ardından her eski global paketi `npm install --global <pkg>@<latest>` ile (major sürümler dahil) yükseltir ve `npm outdated -g`'yi yeniden kontrol eder; `npm outdated -g --json`'yi paket adına göre anahtarlı nesne olarak ayrıştırarak kararsız/belirsiz sonuçlardan kaçınır.
- `Update-Components.ps1` konsol çıktısı yalnızca İngilizce'dir ve canlı denetleme ilerleme işaretleri içerir (`Node.js/winget` dahil).
- Ağ etkinliği politikası yalnızca `WinGet-Upgrade.bat` ve `Update-Components.bat` (`Tools/Update-Components.ps1` aracılığıyla) istisnalarını listeler; ilgili dokümanlar güncellendi.

### V0.1.0.1 — 2026-10-23

Güvenilirlik ve sağlamlaştırma sürümü: başlatıcı başına tek PowerShell motoru, kanıta dayalı Repair raporlaması, modern DNS komutu, yedi denetimli yerel geçit ve eksiksiz iki dilli belgeler.

**Eklenen:**
- `Clear-DnsClientCache.bat` — DNS önbelleğini `Clear-DnsClientCache` cmdlet'iyle temizler; `IPConfig-FlushDNS.bat` yerine geçer, yükseltme istemez ve `/nopause` destekler.
- `Bug-Report.ps1` süzgeçleri — aranabilir metin, Sistem/Uygulama anahtarları, tarih aralığı ve olay kimliği ile sağlayıcı için açılır onay kutusu listeleri; tümünü seç denetimi ve canlı etiketler içerir.
- `Tools/Invoke-Gate.ps1` — CI'nin bildirdiği yedi denetimi koşturan tek yerel geçit: Syntax, Whitespace, Mojibake, Commits, Pester, Hygiene, LinkCheck.
- `Tools/Check-Mojibake.ps1` — izlenen dosyalar, commit iletileri ve JSON yükleri için kodlama geçidi; paketlenmiş Git kancaları ve CI metin denetimleri bunu kullanır.
- `Tools/Install-Dependencies.ps1` — `-Check` doğrulamalı tek konak bağımlılık kurulum komutu.
- `Docs/` altında iki dilli kılavuzlar (genel bakış/kurulum, mimari, sorun giderme), depo politika ve sahiplik dosyaları, pull request şablonu ve yerel Git kancaları.
- GitLab CI eşi, haftalık Dependabot güncellemeleri, zamanlanmış sürüm metni denetimi ve repair, rapor, geçit, kodlama, bağımlılık ve WinGet yardımcıları için Pester paketleri.

**Değişen:**
- `.bat` başlatıcıları her koşuda tek bir PowerShell motoru çözer (`pwsh` uygulama diğer adı, PATH'teki `pwsh`, sonra Windows PowerShell 5.1) ve zaman damgası, BOM denetimi, iş yükü ve boşaltma çağrılarında onu yeniden kullanır.
- `Repair-Windows.bat` her aşama için başlangıç/bitiş zaman damgası (UTC+03:00), çıkış kodu ve geçen milisaniyeyi kaydeder; ardından dokuz satırlık özet, toplam süre ve genel durum yazar; eksik kanıt `INDETERMINATE` bildirir, `net start` kod 2 yalnızca `sc query` hizmeti çalışıyor gösterdiğinde kabul edilir ve DISM temizlik önerisi inceleme gerektirir.
- `Clear-DnsClientCache.bat`, `/nopause` bağımsız değişkenini ayrıştırmadan önce devralınan `NOPAUSE` değişkenini temizler.
- Link Check, haftalık ve pull request'lerin yanı sıra `main` üzerindeki Markdown push'larında da çalışır.
- Önerilen PowerShell sürümü 7.6.7'dir; kurulum belgeleri bağımlılık bildirimini adlandırır ve WinGet'i kullanıcı kapsamında tutar.
- Belgeler ve yönetişim artık proje katmanını, sürüm kullanımdan kaldırmayı, tam kök belge kümesini ve Türkiye saatine sabitlenmiş zaman damgalarını kapsar.

**Kaldırılan:**
- `Scripts/IPConfig-FlushDNS.bat` — yükseltme istemeyen `Clear-DnsClientCache.bat` ile değiştirildi.

**Düzeltilen:**
- PowerShell yolu `(` veya `&` içerdiğinde başlatıcı zaman damgaları artık bozulmaz.
- Yerel geçit, `actionlint` veya `lychee` eksikken atlanan denetim bildirip 0 ile çıkmak yerine başarısız olur; başlığı artık LinkCheck'in URL'leri getirdiğini belirtir.
- `Invoke-Gate.Tests.ps1`, her geçit denetimini iş akışı adımına eşler ve iş akışı dosya kümesini sabitler.
- `Repair-Windows.bat`, `SUCCESS` ve `SUCCESS (restart required)` dışındaki her genel durumda `1` ile çıkar; SFC çıktısı eklenmeden önce UTF-16LE'den çözülür ve günlükteki NUL baytları kaldırılır.
- `Bug-Report.ps1` raporları v0.1.0.0 davranışına uygun olarak yeniden UTF-8 BOM ile yazar.
- Belgelerde güvenlik duruşu, başlatıcı iddiaları, Türkçe dilbilgisi ve Windows Update / WinGet yönlendirmesi düzeltildi.
- `Update-Components.ps1`'deki `ConvertFrom-WingetTable`, winget'in ayıracı satırı tek bir çizgi olduğunda boş dizi döndürmüyor; sütun sınırları başlık satırındaki boşluklardan çıkarılıyor ve `Get-WingetPackageStatus` ham çıktının Available sürümünü regex ile çıkarmak için bir yedek ekledi, böylece Node.js ve diğer paketler `Unknown` yerine algılanıyor.

### V0.1.0.0 — 2026-09-16

İlk sürüm: kişisel Windows bakım betikleri koleksiyonu.

**Eklenen:**
- `Repair-Windows.bat` — DISM + SFC + WinSxS bakımı (ResetBase dahil).
- `Reset-Windows-Update.bat` — Windows Update bileşenlerini sıfırlama.
- `IPConfig-FlushDNS.bat` — DNS önbelleğini temizleme.
- `WinGet-Upgrade.bat` — toplu paket yükseltme.
- `Bug-Report.ps1` — tek dosyalık günlük/haftalık/aylık HTML rapor motoru (`-Period`).

**Altyapı:**
- Her betik kendi `Logs/<Ad>/` klasörünü açar, `index.txt` koşu dökümü tutar.
- Konsol ve günlük çıktısı birebir aynıdır; günlükler BOM'lu UTF-8 yazılır.
- `Logs/` içerikleri repoya girmez.

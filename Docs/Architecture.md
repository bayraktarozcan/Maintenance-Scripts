# Architecture / Mimari

> **Language / Dil:** [English](#en) · [Türkçe](#tr)

<a id="en"></a>

## English

The product of this repository is the set of scripts users run: the `Scripts/` launchers and HTML report engine with their runtime PowerShell engines and streaming helper under `Tools/` (`Scripts/Bug-Report.ps1`, `Tools/Update-Components.ps1`, `Tools/Brave-Internal-Nightly-Updater.ps1`, `Tools/Invoke-StreamedCommand.ps1`). `Tools/` also holds shared helpers and developer/CI tooling, and `Tests/` holds verification suites. Nothing here builds or bundles the product into `Scripts/`; it is shipped as-is.

### Shared Launcher Harness

Every `.bat` launcher follows the same harness, verified by
`Tests/Bug-Report.Tests.ps1`, `Tests/LauncherLanguage.Tests.ps1`, and
`Tests/Repair-Windows.Tests.ps1`, which covers the Repair-specific logging;
`Tests/Brave-Internal-Nightly-UpdaterBat.Tests.ps1` covers the Brave launcher:

1. Resolve the PowerShell engine (the `pwsh` app alias under
   `%LOCALAPPDATA%\Microsoft\WindowsApps` when it exists and starts, otherwise
   `pwsh` from `PATH`, otherwise `powershell`), then build a timestamp with it
   (`yyyyMMdd_HHmmss`).
2. Resolve `Logs/<Name>/` next to the repo; fall back to
   `%TEMP%\<Name>` when the folder cannot be created. The Brave Nightly
   launcher is the exception: it fails with an explicit error and exit `1`
   instead of writing the run anywhere else.
3. Stamp the log file with a UTF-8 BOM and append the run to
   `index.txt` (the per-folder run ledger).
4. Run each numbered step and mirror it to both console and log. The
   DISM/SFC/net launchers capture each step in a `%TEMP%` scratch file and
   `type` it afterwards. `WinGet-Upgrade.bat` runs each winget step through
   `Tools/Invoke-StreamedCommand.ps1`, which prints every line as winget
   writes it and tees the same lines to the scratch file for the log append
   and result check; winget omits its own dynamic spinner and progress bar on
   captured output, while its normal status lines stream.
   `Update-Components.bat` and `Brave-Internal-Nightly-Updater.bat` instead
   call their engine directly with `-LogPath`; the engine appends every
   rendered line to the log as it prints it, so output is live and console
   colors survive.
5. Capture the workload exit code(s) and finish with `exit /b %EXITCODE%`,
   so a caller or scheduled task can detect failure. Launchers with several
   steps exit 1 when any step returned a nonzero code. `Update-Components.bat`
   invokes the updater directly, so the captured code is the updater's own;
   the Brave launcher publishes the engine's 0–9 result unchanged.
6. Show the exit prompt with `pause` directly. `pause` already prints
   `Press any key to continue . . .` itself, so no key-drain loop
   (`KeyAvailable`/`ReadKey`) runs first. The message therefore appears
   immediately and a single press exits. Every launcher follows this rule.
   For download steps, print a visible progress line to both console and log
   before the command: `Downloading: ...` in `Update-Components` and for the
   winget source refresh, or `Checking for available winget packages...` for
   `winget upgrade --all`, because winget may take time before its first
   status line and may find nothing at all. Report the real result
   afterwards: `Update-Components` uses the phase total, `WinGet-Upgrade`
   prints `No updates available` (winget's no-match messages; the exit code
   stays `0` unless an earlier step failed), `No updates applied` (the
   command finished without an install), or `Updates applied` (captured
   output shows `Successfully installed`) from the captured output.

Each launcher keeps its own log folder bounded. At startup and at the end of
the run it calls `Tools/Invoke-LogRetention.ps1`, which moves every log beyond
the newest ten, or older than ten days, into `Old-Logs` and rebuilds
`index.txt`: the header, the active entries newest first, an `Old-Logs` line,
and the archived entries below it. A moved entry keeps its stamp and receives
its new path, and an unrecognized line is preserved, so no existing record is
lost. A log's age comes from its trailing timestamp name when present,
otherwise from its last write time, and a value ahead of the clock reads as
now. A lock file serializes concurrent runs of the same folder: a run that
cannot take the lock in time leaves the folder to its holder. The Brave engine
does the same for the log folder it creates itself on a direct run; a launcher
that passes `-LogPath` owns that folder's retention.

Language is resolved once, after the engine selection and before the log
folder is created: each launcher calls `Get-ProjectLanguage` from
`Tools/Get-ProjectText.ps1` and keeps an English/Turkish `MSG_*` pair for
every visible line. Each launcher runs `Initialize-ProjectLanguageConfig`
first on its own unredirected visible line, so a startup question is never
lost in the redirected probe; the engines dot-source the same file, call the
same initializer, and route their strings through `T`, so both surfaces share
one language source. Every user-facing script prints a short startup line with
the active language, the resolved config file, how to change it, and the
parameters it accepts; launchers that start an engine let the engine print it.
A missing language entry (no file, or no `Language` line)
is confirmed with one bilingual question when a console is attached and saved
with the answer without losing other settings; a config that exists without
`Language` is therefore still prompted for. A noninteractive session writes
nothing and keeps English. An existing file that cannot be read reports the
underlying error without prompting and keeps English; a failed write reports
its error and leaves English. The file is the single local settings store: an
entry that covers every script is written directly, a script-specific
preference carries a comment naming the script, and that comment is written in
the configured language (the Brave updater keeps its persistent Auto mode
answer in `BraveAutoMode=Yes|No`). Saving replaces the old active entry and
its preceding contiguous comment block, so repeated saves leave no duplicate
or orphaned comment. The value comes from `Scripts/Config.ini`
(`Language=TR`); a missing, unreadable, malformed, or unknown entry means
English, and an unrecognized `BraveAutoMode` value is treated as absent.
`Tests/LauncherLanguage.Tests.ps1` holds every launcher to the resolver, the
English default, the adjacent message pairs, and the rule that Turkish
characters stay inside the Turkish lines.

### Per-Script Pipelines

- `Repair-Windows.bat` (9 steps, needs admin): at startup it offers two modes:
  `1` Standard (`DISM /StartComponentCleanup`) and `2` ResetBase
  (`/StartComponentCleanup /ResetBase`). Empty, invalid, or closed input
  selects Standard; ResetBase shows an explicit warning because existing
  update packages can no longer be uninstalled. The choice, warning, and
  resulting command are written to both console and log. The nine steps are
  DISM `CheckHealth`, `ScanHealth`, ensure `wuauserv`/`bits` are started, DISM
  `RestoreHealth`, `AnalyzeComponentStore`, mode-dependent
  `StartComponentCleanup`, `sfc /scannow`, final
  `AnalyzeComponentStore`. It also records an Istanbul start/end timestamp
  (`yyyy-MM-dd HH:mm:ss.fff`, UTC+03:00), exit code, and elapsed
  milliseconds for every step, then a nine-line summary and `TOTAL`. The
  overall status is `FAILED`, `REVIEW REQUIRED`, `INDETERMINATE`,
  `SUCCESS (restart required)`, or `SUCCESS`; missing evidence is never
  treated as success. The script exits `0` only for `SUCCESS` and
  `SUCCESS (restart required)`; every other overall status exits `1`.
  `sfc` output is decoded from UTF-16LE and appended as UTF-8, so the log
  contains no NUL bytes from that stage.
  DISM `3010` means restart required; a cleanup
  recommendation from `AnalyzeComponentStore` requires review; `net
  start` `2` is accepted only when `sc query` reports state `4` (running),
  a missing service is a failure, and any other state requires review;
  SFC `1` means review.
- `Reset-Windows-Update.bat` (13 steps, needs admin): stop `wuauserv`,
  `bits`, `msiserver`, `cryptSvc`; delete `SoftwareDistribution` and
  `catroot2` contents; restart the services; `UsoClient StartScan`.
- `Clear-DnsClientCache.bat` (1 step): `Clear-DnsClientCache`. It prints `Clear-DnsClientCache step finished.` after the cmdlet output and before the exit-code line, so a step with no output is still acknowledged.
- `WinGet-Upgrade.bat` (2 steps): `winget source update`, then
  `winget upgrade --all --include-unknown --accept-source-agreements --accept-package-agreements`.
  Both commands run through `Tools/Invoke-StreamedCommand.ps1`, which prints
  each status line as winget writes it and tees the same text into a per-run
  scratch file for the log append and the result check. The launcher fails
  before any winget step when the helper file is missing, clears the scratch
  file before each call, and reads or deletes it only when it exists.
  Before step 2 it ensures blocking winget pins on the Corsair iCUE family
  (`Corsair.iCUE.5` visibly, the other plausible major Ids `.3`, `.4`, `.6`–`.9`
  suppressed; pin add is idempotent and only works for installed packages), so
  `--all` never attempts an iCUE installer. If the visible `Corsair.iCUE.5`
  pin fails, the launcher records exit code `1`, logs the failure, and skips
  the upgrade step. Each iCUE major is its own package
  Id, so one pin cannot cover the next major; the iCUE 5 installer crashed
  with exit code 3221226525 (0xC000041D) in the September and November 2026
  runs. To upgrade iCUE again, remove its pin (`winget pin remove --id
  Corsair.iCUE.<major>`) and delete the pin-ensure lines from the launcher.
  This script has network activity (delegated to `winget`).
- `Update-Components.bat` (launcher for `Tools/Update-Components.ps1`): resolves the PowerShell engine, sets up logging, forwards any arguments (including `-Check`), then calls the PS script which runs a two-phase update:
  1. **Detection phase**: checks `winget` for Python/Node.js runtime updates, `pip`/`npm` for package manager self-updates, `pip list --outdated --format=json` and `npm outdated -g --json` for global packages, `pipx --version` for pipx itself and `pipx list --json` + `pip index versions` for its managed packages. pipx and its packages are separate components; each outdated package is shown with both versions on its own line. Prints one live line per component and closes with a total.
  2. **Execution phase**: applies updates and prints one live line per planned component, then closes with a total. Runs entirely in user scope; never self-elevates. Supports `-Check` dry-run mode that shows the plan lines and total, then exits.
  Output streams live: the launcher passes `-LogPath`, the updater appends every line to the log as it prints it, and console colors mark steps (cyan), update-available rows (magenta), successes (green), warnings (yellow), and errors (red). A line wider than the console window wraps with a hanging indent that resumes under the message it continues, so a wrapped detail never reads as a new record; the log keeps that record on a single line, so no fixed width is baked into the file. Phase 1 closes with the number of updates found and their component names; phase 2 closes with how many planned component updates were applied.
  Network activity: `winget list --id`, `pip`/`npm`/`pipx` registry queries.

### Component Updater Engine

`Tools/Update-Components.ps1` implements a two-phase update pipeline with structured logging, one live line per component, and a closing total per phase. The full plan/result data remains in the collectors and the JSON report:

**Phase 1 — Detection (Plan)**:
- Python runtime: `winget list --id Python.Python.X.Y --exact` → available version
- Python inventory (read-only): `py --list` enumerates every registered interpreter; each line reports its exact version, its own pip version and (for non-default series) its outdated pip count, plus the Install Manager version with its managed runtimes and the Launcher file version. Non-default series are audited and never updated, installed or repointed, so a deliberately pinned series stays untouched and the default interpreter is never changed by the inventory. The launcher line also compares the local launcher version against winget's available `Python.Launcher` version and names a newer one when present; applying it remains WinGet-Upgrade's job
- pip self: `pip install --upgrade --dry-run --ignore-installed --report` → JSON report for target version
- pip packages: `pip list --outdated --format=json` → array of `{name, version, latest_version}`
- pipx itself: `pipx --version` → current version; `pip index versions pipx` → latest version; the install mode is read from `pipx list --json` (a venv named `pipx`) versus `pip show pipx` (a plain pip package). Its own plan/result row is separate from the packages it manages
- pipx packages: `pipx list --json` → installed packages; `pip index versions <pkg>` → latest version; each outdated package is listed as `name current -> latest` and printed on its own indented line. pipx packages live in isolated venvs and are invisible to `pip list --outdated`
- Node.js runtime: `winget list --id OpenJS.NodeJS.LTS --exact` → available version
- npm self: `npm view npm@latest version` → latest version
- npm packages: `npm outdated -g --json` → array of `{name, current, wanted, latest}`
- Host tools: `gitleaks`, `actionlint`, and `lychee` via `winget list --id <ID> --exact`; PowerShell 7 via `winget list --id Microsoft.PowerShell --exact` (latest 7.x); Pester and PSScriptAnalyzer via `Find-Module <Name>` (PSGallery latest)
- Dotted versions are compared component-wise with missing components read as zero; an update is planned only when the target is strictly newer (`7.7.0` equals `7.7.0.0`)
- Prints one live line per component as soon as its check ends (`Set-Plan`), with action, current/target versions, and details. No closing plan table repeats those lines. Detected package names are printed once, at detection time, on indented lines (`Show-PlanItems`); the JSON report still carries the full `Items` arrays.
- Closes the phase with `1/2 Found N update(s): ...`, naming every component whose action is `Update available`; the actionable component lines and the closing line are magenta.

**Phase 2 — Execution (Result)**:
- Prints `2/2 Applying...` only when the plan has at least one `Update available` row. With an empty plan the phase is just the closing total; no misleading "applying" header and no extra blank line.
- Applies updates per plan: `winget upgrade --id ... --exact --accept-source-agreements --accept-package-agreements` for runtimes, host tools, and PowerShell 7; `Update-Module Pester -Force` and `Update-Module PSScriptAnalyzer -Force` for the PSGallery modules; `pip install --upgrade <pkg>`; the manager that installed pipx upgrades pipx itself (`pipx upgrade pipx` when pipx manages itself, `pip install --upgrade pipx` when it is a plain pip package; the installed version is re-read first, so a pipx the pip packages step already upgraded is not touched twice; an undetermined install mode is a failure, never a guess) and one `pipx upgrade <name>` call per outdated managed package (never `upgrade-all`, so a failed package is named and the successful ones stay applied); `npm install --global npm@latest`; and `npm install --global <pkg>@<latest>` for outdated globals
- Tracks before/after versions per component
- Prints `Downloading: <component>...` (cyan) before each package-manager call (`Run-Command`), because child output is buffered to a string and would otherwise leave the screen silent during a long download; the raw command stays on the dim DEBUG line. `-Check` mode runs no installers and prints no download line.
- Prints a live result line only for components that had a planned update (`Set-Result`), using the same status colors as phase 1. Components that were already up to date were shown in phase 1 and are not printed again. No closing result table repeats those lines.
- Closes the phase with `2/2 X of Y component update(s) applied successfully`, counting only planned rows that ended `Updated` or `Up to date`; a partial or error row lowers the count and the line is yellow.
- Overall failure tracking; the summary reports `All operations completed successfully` on success and `Some operations failed or were skipped` otherwise. The wording is operation-based because an empty plan has no updates to report. A component whose target version could not be determined (`Unknown`) counts as a failure, so a transient lookup miss never ends with a success line. Exits 0 on full success, 1 otherwise

**Conventions**:
- UTF-8 BOM logs under `Logs/Update-Components/` with `index.txt` ledger. The launcher stamps the BOM; the updater appends plain UTF-8 without a second one, so colors stay console-only and the log stays diffable. Long lines wrap on the console only, never in the file.
- No elevation; all commands run in user scope
- `-Check` mode: runs Phase 1 only, prints the component lines and total, and exits 0 when every component was checked; an `Unknown` component makes it exit 1
- The result collector is a fixed fourteen-row shape (`$script:ResultComponentNames` is its single source of truth). `Assert-ResultCollector` checks that shape and non-empty `Component`/`Status` fields before every `Set-Result` and before the final total; a violation throws and the run exits nonzero rather than reporting a misleading total. A violation terminates before the final total and before the JSON report is written, so `-ReportPath` produces no file in that failure mode: the `[ResultCollector]` error line and the nonzero exit code are the CI signal. Command exit codes are held in `$commandExit`, never `$result`, because PowerShell variable names are case-insensitive and a script-scope `$result` would rebind `$script:Result`.
- Winget "already up to date" negative exit codes treated as success
- npm warning exit codes (1 with `npm warn` output) treated as success, except blocked install scripts. Global installs pass a scoped `--allow-scripts=<package>` for the package being installed so its lifecycle scripts run; any residual `install scripts blocked` warning still fails the row by name instead of completing silently
- A transient winget source/cache failure (`Failed to open the predefined source`, `0x80071130`) is retried once before the component is reported `Unknown`; the retry is read-only
- Native command stderr is a diagnostic, not a verdict: `Invoke-NativeCapture` relaxes `$ErrorActionPreference` to `Continue` around the child call (Windows PowerShell 5.1 raises stderr lines as terminating errors under `Stop`) and returns the merged output with `$LASTEXITCODE`; `-DiscardError` keeps stderr out of text that is parsed as JSON or compared to a header. `Run-Command` then reports every non-empty output line instead of only the first, so the log names the real cause
- `-ReportPath <file>` writes a UTF-8 JSON report (`schemaVersion` 1) with `mode`, `executionCompleted`, `host`, `plan`, `result`, `success`, and `exitCode`; `-Check -ReportPath ...` writes a check-mode report without applying changes

### Brave Internal Nightly Updater

`Scripts/Brave-Internal-Nightly-Updater.bat` launches
`Tools/Brave-Internal-Nightly-Updater.ps1`, a user-triggered updater for an
existing Brave **Internal Nightly** installation on Windows x64. It is not a
channel installer: it refuses to run when no single Nightly installation is
detected, so Nightly is never installed on a machine that does not already
have it. It creates no service, scheduled task or background loop and performs
no automatic update; a run starts only when the user runs the launcher.

1. **Detection (read-only)**: uninstall registry entries whose display name is
   a Brave Nightly brand are matched with `brave.exe` under the recorded
   install location. Stable Brave, Beta and Dev display names are rejected,
   at least one of `ProductName` or `FileDescription` must carry the Nightly
   brand, `CompanyName` must be Brave, and the executable must be x64. Brave's
   Windows file version carries the Chromium prefix (`159.1.103.9`), so the
   first component is dropped before comparing with the Brave version
   (`1.103.9`). A missing or ambiguous installation exits `8`.
2. **Version source**: the Internal version is the plain-text response from
   `https://versions.brave.com/latest/internal/nightly-windows-x64.version`;
   only a clean four-part value is accepted. A network or parse failure
   exits `3`.
3. **Comparison**: versions are compared numerically, component by component.
   An equal version finishes as up to date (`0`); an older available version
   is a refused rollback (`9`); only a newer version continues.
4. **Release lookup**: the GitHub tag request for `v<version>` must return a
   non-draft Nightly entry whose tag and name match the version,
   and exactly one uploaded `BraveBrowserStandaloneNightlySetup.exe` with a
   positive size and an HTTPS download URL under that exact official release.
   Anything else exits `4`. A silent package (any asset whose name contains
   `Silent`, for example `BraveBrowserStandaloneSilentNightlySetup.exe`) is
   rejected explicitly with exit `4`; silent setups are never downloaded or
   run because they can bypass the interactive consent, and the plan and log
   both state that only the full interactive installer is used.
   **Auto mode choice**: at the start of a real update run (outside `-Check`
   and in an interactive session) the tool resolves `BraveAutoMode` in
   `Scripts/Config.ini` so the mode line, startup announcement, and stage
   headings show the mode before the first stage. An active saved preference is
   announced before `[1/5]` with a short hint to set `BraveAutoMode=No` in
   `Scripts/Config.ini`, the mode line reads `Update (Auto mode)`, and every
   stage heading carries `(Auto mode)`; the running-browser notice reflects Auto
   mode or the close prompt accordingly. After the release lookup and before the
   download, only outside `-Check`, the consent gate uses that resolved result:
   an active `Yes` is reused without reading the preference again; `No` keeps
   the per-run question; an absent, empty, or unrecognized value gets one
   permanent bilingual offer whose answer is saved with a comment naming this
   script (a failed save logs that the answer applies to this run only). Auto mode answers every later
   consent prompt in the run with its default (Enter = Yes: installation,
   closing Nightly, and continuing without a backup) and logs each automatic
   acceptance; the full profile backup is the one exception and is always
   skipped in Auto mode, so only the critical profile files are saved.
   Declining leaves every later prompt separate; declining the permanent offer
   also skips the per-run question for that run. Auto mode cannot answer a
   Windows administrator (UAC) prompt: if the installer shows one during
   installation, the user must approve it personally. Auto mode never bypasses
   a version, hash, signature or process check, and a noninteractive session
   cancels with `2` before the preference is read or saved because consent
   cannot be obtained.
5. **Integrity**: the asset's API `digest`, when present, must be
   `sha256:<64 hex>`. When a `.sha256` sidecar is published, it must name the
   same installer and carry the same hash; at least one hash source is
   mandatory. The download is written to
   `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache`, then its size and
   SHA-256 are checked. A mismatch exits `5`.
6. **Signature**: Brave's published thumbprints are read from the main and
   alternate `brave-browser-downloads.s3.brave.com` text files (at least one
   source must yield a valid value). `Get-AuthenticodeSignature` must report
   `Valid` and the signer certificate thumbprint must be on that list. A
   missing or untrusted signature exits `5`.
7. **Install consent**: the plan is printed and the user must approve the
   installation explicitly; a decline cancels with `2` and keeps the verified
   installer cached. Unless Auto mode was enabled for the run, every consent
   prompt reads a single key: Enter or `Y`/`E` means yes, Backspace or `N`/`H`
   means no, and an unknown key shows the key hint once and keeps waiting.
   The consent introductions (close, backup, backup removal, the Auto mode
   choice and the hint) are logged `Write-Log` records, so they carry the
   timestamp prefix and the hanging indent like every other line; the prompt
   itself starts at column 0 and is pre-wrapped at word boundaries, with its
   continuation under the prompt.
8. **Browser state and backups**: when Nightly is running, a second prompt
   asks whether it may be closed for this run only. A yes lets the tool ask
   the browser root to close normally (`CloseMainWindow`) and, after a grace
   period, terminate only the remaining main browser process(es) in one batch
   so renderer and utility helpers exit with their root. When the root is
   already gone and only helpers remain (for example a crashpad handler after
   a normal close), those remaining helpers are terminated in one batch
   instead. The ids come from `Win32_Process`; the browser root is identified
   by its executable path and the absence of Chromium's `--type=` helper
   argument, and crashpad (the `--type=crashpad-handler` process or the
   `brave_crashpad_handler.exe` executable) is treated as a helper, never
   as a root. The batch
   is ordered with `Win32_Process.ParentProcessId`, because Windows PowerShell
   5.1 only exposes `Process.Kill()`; a process that already exited during
   shutdown is not reported as a failure, and any Nightly process that
   survives the bounded verification wait cancels with `2`. Other Brave
   channels are never targeted, and a no cancels with `2` without touching a
   process. Both backups run
   only after this consent and the termination, because files that a running
   browser keeps open cannot be backed up completely. After the processes
   are closed, the tool waits (bounded) for all Nightly processes to exit
   before the profile backup and the critical-file verification; a process
   that is still running cancels the run. When a profile exists,
   the user is asked whether to back it up (Auto mode skips this offer); yes
   copies the full profile
   (read-only source) file by file to
   `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup\UserData_yyyyMMdd_HHmmss`,
   retrying a transient I/O failure a bounded number of times and verifying
   every copied file by SHA-256; every 500 files a progress line reports how
   many files were processed and how many MB verified, so a long copy shows
   where it is and the log keeps a marker when the run stops partway. A file
   that still cannot be copied or
   verified is skipped, listed with its reason in
   `_Updater-SkippedFiles.txt` inside the backup, and named in the log; the
   partial backup is kept, older `UserData_*` backups are not rotated, and
   the run continues without offering to delete it. Before the offer, the
   introduction notes that a full backup reads every profile file in a short
   time, that security software monitoring program behavior may treat that
   bulk read as suspicious and show a false positive, and that the backup
   only reads the files without changing or sending them anywhere.
   Only a complete verified
   backup rotates the previous `UserData_*` backup in that folder, so the
   folder keeps only the newest full backup; when no file at all could be
   copied and verified the destination is removed and the user is asked
   whether to continue without a backup. A directory that is a reparse point
   (a junction or symbolic link) is never followed: it is listed as skipped
   with its reason, so foreign data is not copied into the backup and a link
   loop cannot run the walk away. When the run later completes with a
   complete verified backup, the tool asks whether to delete that newest full
   backup permanently. Independently of that consent,
   six critical profile files (`Bookmarks`, `Bookmarks.bak`, `Favicons`,
   `Favicons-journal`, `Preferences`, `Secure Preferences`) are copied from
   `User Data\Default` to
   `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Temp-Backup` with their
   SHA-256 recorded before the copy and checked again on the copy; a file
   that was absent before installation is recorded as absent.
9. **Install**: the tool re-checks that Nightly is closed, then runs the full
   interactive installer via `Start-Process -Wait` with no silent parameters
   and no self-elevation; the installer may raise Windows consent itself. A
   launch failure exits `6`.
10. **Post-install verification**: the executable is re-read and must report
    the target Brave version, the same install path, x64, the Nightly product
    identity and the same profile presence; otherwise the run exits `7`. A
    nonzero installer exit code is logged as a warning when the target version
    is nonetheless installed, because the version check is the proof. After the
    Omaha line the tool logs a post-install check marker before it waits for the
    browser state. The
    Brave installer starts the browser itself once it finishes, so a running
    Nightly is expected here and is never a failed update: the tool waits
    briefly for a Nightly process that is still exiting, then compares the six
    critical profile files against their recorded SHA-256, size, timestamp and
    existence even when the browser is running (the files are read with a
    shared mode and the summary names each file as unchanged, changed,
    missing, appeared or unreadable; on the console every fact carries its own
    color, a matching value in green and a differing one in red or yellow,
    while the log keeps one plain record per file). When every file is proven unchanged (or
    still absent) and no browser is running, the `Temp-Backup` folder is
    removed; while the browser runs it is kept even after a matching
    comparison, because the browser can still rewrite a file afterwards.
    Otherwise each difference is reported as a warning, with the note that a
    running browser may also have written it, and the temporary copy is kept at
    `Temp-Backup` for manual comparison — nothing in the profile is restored or
    deleted. A completed update exits `0` in both cases.
11. **Cache cleanup**: after a completed run the verified installer is no
    longer needed, so the contents of
    `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` are removed. A
    cancelled or failed run keeps the cache so a retry does not re-download.
12. **Full-backup deletion offer**: after the cache cleanup, when this run
    actually created a complete verified full backup, the tool offers to
    delete it permanently (a partial backup is never offered for deletion).
    Enter, Y or E accepts and Backspace, N or H keeps it; a console with no
    interactive session keeps the backup and never turns a finished update into
    a failure. Deletion is limited to the timestamped `UserData_*` folder this
    run created, directly inside the `Full-Backup` root: a foreign name,
    another root, a nested path or a reparse point is refused, and a refused or
    failed deletion is logged as a warning with the backup left in place.
13. **Restore**: when Nightly was running at the start of the run and was
    actually terminated, it is reopened after the operation, including after a
    failed or cancelled install, using the captured `--user-data-dir` when a
    custom profile was detected. When the installer already started the
    browser, no second instance is started and the state is reported once. A
    restart failure is logged as a warning and never turns a completed install
    into a failure.

Exit codes: `0` success/up to date, `1` environment or log, `2` cancelled,
close consent declined or browser could not be closed, `3` network/version,
`4` GitHub release, `5` integrity or signature, `6` installer launch,
`7` post-install, `8` Nightly missing or ambiguous, `9` rollback blocked.

The tool writes only to its own log, cache, temporary critical-file and
(with consent) full-backup folders.
It does not change the registry, Omaha update entries or the hosts file, never
modifies the browser profile, and closes the browser only with explicit
consent for the current run (answered per prompt, or once through Auto mode
for that run); that consent grants no standing termination authority. Logs live
under `Logs/Brave-Internal-Nightly-Updater/` with an `index.txt` ledger; the
launcher passes `-LogPath`, and the engine appends every line as it prints it.
A log folder that cannot be created fails the run instead of falling back to
`%TEMP%`. `-Check` performs steps 1–3 and the release lookup, prints the plan,
and exits without downloading, checking a signature, installing, resolving the
Auto mode preference or asking the Auto mode question.
Network activity: `versions.brave.com`, `api.github.com`, the GitHub release
download, and the two Brave thumbprint files; no token and no upload.

Known limitation: the tool installs the Internal build but does not pin Omaha
to the Internal channel, so Brave's own updater may later replace it with a
newer Public Nightly build. The tool never edits Omaha settings to prevent
that.

### Report Engine

`Scripts/Bug-Report.ps1` (`-Period Daily|Weekly|Monthly`) reads Level-2
events from the System and Application logs via `Get-WinEvent`, excluding
the `Schannel` provider and IDs 36882/36888. Pure functions
(`Format-HtmlSafe`, `Get-ReportConfig`, `Clean-OldReports`,
`New-DarkHtmlReport`) are covered by Pester. Retention per period: Daily
keeps 30 reports (1-day window), Weekly keeps 4 (7-day window), Monthly
keeps 3 (30-day window); `Clean-OldReports` prunes the `index.txt` ledger
along with the files it removes, so the index never lists a deleted report.
Output is a dark-themed, dependency-free HTML
file with client-side filters (provider, event ID, message text,
System/Application toggles). See
[Overview and Setup](Overview-And-Setup.md) for scheduling.

<a id="tr"></a>

## Türkçe

Bu deponun ürünü, kullanıcıların çalıştırdığı betikler kümesidir: `Scripts/` başlatıcıları ve HTML rapor motoru ile bunların `Tools/` altındaki çalışma zamanı PowerShell motorları ve akış yardımcısı (`Scripts/Bug-Report.ps1`, `Tools/Update-Components.ps1`, `Tools/Brave-Internal-Nightly-Updater.ps1`, `Tools/Invoke-StreamedCommand.ps1`). `Tools/` ayrıca paylaşılan yardımcıları ve geliştirici/CI araçlarını, `Tests/` ise doğrulama paketlerini barındırır. Ürün `Scripts/` içine derlenmez veya paketlenmez; olduğu gibi teslim edilir.

### Ortak Başlatıcı İskeleti

Her `.bat` başlatıcısı, `Tests/Bug-Report.Tests.ps1`, `Tests/LauncherLanguage.Tests.ps1` ve Repair'a özgü günlüklemeyi kapsayan `Tests/Repair-Windows.Tests.ps1` ile doğrulanan aynı iskeleti izler; `Tests/Brave-Internal-Nightly-UpdaterBat.Tests.ps1` Brave başlatıcısını kapsar:

1. PowerShell motorunu çöz (`%LOCALAPPDATA%\Microsoft\WindowsApps` altındaki
   `pwsh` uygulama kısayolu varsa ve başlıyorsa onu, yoksa `PATH` üzerindeki
   `pwsh`'yi, o da yoksa `powershell`'i kullan) ve zaman damgasını
   (`yyyyMMdd_HHmmss`) bununla kur.
2. Deponun yanındaki `Logs/<Ad>/` klasörünü çöz; klasör açılamazsa
   `%TEMP%\<Ad>` yedeğine düş. Brave Nightly başlatıcısı istisnadır: koşuyu
   başka bir yere yazmak yerine açık hata verip `1` ile çıkar.
3. Günlük dosyasına UTF-8 BOM damgala ve koşuyu `index.txt`
   dosyasına işle (klasör başına koşu dökümü).
4. Numaralı her adımı çalıştır ve hem ekrana hem günlüğe aynala.
   DISM/SFC/net başlatıcıları her adımı `%TEMP%` altındaki geçici
   dosyaya yazıp sonra `type` eder. `WinGet-Upgrade.bat` her winget adımını
   `Tools/Invoke-StreamedCommand.ps1` üzerinden koşar; yardımcı winget'in
   yazdığı her satırı geldiği anda ekrana basar ve aynı satırları günlük
   eklemesi ile sonuç denetimi için geçici dosyaya da yazar. Winget çıktısı
   yakalandığında kendi dinamik döndürücüsünü ve ilerleme çubuğunu atlar,
   normal durum satırları akar. `Update-Components.bat` ve
   `Brave-Internal-Nightly-Updater.bat` bunun yerine motorlarını `-LogPath`
   ile doğrudan çağırır; motor her satırı bastığı anda günlüğe de ekler,
   böylece çıktı canlı akar ve konsol renkleri korunur.
5. İş yükünün çıkış kodunu yakala ve `exit /b %EXITCODE%` ile bit; böylece
   çağıran işlem veya Zamanlayıcı başarısızlığı görebilir. Birden fazla
   adımı olan başlatıcı, herhangi bir adım sıfırdan farklı döndüğünde 1 ile
   çıkar. `Update-Components.bat` güncelleyiciyi doğrudan çağırdığı için
   yakalanan kod güncelleyicinin kendi kodudur; Brave başlatıcısı motorun
   0–9 sonucunu değiştirmeden yayımlar.
6. Çıkış isteğini doğrudan `pause` ile göster; `pause` kendiliğinden
   `Press any key to continue . . .` mesajını bastığından önce bir tuş
   temizleme (`KeyAvailable`/`ReadKey`) döngüsü çalıştırılmaz. Böylece mesaj
   hemen görünür ve tek tuşla çıkılır. Her başlatıcı bu kuralı izler.
   İndirme adımlarında komuttan önce görünür bir ilerleme satırı hem ekrana
   hem günlüğe yazılır: `Update-Components` ve winget kaynak yenilemesi için
   `Downloading: ...`, `winget upgrade --all` için ise `Checking for available
   winget packages...`; çünkü winget ilk durum satırından önce zaman alabilir
   ve güncelleme bulamayabilir. Gerçek sonuç komuttan sonra bildirilir:
   `Update-Components` faz toplamını, `WinGet-Upgrade` yakalanan çıktıya göre
   `No updates available` (winget eşleşme ve güncelleme yok mesajları;
   çıkış kodu, önceki adım başarısız olmadan `0` kalır),
   `No updates applied` (komut bitti ama kurulum yok) veya `Updates applied`
   (`Successfully installed` çıktısı gösteriyor) satırını basar.

Her başlatıcı kendi günlük klasörünü sınırlı tutar. Açılışta ve koşunun sonunda
`Tools/Invoke-LogRetention.ps1` çağrılır; bu araç en yeni on günlüğün dışında
kalanları ya da on günden eski olanları `Old-Logs` içine taşır ve `index.txt`
dosyasını yeniden kurar: başlık, en yeni önce olacak şekilde etkin kayıtlar,
`Old-Logs` satırı ve altında arşivlenmiş kayıtlar. Taşınan kayıt damgasını
korur ve yeni yolunu alır; tanınmayan bir satır olduğu gibi saklanır, böylece
hiçbir mevcut kayıt kaybolmaz. Bir günlüğün yaşı, adının sonundaki zaman
damgasından okunur; damga yoksa son yazma zamanı kullanılır ve saatten ileri
bir değer şimdi sayılır. Bir kilit dosyası aynı klasördeki eşzamanlı koşuları
sıraya koyar: kilidi süresi içinde alamayan koşu klasörü sahibine bırakır.
Brave motoru doğrudan çalıştırıldığında kendi oluşturduğu günlük klasörü için
aynısını yapar; `-LogPath` geçen başlatıcı o klasörün saklamasından sorumludur.

Dil, motor seçiminden sonra ve günlük klasörü açılmadan önce bir kez
çözülür: her başlatıcı `Tools/Get-ProjectText.ps1` içindeki
`Get-ProjectLanguage` işlevini çağırır ve görünen her satır için
İngilizce/Türkçe bir `MSG_*` çifti tutar. Her başlatıcı
`Initialize-ProjectLanguageConfig` işlevini önce kendi yönlendirilmemiş
görünür satırında çalıştırır; böylece açılış sorusu yönlendirilen probda
kaybolmaz. Motorlar aynı dosyayı dot-source eder, aynı başlatıcıyı çağırır ve
dizgilerini `T` üzerinden geçirir; böylece iki yüzey tek bir dil kaynağını
paylaşır. Her kullanıcıya dönük betik etkin dili, çözümlenen yapılandırma
dosyasını, nasıl değiştirileceğini ve kabul ettiği parametreleri kısa bir
açılış satırıyla yazar; motor başlatan başlatıcılarda bu satırı motor basar.
Eksik dil girdisi (dosya yoksa veya `Language` satırı yoksa) konsol
bağlıysa iki dilli tek bir soruyla teyit edilir ve cevap diğer ayarlar
kaybolmadan kaydedilir; bu yüzden `Language` olmadan var olan bir yapılandırma
da soru alır. Etkileşimsiz oturum hiçbir şey yazmaz ve İngilizce kalır. Var
olan bir dosya okunamıyorsa soru sormadan altındaki hatayı bildirir ve
İngilizce kalır; yazma başarısız olursa hatasını bildirir ve İngilizce kalır.
Dosya tek yerel ayar deposudur: tüm betikleri kapsayan girdi doğrudan
yazılır, betiğe özel tercih ise betiği adlandıran bir yorum taşır ve bu yorum
ayarlı dilde yazılır (Brave güncelleyici kalıcı Otomatik kip cevabını
`BraveAutoMode=Yes|No` içinde tutar). Kaydetmek eski etkin girdiyi ve ondan
hemen önceki bitişik yorum bloğunu değiştirir; böylece tekrarlanan kayıtlar
yinelenen veya sahipsiz yorum bırakmaz. Değer `Scripts/Config.ini`
dosyasından gelir (`Language=TR`); girdi yoksa, okunamıyorsa, bozuksa ya da
bilinmeyen bir değer taşıyorsa İngilizce kalır ve tanınmayan `BraveAutoMode`
değeri yok sayılır. `Tests/LauncherLanguage.Tests.ps1`, her başlatıcıyı
çözümleyiciye, İngilizce varsayılana, bitişik ileti çiftlerine ve Türkçe
karakterlerin yalnızca Türkçe satırlarda kalması kuralına bağlar.

### Betik Başına Hatlar

- `Repair-Windows.bat` (9 adım, yönetici ister): açılışta iki kiş sunar:
  `1` Standart (`DISM /StartComponentCleanup`) ve `2` ResetBase
  (`/StartComponentCleanup /ResetBase`). Boş, geçersiz veya kapalı girdi
  Standart'ı seçer; ResetBase, mevcut güncelleştirme paketleri artık
  kaldırılamayacağı için açık uyarı gösterir. Seçim, uyarı ve oluşan komut
  hem ekrana hem günlüğe yazılır. Dokuz adım şunlardır: DISM `CheckHealth`,
  `ScanHealth`, `wuauserv`/`bits` servislerinin çalıştığını sağlama, DISM
  `RestoreHealth`, `AnalyzeComponentStore`, kipe bağlı
  `StartComponentCleanup`, `sfc /scannow`, son
  `AnalyzeComponentStore`. Ayrıca her adım için İstanbul saatine göre
  başlangıç/bitiş damgası (`yyyy-MM-dd HH:mm:ss.fff`, UTC+03:00), çıkış
  kodu ve geçen milisaniyeyi, ardından dokuz satırlık özet ve `TOTAL`
  satırını yazar. Genel durum `FAILED`, `REVIEW REQUIRED`,
  `INDETERMINATE`, `SUCCESS (restart required)` veya `SUCCESS` olur;
  eksik delil asla başarı sayılmaz. Betik yalnızca `SUCCESS` ve
  `SUCCESS (restart required)` için `0`, diğer tüm genel durumlarda `1`
  ile çıkar. `sfc` çıktısı UTF-16LE'den çözülüp UTF-8 olarak eklenir;
  böylece bu aşamadan günlüğe NUL baytı sızmaz.
  DISM `3010` yeniden başlatma;
  `AnalyzeComponentStore` temizlik önerisi inceleme gerektirir;
  `net start` `2` yalnızca `sc query` durumu `4` (çalışıyor)
  bildirdiğinde kabul edilir, eksik hizmet başarısız sayılır ve diğer
  durumlar inceleme gerektirir; SFC `1` inceleme anlamına gelir.
- `Reset-Windows-Update.bat` (13 adım, yönetici ister): `wuauserv`,
  `bits`, `msiserver`, `cryptSvc` servislerini durdurma;
  `SoftwareDistribution` ve `catroot2` içeriklerini silme; servisleri
  yeniden başlatma; `UsoClient StartScan`.
- `Clear-DnsClientCache.bat` (1 adım): `Clear-DnsClientCache`. Cmdlet çıktısından sonra, çıkış kodu satırından önce `Clear-DnsClientCache step finished.` satırını basar; çıktı üretilmeyen bir adım da görünür şekilde onaylanır.
- `WinGet-Upgrade.bat` (2 adım): `winget source update`, sonra
  `winget upgrade --all --include-unknown --accept-source-agreements --accept-package-agreements`.
  Her iki komut `Tools/Invoke-StreamedCommand.ps1` üzerinden koşar; yardımcı
  her durum satırını winget yazdığı anda ekrana basar ve aynı metni günlük
  eklemesi ile sonuç denetimi için koşuya özel geçici dosyaya da yazar.
  Başlatıcı yardımcı dosyası yoksa hiçbir winget adımına girmeden düşer,
  geçici dosyayı her çağrıdan önce temizler ve yalnızca var olduğunda okur ya
  da siler.
  İkinci adımdan önce Corsair iCUE ailesi üzerinde engelleyici winget
  pinleri sağlar (`Corsair.iCUE.5` görünür biçimde, öteki olası ana sürüm
  kimlikleri `.3`, `.4`, `.6`–`.9` bastırılmış olarak; pin add yinelenebilir
  ve yalnızca kurulu paketlerde çalışır); böylece `--all` hiçbir iCUE
  kurulumcusunu denemez. Görünür `Corsair.iCUE.5` pini başarısız olursa
  başlatıcı çıkış kodunu `1` yapar, hatayı günlüğe yazar ve yükseltme adımını
  atlar. Her iCUE ana sürümü ayrı bir paket kimliğidir, tek
  pin sonraki ana sürümü kapsayamaz; iCUE 5 kurulumcusu Eylül ve Kasım 2026
  koşularında 3221226525 (0xC000041D) çıkış koduyla çökmüştür. iCUE'yi
  yeniden güncellemek için pinini kaldırın (`winget pin remove --id
  Corsair.iCUE.<ana-sürüm>`) ve başlatıcıdaki pin-sağlama satırlarını silin.
  Ağ etkinliği olan betiklerden biridir (`winget`'e delege edilir).
- `Update-Components.bat` (`Tools/Update-Components.ps1` başlatıcısı): PowerShell motorunu çözümler, günlüklemeyi kurar, bağımsız değişkenleri (`-Check` dâhil) iletir, PS betiğini çağırır. PS betiği iki aşamalı güncelleme çalıştırır:
  1. **Tespit aşaması**: Python/Node.js çalışma zamanı güncellemeleri için `winget list --id`, pip/npm için paket yöneticisi kendini-güncelleme, `pip list --outdated --format=json` ve `npm outdated -g --json` ile global paketler, pipx'in kendisi için `pipx --version`, yönettiği paketler için `pipx list --json` + `pip index versions`. pipx ve paketleri ayrı bileşenlerdir; eski her paket kendi satırında iki sürümüyle gösterilir. Her bileşen için tek canlı satır yazıp faz toplamıyla kapanır.
  2. **Yürütme aşaması**: Güncellemeleri uygular, planlanan her bileşen için tek canlı satır yazıp faz toplamıyla kapanır. Tamamen kullanıcı kapsamında koşur; asla kendini yükseltmez. `-Check` kuru çalıştırma (dry-run) modu bileşen satırlarını ve toplamı gösterip çıkar.
  Çıktı canlı akar: başlatıcı `-LogPath` iletir, güncelleyici her satırı bastığı anda günlüğe ekler; konsol renkleri adımları (camgöbeği), güncelleme bulunan satırları (macenta), başarıları (yeşil), uyarıları (sarı) ve hataları (kırmızı) işaretler. Konsol penceresinden uzun bir satır, sürdürdüğü iletinin altından devam eden askı girintisiyle sarılır, böylece sarılan ayrıntı yeni bir kayıt gibi okunmaz; günlük o kaydı tek satırda tutar, yani dosyaya sabit bir genişlik yazılmaz. 1/2 aşaması bulunan güncelleme sayısı ve bileşen adlarıyla, 2/2 aşaması planlanan bileşen güncellemelerinden kaçının uygulandığıyla kapanır.
  Ağ etkinliği: `winget list --id`, `pip`/`npm`/`pipx` kayıt sorguları.

### Bileşen Güncelleyici Motoru

`Tools/Update-Components.ps1` yapılandırılmış günlükleme, bileşen başına tek canlı satır ve faz başına kapanış toplamı ile iki aşamalı güncelleme işlem hattı uygular. Tam plan/sonuç verisi toplayıcılarda ve JSON raporunda kalır:

**Aşama 1 — Tespit (Plan)**:
- Python çalışma zamanı: `winget list --id Python.Python.X.Y --exact` → mevcut sürüm
- Python envanteri (salt okunur): `py --list` kayıtlı her yorumlayıcıyı sıralar; her satır kesin sürümünü, kendi pip sürümünü ve (varsayılan dışı seriler için) eski pip paketi sayısını bildirir; ayrıca Install Manager sürümü ile yönetilen çalışma zamanları ve Launcher dosya sürümü raporlanır. Varsayılan dışı seriler denetlenir, asla güncellenmez, kurulmaz veya yeniden işaretlenmez; böylece bilinçli sabitlenmiş seri el değmeden kalır ve varsayılan yorumlayıcı envanter tarafından hiçbir zaman değiştirilmez. Launcher satırı ayrıca yerel başlatıcı sürümünü winget'in kullanılabilir `Python.Launcher` sürümüyle karşılaştırır ve yenisi varsa adlandırır; uygulamak WinGet-Upgrade'in işi olmaya devam eder
- pip kendisi: `pip install --upgrade --dry-run --ignore-installed --report` → JSON raporu hedef sürüm için
- pip paketleri: `pip list --outdated --format=json` → `{name, version, latest_version}` dizisi
- pipx kendisi: `pipx --version` → mevcut sürüm; `pip index versions pipx` → en son sürüm; kurulum biçimi `pipx list --json` (adı `pipx` olan sanal ortam) ile `pip show pipx` (düz pip paketi) çıktılarından okunur. Kendi plan/sonuç satırı yönettiği paketlerden ayrıdır
- pipx paketleri: `pipx list --json` → yüklü paketler; `pip index versions <pkg>` → en son sürüm; eski her paket `ad mevcut -> en son` biçiminde kendi girintili satırında yazılır. pipx paketleri izole ortamda yaşadığı için `pip list --outdated`'a görünmez
- Node.js çalışma zamanı: `winget list --id OpenJS.NodeJS.LTS --exact` → mevcut sürüm
- npm kendisi: `npm view npm@latest version` → en son sürüm
- npm paketleri: `npm outdated -g --json` → `{name, current, wanted, latest}` dizisi
- Ana makine araçları: `gitleaks`, `actionlint` ve `lychee` `winget list --id <ID> --exact` ile; PowerShell 7 `winget list --id Microsoft.PowerShell --exact` ile (en son 7.x); Pester ve PSScriptAnalyzer `Find-Module <Ad>` ile (PSGallery en son)
- Noktalı sürümler bileşen bileşen karşılaştırılır; eksik bileşenler sıfır sayılır ve yalnızca hedef kesin olarak daha yeniyse güncelleme planlanır (`7.7.0` ile `7.7.0.0` eşittir)
- Her bileşenin kontrolü biter bitmez o bileşen için tek canlı satır yazı (`Set-Plan`): eylem, mevcut/hedef sürümler ve detaylar. Sonunda aynı satırları tekrarlayan plan tablosu yok. Tespit edilen paket adları yalnızca tespit anında girintili satırlarda yazılır (`Show-PlanItems`); JSON raporu tam `Items` dizilerini taşır.
- Aşamayı `1/2 Found N update(s): ...` satırıyla kapatır ve eylemi `Update available` olan her bileşeni adıyla sayar; eylem gerektiren bileşen satırları ve kapanış satırı macentadır.

**Aşama 2 — Yürütme (Sonuç)**:
- `2/2 Applying...` başlığını yalnızca planda en az bir `Update available` satırı varsa basar. Plan boşsa faz yalnızca kapanış toplamıdır; yanıltıcı "uygulanıyor" başlığı ve ek boş satır yoktur.
- Plan başına güncellemeleri uygular: çalışma zamanları, ana makine araçları ve PowerShell 7 için `winget upgrade --id ... --exact --accept-source-agreements --accept-package-agreements`; PSGallery modülleri için `Update-Module Pester -Force` ve `Update-Module PSScriptAnalyzer -Force`; `pip install --upgrade <pkg>`; pipx'in kendisini onu kuran yönetici günceller (pipx kendini yönetiyorsa `pipx upgrade pipx`, düz pip paketiyse `pip install --upgrade pipx`; önce yüklü sürüm yeniden okunur, böylece pip paketleri adımının zaten yükselttiği pipx'e ikinci kez dokunulmaz; belirlenemeyen kurulum biçimi tahmin değil hatadır) ve yönetilen her eski paket için birer `pipx upgrade <ad>` çağrısı (`upgrade-all` kullanılmaz; böylece başarısız paket adıyla belirtilir, başaranlar uygulanmış kalır); `npm install --global npm@latest`; eski kalan global paketler için `npm install --global <pkg>@<latest>`
- Bileşen başına önceki/sonraki sürümleri takip eder
- Her paket yöneticisi çağrısından önce `Downloading: <bileşen>...` (camgöbeği) satırı yazı (`Run-Command`); alt komut çıktısı bir diziye tamponlandığı için bu satır olmasa uzun indirme boyunca ekran sessiz kalır. Ham komut sönük DEBUG satırında kalır. `-Check` kipinde kurulum çalışmadığı için indirme satırı basılmaz.
- Yalnızca planlanmış güncellemesi olan bileşenler için canlı sonuç satırı yazı (`Set-Result`); 1/2'de zaten görülen güncel bileşenler tekrar basılmaz. Sonunda aynı satırları tekrarlayan sonuç tablosu yok.
- Aşamayı `2/2 X of Y component update(s) applied successfully` satırıyla kapatır; yalnızca `Updated` veya `Up to date` ile biten plan satırlarını sayar; kısmi veya hatalı satır sayıyı düşürür ve satır sarı olur.
- Genel hata takibi; özet başarıda `All operations completed successfully`, aksi halde `Some operations failed or were skipped` satırını basar. Plan boşken bildirilecek güncelleme olmadığı için ifade işlem odaklıdır. Hedef sürümü belirlenemeyen (`Unknown`) bileşen başarısızlık sayılır; böylece geçici bir sorgu kaçırması başarı satırıyla bitmez. Tam başarıda 0, aksi halde 1 ile çıkar

**Kurallar**:
- `Logs/Update-Components/` altına UTF-8 BOM'lu günlükler ve `index.txt` defteri. BOM'u başlatıcı damgalar; güncelleyici ikinci bir BOM eklemeden düz UTF-8 yazar, böylece renkler yalnızca konsolda kalır ve günlük karşılaştırılabilir olur. Uzun satırlar yalnızca konsolda sarılır, dosyada hiç sarılmaz.
- Yükseltme yok; tüm komutlar kullanıcı kapsamında koşur
- `-Check` modu: sadece Aşama 1 çalışır, bileşen satırları ve toplam gösterilir; her bileşen denetlendiyse 0, `Unknown` bileşen varsa 1 ile çıkar
- Sonuç toplayıcı sabit on dört satırlık bir yapıdır (`$script:ResultComponentNames` tek doğruluk kaynağıdır). `Assert-ResultCollector` bu yapıyı ve boş olmayan `Component`/`Status` alanlarını her `Set-Result` çağrısından önce ve son toplamdan önce denetler; ihlal durumunda hata verilir ve çalışma yanıltıcı bir toplam basmak yerine sıfırdan farklı kodla çıkar. İhlal, son toplam ve JSON raporundan önce sonlandırır; bu hata modunda `-ReportPath` dosya üretmez, CI işareti `[ResultCollector]` hata satırı ve sıfırdan farklı çıkış kodudur. Komut çıkış kodları `$commandExit` içinde tutulur, asla `$result` içinde değil; çünkü PowerShell değişken adları büyük/küçük harfe duyarsızdır ve betik kapsamındaki bir `$result`, `$script:Result` dosyasını yeniden bağlar.
- Winget "zaten güncel" negatif çıkış kodları başarı sayılır
- npm uyarı çıkış kodları (1 + `npm warn` çıktısı) başarı sayılır; engellenen kurulum betikleri hariç. Genel kurulumlar, kurulan paketin kendi yaşam döngüsü betikleri çalışsın diye o paketle sınırlı `--allow-scripts=<paket>` geçirir; kalan her `install scripts blocked` uyarısı satırı sessizce tamamlamak yerine adıyla başarısız işaretler
- Geçici winget kaynak/önbellek hatası (`Failed to open the predefined source`, `0x80071130`) bileşen `Unknown` yazılmadan önce bir kez yeniden denenir; yeniden deneme salt okunurdur
- Yerel komutun stderr çıktısı karar değil tanıdır: `Invoke-NativeCapture` alt komut çağrısı çevresinde `$ErrorActionPreference` değerini `Continue` yapar (Windows PowerShell 5.1, `Stop` altında stderr satırlarını sonlandırıcı hata yapar) ve birleşik çıktıyı `$LASTEXITCODE` ile döndürür; `-DiscardError`, JSON olarak ayrıştırılan veya başlıkla karşılaştırılan metinden stderr'i uzak tutar. `Run-Command` ardından yalnızca ilkini değil boş olmayan tüm çıktı satırlarını yazar; böylece günlük gerçek nedeni adlandırır
- `-ReportPath <dosya>` UTF-8 JSON raporu (`schemaVersion` 1) yazar: `mode`, `executionCompleted`, `host`, `plan`, `result`, `success`, `exitCode`; `-Check -ReportPath ...` değişiklik uygulamadan check modu raporu yazar

### Brave Internal Nightly Güncelleyici

`Scripts/Brave-Internal-Nightly-Updater.bat`, `Tools/Brave-Internal-Nightly-Updater.ps1`
motorunu başlatır; motor, Windows x64 üzerinde var olan bir Brave
**Internal Nightly** kurulumunu kullanıcı tetiklemesiyle günceller. Bu bir
kanal kurucusu değildir: tek bir Nightly kurulumu bulunamazsa çalışmayı
reddeder, yani Nightly olmayan bir makineye Nightly kurmaz. Hizmet,
zamanlanmış görev veya arka plan döngüsü oluşturmaz ve kendiliğinden
güncelleme yapmaz; koşu yalnızca kullanıcı başlatıcıyı çalıştırdığında
başlar.

1. **Algılama (salt okunur)**: görünen adı Brave Nightly markası olan kaldırma
   kayıt defteri girdileri, kayıtlı kurulum konumu altındaki `brave.exe` ile
   eşleştirilir. Kararlı Brave, Beta ve Dev görünen adları reddedilir;
   `ProductName` ile `FileDescription` değerlerinden en az biri Nightly
   markasını taşımalı, `CompanyName` Brave olmalı ve yürütülebilir dosya x64
   olmalıdır. Brave'in Windows dosya sürümü Chromium önekini taşır
   (`159.1.103.9`); bu yüzden Brave sürümüyle (`1.103.9`) karşılaştırmadan önce
   ilk bileşen atılır. Eksik veya belirsiz kurulum `8` ile çıkar.
2. **Sürüm kaynağı**: Internal sürüm,
   `https://versions.brave.com/latest/internal/nightly-windows-x64.version`
   adresinin düz metin cevabıdır; yalnızca temiz dört parçalı değer kabul
   edilir. Ağ veya ayrıştırma hatası `3` ile çıkar.
3. **Karşılaştırma**: sürümler bileşen bileşen dijital olarak karşılaştırılır.
   Eşit sürüm güncel olarak biter (`0`); hedef sürüm daha eskiyse geri alma
   reddedilir (`9`); yalnızca daha yeni sürüm devam eder.
4. **Sürüm bulma**: `v<sürüm>` için GitHub etiket isteği, taslak olmayan ve
   etiketi ile adı sürümle eşleşen bir Nightly kaydı ile tam
   olarak bir adet yüklenmiş, pozitif boyutlu ve indirme adresi o resmî
   sürümün altında HTTPS olan `BraveBrowserStandaloneNightlySetup.exe`
   döndürmelidir. Aksi durum `4` ile çıkar. Sessiz bir paket (adında `Silent`
   geçen herhangi bir varlık, örneğin
   `BraveBrowserStandaloneSilentNightlySetup.exe`) `4` ile açıkça reddedilir;
   etkileşimli onayı atlayabildiği için sessiz kurulumlar asla indirilmez veya
   çalıştırılmaz, plan ve günlük yalnızca tam etkileşimli paketin
   kullanıldığını yazar.
   **Otomatik kip seçimi**: gerçek bir güncelleme koşusunun başında (`-Check`
   dışında ve etkileşimli oturumda) araç, mod satırı, açılış bildirimi ve aşama
   başlıkları ilk aşamadan önce kipi gösterebilsin diye `Scripts/Config.ini`
   içindeki `BraveAutoMode` değerini çözer. Etkin kayıtlı tercih `[1/5]`
   aşamasından önce kısa bir `BraveAutoMode=No` ipucuyla birlikte bildirilir,
   mod satırı `Güncelleme (Otomatik kip)` olur ve her aşama başlığı
   `(Otomatik kip)` taşır; tarayıcı çalışıyor bildirimi duruma göre Otomatik
   kipi ya da kapatma istemini yansıtır. Sürüm bulma sorgusundan sonra ve
   indirmeden önce, yalnızca `-Check` dışında, onay kapısı bu çözülmüş sonucu
   kullanır: etkin `Yes` tercih yeniden okunmadan korunur; `No` koşu başına
   soruyu korur; değer yoksa, boşsa ya da tanınmıyorsa bu betiği adlandıran bir
   yorumla cevabı kaydedilen iki dilli tek bir kalıcı teklif alır (kayıt
   başarısız olursa günlük, cevabın yalnızca bu koşu için geçerli olduğunu
   yazar). Otomatik kip, koşudaki sonraki tüm onay istemlerini varsayılanıyla
   (Enter = Evet: kurulum, Nightly'yi kapatma ve yedeksiz devam etme) cevaplar ve
   her otomatik kabulü günlüğe yazar; tek istisna tam profil yedeğidir ve
   Otomatik kipte her zaman atlanır, böylece yalnızca mühim profil dosyaları
   kaydedilir. Reddetme sonraki her istemi ayrı tutar; kalıcı teklifin
   reddedilmesi o koşu için koşu başına soruyu da atlar. Otomatik kip bir Windows
   yönetici (UAC) istemini cevaplayamaz; kurulum programı kurulum sırasında bir
   tane gösterirse kullanıcının onayı kendisinin vermesi gerekir. Otomatik kip
   sürüm, karma, imza veya süreç denetimini asla atlamaz; etkileşimsiz oturum,
   onay alınamadığı için tercih okunmadan veya kaydedilmeden `2` ile iptal eder.
5. **Bütünlük**: varlığın API `digest` değeri varsa `sha256:<64 hex>` olmalıdır.
   Bir `.sha256` yan dosyası yayımlandıysa aynı kurulum paketini adlandırmalı
   ve aynı karmayı taşımalıdır; en az bir karma kaynağı zorunludur. İndirme
   `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache` altına yazılır, ardından
   boyut ve SHA-256 denetlenir. Uyuşmazlık `5` ile çıkar.
6. **İmza**: Brave'in yayımladığı parmak izleri ana ve yedek
   `brave-browser-downloads.s3.brave.com` metin dosyalarından okunur (en az
   bir kaynak geçerli değer vermelidir). `Get-AuthenticodeSignature` `Valid`
   bildirmeli ve imzalayan sertifikanın parmak izi listede olmalıdır. Eksik
   veya güvenilmeyen imza `5` ile çıkar.
7. **Kurulum onayı**: plan yazılır ve kullanıcı kurulumu açıkça onaylamalıdır;
   reddetmek `2` ile iptal eder ve doğrulanmış paketi önbellekte bırakır.
   Koşu için Otomatik kip etkinleştirilmediyse her onay istemi tek tuş okur:
   Enter veya `E`/`Y` evet, Backspace veya `H`/`N` hayır demektir; bilinmeyen
   tuş ipucunu bir kez gösterir ve beklemeye devam eder. Onay girişleri
   (kapatma, yedek, yedek kaldırma, Otomatik kip seçimi ve ipucu) günlük
   `Write-Log` kayıtlarıdır; bu yüzden her öteki satır gibi zaman damgası
   öneki ve askı girintisi taşırlar. İstemin kendisi sütun 0'da başlar ve
   sözcük sınırlarında önceden sarılır; devamı istemin altında sürer.
8. **Tarayıcı durumu ve yedekler**: Nightly açıksa yalnızca bu koşu için
   kapatılmasına izin verilip verilmediği ikinci bir istemle sorulur. Evet
   denirse araç önce tarayıcı kökünden pencereyi normal yolla kapatmasını
   ister (`CloseMainWindow`); bekleme süresinden sonra yalnızca kalan ana
   tarayıcı sürecini/süreçlerini tek seferde sonlandırır, böylece işleyici ve
   yardımcı süreçler kökleriyle birlikte çıkar. Kök zaten kapanmış ve yalnızca
   yardımcılar kalmışsa (örneğin normal kapatmadan sonra bir crashpad
   işleyicisi) bunun yerine kalan yardımcılar tek seferde sonlandırılır.
   Kimlikler `Win32_Process` üzerinden gelir; tarayıcı kökü çalıştırılabilir
   yolu ve Chromium'un `--type=` yardımcı bağımsız değişkeninin yokluğuyla
   tanınır, crashpad (yani `--type=crashpad-handler` süreci ya da
   `brave_crashpad_handler.exe` adına sahip süreç) asla kök değil yardımcı
   sayılır. Toplu çağrı
   `Win32_Process.ParentProcessId` ile sıralanır, çünkü Windows PowerShell 5.1
   yalnızca `Process.Kill()` sunar; kapanma sırasında zaten çıkmış bir süreç
   hata olarak bildirilmez ve sınırlı doğrulama beklemesinden sonra hâlâ
   ayakta kalan herhangi bir Nightly süreci `2` ile iptal eder. Diğer Brave
   kanalları hedef alınmaz; hayır denirse hiçbir sürece dokunulmadan `2` ile
   iptal edilir. Her iki yedek de yalnızca bu onay ve sonlandırmadan sonra
   alınır; çünkü açık tarayıcının tuttuğu dosyalar eksiksiz yedeklenemez.
   Kapatma sonrası araç, profil yedeği ve mühim dosya doğrulaması önce
   tüm Nightly süreçlerinin çıkmasını bekler (sınırlı bekleme); hâlâ
   çalışan bir süreç koşuyu iptal eder.
   Profil varsa tam yedek
   almak isteyip istemediği sorulur (Otomatik kip bu teklifi atlar); evet
   denirse profil (kaynak salt okunur)
   dosya dosya `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Full-Backup\UserData_yyyyMMdd_HHmmss`
   altına kopyalanır; geçici bir G/Ç hatası sınırlı sayıda yeniden denenir ve
   kopyalanan her dosya SHA-256 ile doğrulanır. Yine de kopyalanamayan veya
   doğrulanamayan dosya atlanır, nedeniyle yedek içindeki
   `_Updater-SkippedFiles.txt` dosyasında listelenir ve günlükte adlandırılır;
   kısmi yedek korunur, eski `UserData_*` yedekleri döndürülmez ve koşu bu
   yedeği silmeyi teklif etmeden sürer. Tekliften önce giriş metni, tam
   yedeğin tüm profil dosyalarını kısa sürede okuduğunu, program davranışını
   izleyen güvenlik yazılımının bu toplu okumayı şüpheli bulup yanlış pozitif
   gösterebileceğini ve yedeklemenin dosyaları yalnızca okuduğunu,
   değiştirmediğini ve hiçbir yere göndermediğini belirtir.
   Önceki `UserData_*` yedeğini yalnızca
   eksiksiz doğrulanmış yedek döndürür; böylece klasörde yalnızca en yeni tam
   yedek kalır. Hiçbir dosya kopyalanıp doğrulanamazsa hedef kaldırılır ve
   yedeksiz devam edilip edilmeyeceği sorulur. Yeniden ayrıştırma noktası olan
   bir dizin (junction veya sembolik bağ) asla izlenmez: nedeniyle birlikte
   atlandı olarak listelenir; böylece yabancı veri yedeğe kopyalanmaz ve bir
   bağ döngüsü yürüyüşü sürükleyip götüremez. Koşuldan sonra çalışma eksiksiz
   doğrulanmış bir tam yedekle tamamlandığında araç bu yeni tam yedeğin
   kalıcı olarak silinebileceğini sorar. Bu onaydan bağımsız olarak altı mühim profil dosyası (`Bookmarks`,
   `Bookmarks.bak`, `Favicons`, `Favicons-journal`, `Preferences`,
   `Secure Preferences`), `User Data\Default` altından
   `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Temp-Backup` klasörüne
   kopyalanır; SHA-256 değerleri kopyadan önce kaydedilir ve kopya üzerinde
   yeniden denetlenir; kurulumdan önce olmayan bir dosya yok olarak kaydedilir.
9. **Kurulum**: araç Nightly'nin kapalı olduğunu yeniden denetler, ardından tam
   etkileşimli kurulum programını `Start-Process -Wait` ile, sessiz parametre
   ve kendi kendine yükseltme olmadan çalıştırır; yükleyici gerekirse Windows
   onayını kendisi gösterir. Başlatma hatası `6` ile çıkar.
10. **Kurulum sonrası doğrulama**: yürütülebilir dosya yeniden okunur ve hedef
    Brave sürümünü, aynı kurulum yolunu, x64 mimarisini, Nightly ürün
    kimliğini ve aynı profil varlığını bildirmelidir; aksi durum `7` ile
    çıkar. Hedef sürüm yine de kuruluysa sıfırdan farklı yükleyici çıkış kodu
    uyarı olarak günlüğe yazılır, çünkü delil sürüm denetimidir. Omaha
    satırından sonra araç tarayıcı durumunu beklemeden önce kurulum sonrası
    denetim işaretini günlüğe yazar. Brave
    yükleyicisi işini bitirince tarayıcıyı kendisi başlatır; bu yüzden
    çalışan bir Nightly burada beklenen durumdur ve asla başarısız bir
    güncelleme sayılmaz: araç çıkmak üzere olan bir Nightly süreci için kısa
    süre bekler, ardından tarayıcı çalışsa bile altı mühim profil dosyasını
    kaydedilen SHA-256, boyut, zaman damgası ve varlık bilgisiyle
    karşılaştırır (dosyalar paylaşımlı kipte okunur ve özet her dosyayı
    değişmedi, değişti, yok, belirdi veya okunamadı olarak adlandırır; konsolda
    her delil kendi rengini taşır, eşleşen değer yeşil, farklı olan kırmızı
    veya sarı, günlük ise dosya başına tek düz kayıt tutar). Her dosyanın
    değişmediği (veya hâlâ olmadığı) ve tarayıcının çalışmadığı
    delillendirilirse `Temp-Backup` klasörü kaldırılır; tarayıcı çalışırken, eşleşen
    bir karşılaştırmadan sonra bile korunur, çünkü tarayıcı sonrasında bir
    dosyayı yeniden yazabilir. Aksi durumda her fark uyarı olarak, çalışan
    tarayıcının da yazmış olabileceği notuyla bildirilir ve geçici kopya elle
    karşılaştırma için `Temp-Backup` altında tutulur — profilde hiçbir şey geri
    yüklenmez veya silinmez. Tamamlanan güncelleme her iki durumda da `0` ile
    çıkar.
11. **Önbellek temizliği**: tamamlanan koşudan sonra doğrulanmış kurulum
    paketine gerek kalmaz; `%LOCALAPPDATA%\BraveInternalNightlyUpdater\Cache`
    klasörünün içeriği kaldırılır. İptal edilen veya başarısız bir koşu,
    yeniden denemenin paketi yeniden indirmemesi için önbelleği tutar.
12. **Tam yedeği silme teklifi**: önbellek temizliğinden sonra, bu koşu
    gerçekten eksiksiz doğrulanmış bir tam yedek oluşturduysa araç onu kalıcı
    olarak silmeyi teklif eder (kısmi yedek için silme teklif edilmez). Enter, E veya Y kabul eder; Backspace, H veya N yedeği tutar.
    Etkileşimli oturumu olmayan bir konsol yedeği tutar ve tamamlanmış bir
    güncellemeyi asla başarısızlığa çevirmez. Silme, yalnızca bu koşunun
    oluşturduğu ve doğrudan `Full-Backup` kökü içinde duran zaman damgalı
    `UserData_*` klasörüyle sınırlıdır: yabancı bir ad, başka bir kök, iç içe
    bir yol veya bir yeniden ayrıştırma noktası reddedilir; reddedilen veya
    başarısız silme, yedek yerinde bırakılarak uyarı olarak günlüğe yazılır.
13. **Geri yükleme**: Nightly koşunun başında açıksa ve gerçekten
    sonlandırıldıysa, başarısız veya iptal edilen kurulum dahil işlemden sonra
    yeniden açılır; özel profil algılandıysa yakalanan `--user-data-dir` yolu
    kullanılır. Tarayıcıyı yükleyici zaten başlattıysa ikinci bir örnek
    başlatılmaz ve durum bir kez bildirilir. Yeniden açma hatası uyarı olarak
    günlüğe yazılır ve tamamlanmış bir kurulumu başarısızlığa çevirmez.

Çıkış kodları: `0` başarı/güncel, `1` ortam veya günlük, `2` iptal, kapatma
onayının reddi veya tarayıcının kapatılamaması, `3` ağ/sürüm, `4` GitHub
sürümü, `5` bütünlük veya imza, `6` kurulum başlatma, `7` kurulum sonrası,
`8` Nightly eksik veya belirsiz, `9` geri alma engellendi.

Araç yalnızca kendi günlük, önbellek, geçici mühim dosya ve (onay verilirse)
tam yedek klasörlerine yazar. Kayıt defterini, Omaha güncelleme kayıtlarını
veya hosts dosyasını değiştirmez, tarayıcı profiline yazmaz ve tarayıcıyı
yalnızca geçerli koşu için açık onay alarak kapatır (her istemde ayrı ayrı ya
da o koşu için bir kez Otomatik kip onayıyla); bu onay kalıcı bir
sonlandırma yetkisi vermez.
Günlükler
`Logs/Brave-Internal-Nightly-Updater/` altında `index.txt` defteriyle tutulur;
başlatıcı `-LogPath` iletir ve motor her satırı bastığı anda ekler. Günlük
klasörü açılamazsa koşu `%TEMP%` yedeğine düşmek yerine başarısız olur.
`-Check` 1–3. adımları ve sürüm bulmayı çalıştırır, planı yazar; indirme,
imza denetimi veya kurulum yapmadan, Otomatik kip tercihini okumadan ve Otomatik
kip sorusunu sormadan çıkar.
Ağ etkinliği: `versions.brave.com`, `api.github.com`, GitHub sürüm indirmesi
ve iki Brave parmak izi dosyası; belirteç yok ve yükleme yok.

Bilinen sınırlama: araç Internal derlemeyi kurar ancak Omaha'yı Internal
kanalına sabitlemez; bu yüzden Brave'in kendi güncelleştiricisi daha sonra onu
daha yeni bir Public Nightly derlemesiyle değiştirebilir. Araç bunu önlemek
için Omaha ayarlarını asla değiştirmez.

### Rapor Motoru

`Scripts/Bug-Report.ps1` (`-Period Daily|Weekly|Monthly`), System ve
Application günlüklerindeki 2. düzey olayları `Get-WinEvent` ile okur;
`Schannel` sağlayıcısı ile 36882/36888 ID'leri dışlanır. Saf işlevler
(`Format-HtmlSafe`, `Get-ReportConfig`, `Clean-OldReports`,
`New-DarkHtmlReport`) Pester kapsamındadır. Dönem başına saklama: Daily
30 rapor (1 günlük pencere), Weekly 4 rapor (7 günlük pencere), Monthly
3 rapor (30 günlük pencere) tutar; `Clean-OldReports`, kaldırdığı dosyalarla
birlikte `index.txt` defterini de budar, böylece indeks silinmiş bir raporu
hiçbir zaman listelemaz. Çıktı, istemci yanı süzgeçli
(sağlayıcı, olay ID'si, ileti metni, System/Application düğmeleri),
bağımlılıksız, koyu temalı HTML dosyasıdır. Zamanlama için
[Genel Bakış ve Kurulum](Overview-And-Setup.md) dosyasına bakın.

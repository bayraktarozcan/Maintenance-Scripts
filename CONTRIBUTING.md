# Contributing / Katkı Rehberi

> **Language / Dil:** [English](#en) · [Türkçe](#tr)

---

<a id="en"></a>

## English

### Workflow

1. Open a topic branch from `main` (`feat/...`, `fix/...`, `docs/...`).
2. Make the change, run the [checklist](#checklist) below.
3. Open a pull request describing what changed and why.

### Checklist

- For `.ps1`: must pass parser syntax check.
- For `.bat`: must pass an end-to-end dry run on a harmless copy.
- Run `Invoke-Pester ./Tests` — all tests must pass.
- Keep the log naming rule: `<Name>_<yyyyMMdd_HHmmss>.<ext>`.
- When adding files, check `.gitignore` scope (log contents must stay out).

### Local Hooks

Run `powershell -NoProfile -File Tools/Install-Hooks.ps1` once per clone. It copies the tracked `.githooks/pre-commit` and `.githooks/pre-push` into `.git/hooks` (keeping a replaced hook as `.bak`) and removes a local `core.hooksPath` override that points at `.githooks`, so a global ggshield wrapper chains the local hook first and `ggshield secret scan ...` second. The pre-commit hook fails closed: without gitleaks it refuses the commit instead of skipping the scan. `-Check` verifies the installed hooks byte-for-byte without changing anything.

### Commit Message

English, imperative mood, [Conventional Commits](https://www.conventionalcommits.org/) type prefix, short subject + bullet body. Every commit must have both a subject line and bullet details, no empty commits. Types: `feat:` (feature), `fix:` (bug fix), `docs:` (docs only), `style:` (formatting), `refactor:` (no behavior change), `perf:` (performance), `test:` (tests), `build:` (build/deps), `ci:` (CI), `chore:` (maintenance), `revert:` (revert):

```text
feat: add dry-run mode to cleanup script

- Simulate every step with zero system changes
- Mark log name and content as dry-run
```

### Conduct and Security

[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) applies. Report security findings via [SECURITY.md](SECURITY.md), never via public issues.

---

<a id="tr"></a>

## Türkçe

### İş Akışı

1. `main` dalından konu dalı açın (`feat/...`, `fix/...`, `docs/...`).
2. Değişikliği yapın, [aşağıdaki](#test-listesi) testleri koşun.
3. Pull request açın; neyin neden değiştiğini yazın.

### Test Listesi

- `.ps1` için: sözdizimi ayrıştırması hatasız olmalı.
- `.bat` için: zararsız bir kopyada uçtan uca kuru koşu yapılmalı.
- `Invoke-Pester ./Tests` koşulmalı — tüm testler geçmeli.
- Log adlandırma kuralı korunmalı: `<Ad>_<yyyyMMdd_HHmmss>.<uzantı>`.
- Yeni dosya ekleniyorsa `.gitignore` kapsamı kontrol edilmeli (günlük içerikleri repoya girmemeli).

### Yerel Kancalar

Her klonda bir kez `powershell -NoProfile -File Tools/Install-Hooks.ps1` çalıştırın. İzlenen `.githooks/pre-commit` ve `.githooks/pre-push` dosyalarını `.git/hooks` içine kopyalar (değiştirilen kanca `.bak` olarak saklanır) ve `.githooks` klasörünü gösteren yerel bir `core.hooksPath` geçersizleştirmesini kaldırır; böylece global ggshield sarmalayıcısı yerel kancayı önce, `ggshield secret scan ...` komutunu ikinci çalıştırır. Ön-commit kancası güvenli kapanışlıdır: gitleaks yoksa taramayı atlayıp geçmek yerine commit'i reddeder. `-Check`, kurulu kancaları hiçbir şeyi değiştirmeden bayt bayt doğrular.

### Commit Mesajı

İngilizce, emir kipi, [Conventional Commits](https://www.conventionalcommits.org/) tür öneki, kısa başlık + madde açıklamalar. Her committe başlık ve madde açıklama zorunludur, boş commit olmaz. Türler: `feat:` (özellik), `fix:` (hata düzeltme), `docs:` (yalnızca belge), `style:` (biçim), `refactor:` (davranışsız değişiklik), `perf:` (performans), `test:` (test), `build:` (derleme/bağımlılık), `ci:` (CI), `chore:` (bakım), `revert:` (geri alma):

```text
feat: add dry-run mode to cleanup script

- Simulate every step with zero system changes
- Mark log name and content as dry-run
```

### Davranış ve Güvenlik

[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) geçerlidir. Güvenlik bulguları herkese açık issue ile değil, [SECURITY.md](SECURITY.md) yolundan bildirilir.

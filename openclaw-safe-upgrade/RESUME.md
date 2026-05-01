# RESUME — openclaw-safe-upgrade

**Version:** 3.0.0 (2026-05-01)
**Previous version:** v2.0.0 (`git show v2.0.0:openclaw-safe-upgrade/SKILL.md`)

---

## What v3 Changed

### 1. Full cross-platform parity (Linux + macOS)

v2 was Linux-first with macOS as a fallback. v3 treats both as peer first-class platforms. Every service-manager call dispatches on `uname -s`:

| Operation | Linux | Darwin |
|-----------|-------|--------|
| Is running? | `systemctl --user is-active` | `launchctl print` + grep `state = running` |
| Start | `systemctl --user start` | `launchctl bootstrap` from plist |
| Stop | `systemctl --user stop` | `launchctl bootout` |
| Drop-in | `~/.config/systemd/user/openclaw-gateway.service.d/` | `~/Library/LaunchAgents/ai.openclaw.gateway.plist` |

Cross-platform shell helpers: `stat_size`, `stat_mtime`, `sed_inplace`, `with_timeout`.

### 2. Six enhancements (all from v2 RESUME.md wishlist)

| # | Enhancement | Flag | Notes |
|---|-------------|------|-------|
| 1 | Dry-run | `--dry-run` | Preview without mutation; state routes to `.upgrade-state.dryrun` |
| 2 | Target version | `--target-version VERSION` | Validated against `npm view openclaw versions` |
| 3 | Channel selector | `--channel {stable,beta,dev}` | Maps to npm dist-tags `latest`/`beta`/`next` |
| 4 | Backup retention | `--retain-days N` | Default 7; always keeps most recent backup |
| 5 | Health threshold | `--min-health-pass N` | Default 4; gates COMPLETE on doctor ✓ count |
| 6 | Non-interactive | `--non-interactive` | Skips all prompts; auto-accepts rollback |

### 3. Changelog window

`show_changelog_window()` slices OpenClaw's `CHANGELOG.md` between version headings using `awk`. No "BREAKING CHANGE" regex scraping — the upstream file doesn't use that marker. The operator sees the diff and confirms (or `--non-interactive` auto-proceeds).

### 4. macOS-specific workarounds

- **Issue openclaw#40659** — `gateway install` writes bare `node` in plist ProgramArguments. `fix_plist_node_path_darwin()` rewrites to absolute `$(command -v node)` path.
- **Issue openclaw#26044** — `launchctl bootout` unregisters the service. `do_start` Darwin branch always re-bootstraps from plist before `openclaw gateway start`.
- **Issue openclaw#43035** — Homebrew Node doesn't need sudo. `get_sudo_prefix()` recognizes `/opt/homebrew` (Apple Silicon) and `/usr/local/Cellar` (Intel).

---

## State Machine (unchanged from v2)

```
IDLE → PRE_CHECK → BACKUP → STOPPED → UPGRADED → REGEN → STARTED → VERIFY → COMPLETE
```

`BACKUP` is the rollback point. Any failure after BACKUP triggers automatic rollback.

---

## Design Rationale (carried forward from v2)

### Why checkpoint file?
`~/.openclaw/.upgrade-state` with format `STATE|TIMESTAMP|BACKUP_FILE|PREVIOUS_VERSION` lets a failed run be resumed or rolled back without the operator memorizing where it stopped.

### Why color coding?
- 🟢 GREEN = success/proceed
- 🟡 YELLOW = warning/optional (doctor warnings, missing auth profiles)
- 🔴 RED = failure/must-rollback

Doctor warnings are YELLOW, not RED. Don't conflate them.

### Why not `pgrep -f openclaw`?
Matches `ssh user@host openclaw ...` subprocesses and gives false-positive "running" status. Always use service-manager primary check; `ps aux | grep "[o]penclaw/dist/index.js"` is defense-in-depth only.

### Why `eval` was removed from `do_upgrade`?
v2 used `eval "${sudo_prefix} npm install -g openclaw@latest"` which is injection-prone if `sudo_prefix` ever contains spaces. v3 builds an array: `install_args=()` then `run_cmd "${install_args[@]}"`.

---

## Common Pitfalls

1. **Don't use `pgrep -f openclaw`** — catches SSH subprocesses
2. **Don't skip backup verification** — empty backups break rollback
3. **Don't treat doctor warnings as failures** — they're YELLOW states
4. **Don't forget sudo for system Node on Linux** — EACCES error
5. **Don't chain stop+start on macOS** — `bootout` unregisters; re-bootstrap from plist
6. **Don't use `sed -i 's/x/y/' f` portably** — fails on BSD/macOS; use `sed_inplace`
7. **Don't grep CHANGELOG for "BREAKING"** — OpenClaw doesn't use that marker

---

## CLI Surface (v3)

```
openclaw-upgrade [options]

Options:
  --status                   Show current state and exit
  --resume                   Resume from .upgrade-state checkpoint
  --rollback                 Force rollback to last BACKUP
  --dry-run                  Preview actions without executing
  --non-interactive          Skip all prompts (auto-yes for rollback)
  --target-version VERSION   Upgrade to specific version (validated against npm)
  --channel {stable,beta,dev} Use npm dist-tag (default: stable)
  --retain-days N            Prune backups older than N days (default: 7)
  --min-health-pass N        Min doctor checks required to pass VERIFY (default: 4)
```

---

## Files

| File | Purpose |
|------|---------|
| `SKILL.md` | Main skill (canonical path) |
| `SKILL.spec.md` | Test specification (25 test cases TC1–TC25) |
| `RESUME.md` | This file — design rationale and pitfalls |

---

## Verification

```bash
./scripts/smoke-test-skill.sh openclaw-safe-upgrade/SKILL.md
# Expect: PASS 34+, WARN 0, FAIL 0, Pass Rate 100%

awk '/^```bash$/{p=1; next} /^```$/{p=0} p' openclaw-safe-upgrade/SKILL.md \
    | bash -n /dev/stdin && echo "syntax OK"
```

---

## Future Ideas (deferred)

- Backup encryption — needs key-management design; defer to v4
- Resume-from-checkpoint UX improvements — `show_status` is sufficient for now
- Plugin channel recovery — separate runbook, separate plan

---

*This resume captures session learnings for efficient future development. Update as skill evolves.*

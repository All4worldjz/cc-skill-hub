# OpenClaw Safe Upgrade Skill - Test Specification (TDD)

> **Version:** 3.0.0 (2026-05-01) — for v2 spec, see `git show v2.0.0:openclaw-safe-upgrade/SKILL.spec.md`

## State Machine Model

State names use **short canonical form** (matches `SKILL.md` and `~/.openclaw/.upgrade-state`).

### States

| State | Description | Safe to Resume From? |
|-------|-------------|---------------------|
| `IDLE` | Initial state, no upgrade started | Yes |
| `PRE_CHECK` | Pre-upgrade checks passed | Yes |
| `BACKUP` | Backup verified and stored | Yes (rollback point) |
| `STOPPED` | Gateway service stopped | Yes |
| `UPGRADED` | OpenClaw package upgraded | No (must rollback if fail) |
| `REGEN` | Service unit regenerated | No (must rollback if fail) |
| `STARTED` | Gateway started | No (must rollback if fail) |
| `VERIFY` | All health checks passed | Yes (almost complete) |
| `COMPLETE` | Upgrade complete | - |
| `FAILED` | Upgrade failed at checkpoint | Resume → rollback |

### State Transitions

```
IDLE → PRE_CHECK         [do_pre_check()]
PRE_CHECK → BACKUP       [do_backup()]
BACKUP → STOPPED         [do_stop()]
STOPPED → UPGRADED       [do_upgrade()]
UPGRADED → REGEN         [do_regen()]
REGEN → STARTED          [do_start()]
STARTED → VERIFY         [do_verify()]
VERIFY → COMPLETE        [do_complete()]

ANY_STATE → FAILED       [on_error()]
FAILED → IDLE            [do_rollback()]
```

### Checkpoint Storage

File: `~/.openclaw/.upgrade-state` (or `~/.openclaw/.upgrade-state.dryrun` for `--dry-run`)
Format: `STATE|TIMESTAMP|BACKUP_FILE|PREVIOUS_VERSION`

## Platform Coverage

Both **Linux** and **macOS** are first-class. Every state's "do" function must dispatch on `${OS}` (set by `detect_os()` from `uname -s`).

| Operation | Linux | Darwin |
|-----------|-------|--------|
| Service running? | `systemctl --user is-active openclaw-gateway` | `launchctl print "gui/$(id -u)/ai.openclaw.gateway"` + grep `state = running` |
| Start service | `systemctl --user start openclaw-gateway` | `launchctl bootstrap "gui/$(id -u)" "${HOME}/Library/LaunchAgents/ai.openclaw.gateway.plist"` |
| Stop service | `systemctl --user stop openclaw-gateway` | `launchctl bootout "gui/$(id -u)/ai.openclaw.gateway"` |
| Drop-in path | `~/.config/systemd/user/openclaw-gateway.service.d/` | `~/Library/LaunchAgents/ai.openclaw.gateway.plist` (single file) |
| stat size | `stat -c%s` | `stat -f%z` |
| sed in-place | `sed -i 's/x/y/' f` | `sed -i '' 's/x/y/' f` |

## Test Cases

### Original Cases (TC1–TC16)

### TC1: Pre-check - Node Version Too Old
**Input:** Node version < 22.14.0
**Expected:** State → FAILED, error message with Node upgrade guidance
**Rollback:** None needed (no changes made)

### TC2: Pre-check - Gateway Not Healthy
**Input:** `openclaw gateway health` returns error
**Expected:** State → FAILED, error message with health check guidance
**Rollback:** None needed

### TC3: Pre-check - Pass
**Input:** All pre-checks pass
**Expected:** State → PRE_CHECK, checkpoint stored
**Rollback:** N/A

### TC4: Backup Creation - Success
**Input:** Valid backup directory, sufficient disk space
**Expected:** State → BACKUP, backup file path stored
**Rollback:** Delete backup file if needed

### TC5: Backup Creation - Fail (Disk Full)
**Input:** Insufficient disk space
**Expected:** State → FAILED, error message
**Rollback:** Cleanup partial backup

### TC6: Service Stop - Success
**Input:** Gateway running, stop command succeeds
**Expected:** State → STOPPED, no orphan processes
**Rollback:** None (service already stopped)

### TC7: Service Stop - Fail (Process Orphaned)
**Input:** Stop command succeeds but process remains
**Expected:** Force kill, verify stopped, State → STOPPED
**Rollback:** N/A

### TC8: Package Upgrade - Success
**Input:** npm/pnpm/brew available, valid package
**Expected:** State → UPGRADED, new version verified
**Rollback:** Must restore from backup

### TC9: Package Upgrade - Fail (Network Error)
**Input:** npm install fails with network error
**Expected:** State → FAILED, rollback to BACKUP
**Rollback:** Restore backup, reinstall previous version

### TC10: Service Regenerate - Success
**Input:** Gateway install succeeds
**Expected:** State → REGEN, service unit updated
**Rollback:** Restore backup

### TC11: Service Start - Fail (Port Conflict)
**Input:** Port occupied by another process
**Expected:** State → FAILED, rollback triggered
**Rollback:** Full rollback from BACKUP

### TC12: Health Verification - Fail
**Input:** Health check returns error after start
**Expected:** State → FAILED, rollback triggered
**Rollback:** Full rollback from BACKUP

### TC13: Health Verification - Pass
**Input:** All health checks pass
**Expected:** State → VERIFY
**Rollback:** Can rollback if user requests

### TC14: Full Upgrade - Complete
**Input:** All steps pass sequentially
**Expected:** State → COMPLETE, cleanup checkpoint file
**Rollback:** Backup retained per `--retain-days` (default 7)

### TC15: Resume from FAILED State
**Input:** `.upgrade-state` shows FAILED with backup path
**Expected:** Execute rollback, State → IDLE
**Rollback:** Use stored backup path

### TC16: Resume from BACKUP State
**Input:** `.upgrade-state` shows BACKUP, upgrade interrupted
**Expected:** Continue from STOPPED or rollback based on user choice
**Rollback:** User choice

### v3 New Cases (TC17–TC25)

### TC17: Dry-run Mode
**Input:** `--dry-run` flag set
**Expected:** Each "do" function prints intended action; no destructive commands run; checkpoint written to `.upgrade-state.dryrun` not `.upgrade-state`
**Rollback:** N/A — nothing was changed

### TC18: Non-interactive Mode
**Input:** `--non-interactive` flag set
**Expected:** All `[y/N]` prompts skipped (default-no for safety); rollback prompt auto-accepts; changelog window prints to log without confirmation
**Rollback:** Auto-accepts on failure

### TC19: Target Version - Invalid
**Input:** `--target-version 99.99.99` where version doesn't exist on npm
**Expected:** State → FAILED before BACKUP; error references `npm view openclaw versions`
**Rollback:** None needed

### TC20: Changelog Window Display
**Input:** Current version 2026.4.10, target 2026.4.30
**Expected:** Slice of `CHANGELOG.md` between `## 2026.4.10` and `## 2026.4.30` printed; in interactive mode, `Proceed? [y/N]` prompt; in `--non-interactive`, proceed automatically
**Rollback:** N/A

### TC21: Backup Retention
**Input:** `~/.openclaw/backups/` has 5 files of varying age, `--retain-days 7`, oldest is 30 days
**Expected:** After COMPLETE, files older than 7 days deleted **except** the most recent of those (last-known-good guarantee); newest backup always retained
**Rollback:** N/A

### TC22: macOS Service Manager Dispatch
**Input:** `uname -s` returns `Darwin`
**Expected:** `do_stop` calls `launchctl bootout`; `do_start` calls `launchctl bootstrap`; no `systemctl` invocations occur
**Rollback:** N/A

### TC23: macOS launchd Plist Preserved
**Input:** macOS upgrade flow with existing customizations to `~/Library/LaunchAgents/ai.openclaw.gateway.plist` (e.g., custom `EnvironmentVariables`)
**Expected:** Backup includes plist; after `do_regen`, customizations preserved (or restored from backup if `gateway install` clobbers)
**Rollback:** Restore plist from backup

### TC24: Cross-Platform Stat/Tar Wrappers
**Input:** Run `stat_size` and `stat_mtime` helpers on both Linux and Darwin
**Expected:** Both return numeric output; `tar -czf` round-trips identically; `sed_inplace` modifies file without leaving `.bak` artifact on either OS
**Rollback:** N/A

### TC25: Homebrew Sudo Detection
**Input:** macOS with Node from Homebrew (`npm config get prefix` returns `/opt/homebrew` or `/usr/local`)
**Expected:** `SUDO_NPM=""` (no sudo required); `npm install -g openclaw@latest` runs without sudo and succeeds
**Rollback:** N/A

## Error Handling Matrix

| Failure Point | Action | Rollback Level |
|---------------|--------|----------------|
| PRE_CHECK | Report error, no rollback | None |
| BACKUP | Cleanup partial backup | None |
| STOPPED | Retry stop, force kill | None |
| UPGRADED | Restore config, reinstall old | BACKUP |
| REGEN | Restore service unit | BACKUP |
| STARTED | Stop, restore, restart old | BACKUP |
| VERIFY (`--min-health-pass` fail) | Stop, restore, restart old | BACKUP |

## Implementation Requirements

1. **Checkpoint File:** Must write state after each successful transition
2. **Atomic Backup:** Backup must be complete before proceeding
3. **Rollback Script:** Single function (`do_rollback`) handles all rollback scenarios
4. **Timeout Handling:** Each step has max timeout (default: 60s for commands, 5min for health). Use `timeout` on Linux, `gtimeout` on Darwin if available, skip otherwise.
5. **User Prompts:** Ask for confirmation at critical points; `--non-interactive` skips all prompts
6. **Logging:** All actions logged to `~/.openclaw/upgrade.log`
7. **Platform Detection:** `detect_os()` must run before any service-manager call; abort on unsupported OS
8. **Channel Selection:** `--channel {stable,beta,dev}` maps to npm dist-tags (`latest`, `beta`, `next`); validated via `npm view openclaw dist-tags`

## CLI Surface (v3)

```
openclaw-safe-upgrade [options]

Options:
  --dry-run                  Preview actions without executing
  --non-interactive          Skip all prompts (auto-yes for rollback)
  --target-version VERSION   Upgrade to specific version (validated against npm)
  --channel {stable,beta,dev} Use npm dist-tag (default: stable → @latest)
  --retain-days N            Prune backups older than N days (default: 7)
  --min-health-pass N        Min doctor checks required to pass VERIFY (default: 4)
  --resume                   Resume from .upgrade-state checkpoint
  --rollback                 Force rollback to last BACKUP
  --status                   Show current state and exit
```

## Quality Metrics

| Metric | Target |
|--------|--------|
| Pre-check coverage | 100% of requirements |
| Rollback reliability | Tested for each failure point |
| State transitions | All 9 valid paths tested |
| Error messages | Actionable, no generic errors |
| Documentation clarity | Non-expert can follow |
| Platform parity | Linux + macOS both tested for TC1–TC25 |
| Smoke test pass rate | ≥ 95% (target 100%) |

# RESUME — openclaw-safe-upgrade v3 Handoff

**Last updated:** 2026-05-01
**Current version on `main`:** v3 scaffold (header bumped to v3.0.0, but body is still mostly v2 logic)
**Frozen baseline:** `git tag v2.0.0` (last fully-implemented version)
**Target:** v3.0.0 with full Linux + macOS parity and 6 enhancements

---

## TL;DR for the next LLM expert

You are picking up a partially-implemented v3 release. The **spec is fully written** (`SKILL.spec.md` describes all 25 test cases including v3's TC17–TC25). The **implementation is not** — `SKILL.md` has the v3 header, the cross-platform sudo detection, and the platform-coverage table, but every state function (`do_stop`, `do_start`, `do_regen`, `do_verify`, `is_gateway_running`) still uses Linux-only `systemctl` calls. Your job is to land **commits 3 through 9** described in §4 below, then tag `v3.0.0` and push.

This file replaces the v2-era RESUME.md. The old design rationale (state-machine architecture, traffic-light coloring, why we don't use `pgrep -f`) is preserved in §6 — read it before editing because it explains *why* certain patterns exist.

---

## 1. Hard constraints (do not violate)

These come from explicit user direction earlier in the project; ignoring them will cause rework.

- **macOS and Linux are both first-class.** Not "Linux-first with macOS fallback." When you write a service-manager call, dispatch on `${OS}` set by `detect_os()` from `uname -s` — no "try systemctl, hope it works" patterns. Tar/stat/sed/find flags must be portable across GNU coreutils and BSD/macOS variants. "Tested on" claims must cover both before they're made. (See user feedback memory file at `/root/.claude/projects/-root-workshop-gitrepo-cc-skill-hub/memory/feedback_platform_support.md`.)
- **State names are short canonical form.** `PRE_CHECK`, `BACKUP`, `STOPPED`, `UPGRADED`, `REGEN`, `STARTED`, `VERIFY`, `COMPLETE`, `FAILED`, `IDLE`. The long forms (`PRE_CHECK_PASS`, `BACKUP_CREATED`, `SERVICE_STOPPED`) were a v2 spec drift and have been removed from `SKILL.spec.md` as of commit `6008859`.
- **Don't use `pgrep -f openclaw`.** It catches SSH subprocesses and gives false-positive "running" status. Use the service manager (`systemctl --user is-active` on Linux, `launchctl print "gui/$(id -u)/ai.openclaw.gateway"` grep'd for `state = running` on Darwin). The current `SKILL.md` line ~145 still has a residual `ps aux | grep` fallback path that's acceptable as a defense-in-depth check, but the *primary* check must go through the service manager.
- **Smoke test must stay at 100%.** Run after every commit: `./scripts/smoke-test-skill.sh openclaw-safe-upgrade/SKILL.md`. Target: 34+ PASS, 0 WARN, 0 FAIL.
- **Skill file is `SKILL.md`, single canonical path.** Do not create `SKILL-v3.md`. v2 is preserved via `git tag v2.0.0`; v3 replaces v2 in-place.

---

## 2. Current repo state (as of this handoff)

```
git log --oneline:
  af7eac6  feat(upgrade): v3 scaffold — header bump, platform table, sudo detection
  12c364b  docs: add CLAUDE.md to orient future Claude Code sessions
  eea465f  fix(smoke-test): make Test 5 actually gate on grep output
  6008859  spec(upgrade): reconcile state names + add v3 test cases TC17-TC25
  1fdb125  Initial commit: OpenClaw skill hub with state machine upgrade skill

git tag:
  v2.0.0   ← frozen v2 baseline (recover with `git show v2.0.0:openclaw-safe-upgrade/SKILL.md`)
```

**What's done:**
- ✅ `SKILL.spec.md` rewritten with short state names + TC17–TC25
- ✅ `SKILL.md` header marks v3.0.0 + new description string
- ✅ Cross-platform sudo detection (Homebrew aware)
- ✅ Platform coverage table in dependencies section
- ✅ Smoke test bug fixed (Test 5 was always-WARN due to pipeline-exit-status trap)
- ✅ `CLAUDE.md` orients future sessions
- ✅ `v2.0.0` tag protects rollback path

**What's not done (your job):** the actual cross-platform script logic. Every `do_*` function still calls `systemctl --user` directly. None of the 6 enhancements (`--dry-run`, `--target-version`, `--channel`, retention, `--min-health-pass`, `--non-interactive` w/ confirmation prompts) are implemented. No changelog window helper exists.

---

## 3. The v3 plan in full

The complete v3 plan is at `/root/.claude/plans/openclaw-safe-upgrade-v3.md`. Read it. It contains:

- §2 Platform abstraction layer — full dispatch table + macOS gotcha refs
- §3 Six enhancements — exact CLI surface + behavior
- §4 Changelog-window approach (replaces the speculative "BREAKING CHANGE detection" idea)
- §5 Spec/implementation reconciliation (already done ✅)
- §6 9-commit sequencing (commits 1-2 done, 3-9 remain)
- §7 Out of scope (backup encryption deferred to v4)

**Do not deviate from §3 without surfacing the change to the user first.** The CLI surface in `SKILL.spec.md` §"CLI Surface (v3)" is the contract.

---

## 4. Remaining commits (your roadmap)

Each commit must (a) leave smoke test at 100%, (b) keep Linux + Darwin paths both correct, (c) be reviewable in isolation.

### Commit 3: service-manager dispatch (systemd + launchd)

**Files:** `SKILL.md` only.

Add `detect_os()` at the top of the bash script section (right after the constants block):
```bash
detect_os() {
    case "$(uname -s)" in
        Linux)  OS=linux ;;
        Darwin) OS=darwin ;;
        *) state_log "🔴 RED" "Unsupported OS: $(uname -s)"; exit 1 ;;
    esac
}
```
Call `detect_os` once at script start (before any other function).

Then add cross-platform helpers:
```bash
stat_size() {
    case "${OS}" in
        linux)  stat -c%s "$1" ;;
        darwin) stat -f%z "$1" ;;
    esac
}
stat_mtime() {
    case "${OS}" in
        linux)  stat -c%Y "$1" ;;
        darwin) stat -f%m "$1" ;;
    esac
}
sed_inplace() {
    # $1 = sed expr, $2 = file
    case "${OS}" in
        linux)  sed -i "$1" "$2" ;;
        darwin) sed -i '' "$1" "$2" ;;
    esac
}
with_timeout() {
    # $1 = seconds, rest = command
    local secs="$1"; shift
    if command -v timeout &>/dev/null; then timeout "${secs}" "$@"
    elif command -v gtimeout &>/dev/null; then gtimeout "${secs}" "$@"
    else "$@"
    fi
}
```

Rewrite `is_gateway_running()` with branches:
```bash
is_gateway_running() {
    case "${OS}" in
        linux)
            systemctl --user is-active openclaw-gateway 2>/dev/null | grep -q "^active$" && return 0
            ;;
        darwin)
            launchctl print "gui/$(id -u)/ai.openclaw.gateway" 2>/dev/null | grep -q "state = running" && return 0
            ;;
    esac
    # Defense-in-depth: full-path process match (NOT pgrep -f openclaw — catches SSH)
    ps aux | grep -q "[o]penclaw/dist/index.js gateway" && return 0
    return 1
}
```

Rewrite `do_stop()` (replace lines ~287-317) and `do_start()` (replace lines ~375-389) with `case "${OS}"` branches. Linux branch keeps existing systemctl logic; Darwin branch uses `launchctl bootout "gui/$(id -u)/ai.openclaw.gateway"` to stop and `launchctl bootstrap "gui/$(id -u)" "${HOME}/Library/LaunchAgents/ai.openclaw.gateway.plist"` to start. Note: on macOS, `bootout` *unregisters* the service from launchd (issue openclaw#26044) — so `do_start` Darwin must always re-bootstrap from the plist, not assume the service is loaded.

In `do_regen()`, the drop-in preservation check (currently `~/.config/systemd/user/openclaw-gateway.service.d`) only applies on Linux. On Darwin, verify `~/Library/LaunchAgents/ai.openclaw.gateway.plist` exists post-install.

Run smoke test. Should still be 34+/100%.

### Commit 4: macOS plist node path + launchctl bootstrap fixes

**Files:** `SKILL.md` only.

Add helper:
```bash
fix_plist_node_path_darwin() {
    # Workaround issue openclaw#40659: gateway install may write bare `node`
    # in the plist's ProgramArguments instead of an absolute path, causing
    # launchctl to fail to spawn under non-shell environments.
    [ "${OS}" = "darwin" ] || return 0
    local plist="${HOME}/Library/LaunchAgents/ai.openclaw.gateway.plist"
    [ -f "${plist}" ] || return 0
    local node_path
    node_path=$(command -v node) || return 0
    # Only rewrite if bare 'node' appears as a ProgramArguments entry
    if grep -q '<string>node</string>' "${plist}"; then
        state_log "🟡 YELLOW" "REGEN: Rewriting bare 'node' in plist to ${node_path}"
        sed_inplace "s|<string>node</string>|<string>${node_path}</string>|" "${plist}"
    fi
}
```
Call from `do_regen()` on the Darwin branch *after* `openclaw gateway install --force`.

### Commit 5: `--dry-run`

**Files:** `SKILL.md` only.

Top of script: `DRY_RUN="${DRY_RUN:-0}"`. CLI parser sets `DRY_RUN=1` when `--dry-run` is passed.

Wrap destructive commands:
```bash
run_cmd() {
    if [ "${DRY_RUN}" = "1" ]; then
        log "[dry-run] would run: $*"
    else
        "$@"
    fi
}
```
Use `run_cmd npm install -g openclaw@latest` etc. State writes go to `${STATE_FILE}.dryrun` when `DRY_RUN=1` to avoid clobbering real state. `do_backup` in dry-run does `tar -tzf` listing instead of creating a real archive.

### Commit 6: `--target-version` + `--channel`

**Files:** `SKILL.md` only.

```bash
TARGET_VERSION="${TARGET_VERSION:-}"   # set by --target-version
CHANNEL="${CHANNEL:-stable}"           # set by --channel; one of stable|beta|dev

resolve_npm_target() {
    case "${CHANNEL}" in
        stable) echo "${TARGET_VERSION:-latest}" ;;
        beta)   echo "${TARGET_VERSION:-beta}" ;;
        dev)    echo "${TARGET_VERSION:-next}" ;;
        *) state_log "🔴 RED" "Unknown channel: ${CHANNEL}"; return 1 ;;
    esac
}

validate_target() {
    [ -n "${TARGET_VERSION}" ] || return 0
    npm view openclaw versions --json 2>/dev/null | grep -q "\"${TARGET_VERSION}\"" || {
        state_log "🔴 RED" "Target version ${TARGET_VERSION} not found on npm"
        return 1
    }
}
```
`do_pre_check` calls `validate_target`. `do_upgrade` uses `npm install -g openclaw@$(resolve_npm_target)`.

### Commit 7: changelog-window display + interactive confirmation

**Files:** `SKILL.md` only.

```bash
NON_INTERACTIVE="${NON_INTERACTIVE:-0}"   # set by --non-interactive

show_changelog_window() {
    local from_ver="$1" to_ver="$2"
    local changelog="${OPENCLAW_DIR}/CHANGELOG.md"
    if [ ! -f "${changelog}" ]; then
        curl -fsSL https://raw.githubusercontent.com/openclaw/openclaw/main/CHANGELOG.md \
            -o "${changelog}" 2>/dev/null || return 0
    fi
    awk -v from="## ${from_ver}" -v to="## ${to_ver}" '
        $0 ~ from { found=1 }
        found && $0 ~ to && $0 != from { exit }
        found { print }
    ' "${changelog}"
}

confirm() {
    local prompt="$1"
    [ "${NON_INTERACTIVE}" = "1" ] && return 0
    read -r -p "${prompt} [y/N] " ans
    [[ "${ans}" =~ ^[Yy]$ ]]
}
```

Hook into `do_pre_check` after `validate_target` succeeds:
```bash
local cur_ver=$(openclaw --version 2>/dev/null | head -1 | sed 's/^v//')
local tgt_ver=$(resolve_npm_target)
[ "${tgt_ver}" = "latest" ] && tgt_ver=$(npm view openclaw version 2>/dev/null)
log "Changes from ${cur_ver} to ${tgt_ver}:"
show_changelog_window "${cur_ver}" "${tgt_ver}"
confirm "Proceed with upgrade?" || { state_log "🟡 YELLOW" "User declined"; return 1; }
```

OpenClaw's `CHANGELOG.md` uses `## VERSION` headings with `### Changes` and `### Fixes` subsections — there are NO breaking-change markers in the file format, so don't grep for "BREAKING". Just show the slice.

### Commit 8: `--min-health-pass` + retention + `--non-interactive` rollback gate

**Files:** `SKILL.md` only.

```bash
MIN_HEALTH_PASS="${MIN_HEALTH_PASS:-4}"
RETAIN_DAYS="${RETAIN_DAYS:-7}"
```

In `do_verify`, gate on doctor pass count:
```bash
local doctor_passes
doctor_passes=$(openclaw doctor --non-interactive 2>&1 | grep -c '✓')
if [ "${doctor_passes}" -lt "${MIN_HEALTH_PASS}" ]; then
    state_log "🔴 RED" "VERIFY: only ${doctor_passes}/${MIN_HEALTH_PASS} doctor checks passed"
    return 1
fi
```

In `do_complete`, prune old backups but always keep newest:
```bash
prune_backups() {
    local newest
    newest=$(ls -t "${OPENCLAW_DIR}"/openclaw-backup-*.tar.gz 2>/dev/null | head -1)
    find "${OPENCLAW_DIR}" -maxdepth 1 -name 'openclaw-backup-*.tar.gz' \
        -mtime "+${RETAIN_DAYS}" ! -path "${newest}" -delete 2>/dev/null || true
}
```

In `do_rollback`, gate the user-confirmation on `NON_INTERACTIVE`:
```bash
confirm "About to rollback to ${prev}. Continue?" || { state_log "🟡 YELLOW" "Rollback cancelled"; return 1; }
```

### Commit 9: docs (RESUME.md, README.md, version bumps)

**Files:** `RESUME.md` (this file — rewrite to reflect *completed* v3, not handoff state), `README.md` (update skill description if needed), `SKILL.md` (final version-string sanity check).

After this commit:
```bash
./scripts/smoke-test-skill.sh openclaw-safe-upgrade/SKILL.md   # expect 100%
git tag -a v3.0.0 -m "v3: full Linux + macOS parity, dry-run, target-version, channels, retention, health threshold"
git push origin main --tags
```

---

## 5. Verification recipe (run after each commit)

```bash
cd /root/workshop/gitrepo/cc-skill-hub
./scripts/smoke-test-skill.sh openclaw-safe-upgrade/SKILL.md
# Expect: PASS 34+, WARN 0, FAIL 0, Pass Rate 100%

# Sanity check on the other two skills (should not regress)
./scripts/smoke-test-skill.sh openclaw-plugin-channel-recovery/SKILL.md
./scripts/smoke-test-skill.sh backup-openclaw/SKILL.md

# Bash syntax check on the embedded script (extract and shellcheck it)
awk '/^```bash$/{p=1; next} /^```$/{p=0} p' openclaw-safe-upgrade/SKILL.md \
    | bash -n /dev/stdin && echo "syntax OK"
```

After **all 9 commits**, the user will pull on their MacBook (`git pull && git checkout v3.0.0`) and run the skill end-to-end on macOS. macOS hardware testing is **the user's responsibility**, not yours — you can't validate launchd behavior in this Linux environment.

---

## 6. v2-era design rationale (preserved — read before editing)

These were the load-bearing decisions from v2; they still apply.

### State machine architecture
Linear scripts can't recover from mid-flight failure. The 10-state machine (`IDLE → PRE_CHECK → BACKUP → STOPPED → UPGRADED → REGEN → STARTED → VERIFY → COMPLETE`, plus `FAILED`) gives every step a checkpoint. **`BACKUP` is the rollback point** — any failure after BACKUP triggers automatic rollback to BACKUP.

### Color coding (🟢 / 🟡 / 🔴)
Doctor warnings (NODE_COMPILE_CACHE, SecretRef unavailable, stale agent dirs) are 🟡 YELLOW — the upgrade can proceed. Only 🔴 RED states block. Don't conflate warnings with critical failures.

### Sudo detection for `npm install -g`
System Node (`/usr` or `/usr/local`) requires sudo for global install (EACCES otherwise). User-level installs (nvm, fnm) and Homebrew (`/opt/homebrew`, `/usr/local/Cellar`) do **not**. v3 cross-platform sudo detection is already in `SKILL.md` (commit `af7eac6`).

### Process detection — the SSH gotcha
`pgrep -f openclaw` matches `ssh user@host openclaw ...` invocations and gives false-positive "running" status. **Always** use the service manager (`systemctl --user is-active` / `launchctl print`) as the primary check. The `ps aux | grep "[o]penclaw/dist/index.js"` fallback uses a full-path match with the bracket trick to avoid matching the grep itself.

### Timeout handling
`openclaw doctor` can take 3+ minutes. Use `timeout` (Linux) / `gtimeout` (macOS coreutils) where available. The `with_timeout()` helper introduced in commit 3 handles the dispatch.

### TDD discipline
Test cases in `SKILL.spec.md` are the contract. TC17–TC25 cover all v3 features. Implementation is "done" when every test case has a corresponding code path in `SKILL.md`.

---

## 7. Common pitfalls

1. **Don't use `pgrep -f openclaw`** — catches SSH subprocesses (covered above)
2. **Don't skip backup verification** — empty backups break rollback. Check size > 100KB and `tar -tzf | wc -l > 1`.
3. **Don't treat doctor warnings as failures** — they're 🟡 YELLOW. Only fail if `< MIN_HEALTH_PASS` checks marked ✓.
4. **Don't forget sudo for system Node on Linux** — EACCES error otherwise. (Cross-platform sudo detection already done.)
5. **Don't chain stop+start** — on macOS, `bootout` unregisters the service. Re-bootstrap from plist.
6. **Don't use `sed -i 's/x/y/' f` portably** — fails on BSD/macOS. Use `sed_inplace` helper.
7. **Don't grep CHANGELOG for "BREAKING"** — OpenClaw doesn't use that marker. Show the version-window slice and let the operator decide.

---

## 8. Pointers

| What | Where |
|------|-------|
| Full v3 plan | `/root/.claude/plans/openclaw-safe-upgrade-v3.md` |
| Test spec (the contract) | `openclaw-safe-upgrade/SKILL.spec.md` |
| Smoke test (canonical validator) | `scripts/smoke-test-skill.sh` |
| User platform-support feedback | `/root/.claude/projects/-root-workshop-gitrepo-cc-skill-hub/memory/feedback_platform_support.md` |
| Project orientation | `CLAUDE.md` (repo root) |
| OpenClaw CHANGELOG | https://github.com/openclaw/openclaw/blob/main/CHANGELOG.md |
| GitHub issue refs (v3 macOS workarounds) | openclaw#26044, openclaw#40659, openclaw#43035, openclaw#46012 |
| v2 baseline (recovery) | `git show v2.0.0:openclaw-safe-upgrade/SKILL.md` |

---

*This handoff doc replaces the v2-era RESUME.md. Update it after each commit so the next session always sees current state. When v3 ships, rewrite this file from the perspective of "v3 is done, here's what we learned" — strip the roadmap and keep only §6 design rationale + §7 pitfalls.*

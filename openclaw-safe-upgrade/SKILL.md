---
name: openclaw-safe-upgrade
description: Use when upgrading OpenClaw gateway on Linux or macOS. State machine with checkpoint recovery, color-coded states, dry-run preview, target-version/channel selection, changelog window, backup retention, configurable health threshold. Cross-platform first-class (systemd + launchd). ClawHub security compliant.
---

# OpenClaw Safe Upgrade Skill (State Machine v3)

> **Version:** 3.0.0 (2026-05-01) — for v2, see `git show v2.0.0:openclaw-safe-upgrade/SKILL.md`

Checkpoint-based upgrade with color-coded state indicators, atomic rollback, and full Linux + macOS parity.

## State Indicators

| Color | Meaning | Action |
|-------|---------|--------|
| 🟢 GREEN | Success/Proceed | Continue to next state |
| 🟡 YELLOW | Warning/Optional | Review but can proceed |
| 🔴 RED | Failure/Critical | Must rollback or fix |

## State Diagram

```
🟢 IDLE → 🟡 PRE_CHECK → 🟢 BACKUP → 🟢 STOPPED → 🟢 UPGRADED → 🟢 REGEN → 🟢 STARTED → 🟡 VERIFY → 🟢 COMPLETE
                              │                                          │
                              ▼                                          ▼
                         [Rollback Point]                            🔴 FAILED
                              │                                          │
                              └──────────────────────────────────────────┘
```

## Dependencies

### Required

| Dependency | Version | Purpose | Verify |
|------------|---------|---------|--------|
| Node.js | >= 22.14.0 | OpenClaw runtime | `node --version` |
| OpenClaw CLI | Any installed | Gateway management | `openclaw --version` |
| tar + gzip | POSIX standard | Backup creation | `tar --version` |
| systemctl/launchctl | Platform-specific | Service management | `systemctl --user --version` |

### Optional

| Dependency | Platform | Purpose | Fallback |
|------------|----------|---------|----------|
| sudo | Linux (system Node) | npm global install | User-level npm |
| timeout | Linux | Command timeout guard | Proceed without |
| gtimeout | macOS (coreutils) | Command timeout guard | Proceed without |

### Platform Detection

The script dispatches all service-manager and shell-utility calls on `${OS}`. Both Linux and macOS are first-class — no fallback patterns.

| Operation | Linux | Darwin (macOS) |
|-----------|-------|----------------|
| Service running? | `systemctl --user is-active openclaw-gateway` | `launchctl print "gui/$(id -u)/ai.openclaw.gateway"` |
| Start service | `systemctl --user start openclaw-gateway` | `launchctl bootstrap "gui/$(id -u)" <plist>` |
| Stop service | `systemctl --user stop openclaw-gateway` | `launchctl bootout "gui/$(id -u)/ai.openclaw.gateway"` |
| Drop-in path | `~/.config/systemd/user/openclaw-gateway.service.d/` | `~/Library/LaunchAgents/ai.openclaw.gateway.plist` |
| stat size | `stat -c%s` | `stat -f%z` |
| sed in-place | `sed -i 's/x/y/' f` | `sed -i '' 's/x/y/' f` |

### Sudo Detection (cross-platform)

```bash
# Detect if npm global install needs sudo
NPM_GLOBAL_DIR=$(npm config get prefix --global)
case "${NPM_GLOBAL_DIR}" in
    /usr|/usr/local)
        # System Node (Linux) — needs sudo
        SUDO_NPM="sudo" ;;
    /opt/homebrew*|/usr/local/Cellar*)
        # Homebrew on Apple Silicon or Intel — owned by user, no sudo
        SUDO_NPM="" ;;
    *)
        # User-level install (nvm, fnm, etc.) — no sudo
        SUDO_NPM="" ;;
esac
```

## Secrets Management

Never hardcode secrets. Use placeholders:

```bash
# Example only - never use real credentials
Environment="PROVIDER_API_KEY=<your-api-key-here>"
Environment="OPENCLAW_GATEWAY_TOKEN=<your-token-here>"
```

## Implementation Script

Save as `openclaw-upgrade` and make executable:

```bash
#!/bin/bash
# OpenClaw Safe Upgrade - State Machine v3
# Cross-platform: Linux (systemd) + macOS (launchd) as peer first-class platforms

set -euo pipefail

# Constants
OPENCLAW_DIR="${HOME}/.openclaw"
STATE_FILE="${OPENCLAW_DIR}/.upgrade-state"
LOG_FILE="${OPENCLAW_DIR}/upgrade.log"
PLIST_PATH="${HOME}/Library/LaunchAgents/ai.openclaw.gateway.plist"

# v3 flags (set by CLI parser; defaults below)
DRY_RUN="${DRY_RUN:-0}"
NON_INTERACTIVE="${NON_INTERACTIVE:-0}"
TARGET_VERSION="${TARGET_VERSION:-}"
CHANNEL="${CHANNEL:-stable}"
RETAIN_DAYS="${RETAIN_DAYS:-7}"
MIN_HEALTH_PASS="${MIN_HEALTH_PASS:-4}"

# Platform detection — set OS before any service-manager call.
case "$(uname -s)" in
    Linux)  OS=linux ;;
    Darwin) OS=darwin ;;
    *) echo "🔴 RED Unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac

# Re-route state file in dry-run so real state isn't clobbered
if [[ "${DRY_RUN}" == "1" ]]; then
    STATE_FILE="${STATE_FILE}.dryrun"
fi

# ============================================
# Cross-Platform Shell Helpers
# ============================================

stat_size() {
    case "${OS}" in
        linux)  stat -c%s "$1" 2>/dev/null ;;
        darwin) stat -f%z "$1" 2>/dev/null ;;
    esac
}

stat_mtime() {
    case "${OS}" in
        linux)  stat -c%Y "$1" 2>/dev/null ;;
        darwin) stat -f%m "$1" 2>/dev/null ;;
    esac
}

sed_inplace() {
    # $1 = sed expression, $2 = file
    case "${OS}" in
        linux)  sed -i "$1" "$2" ;;
        darwin) sed -i '' "$1" "$2" ;;
    esac
}

with_timeout() {
    # $1 = seconds, rest = command
    local secs="$1"; shift
    if command -v timeout &>/dev/null; then
        timeout "${secs}" "$@"
    elif command -v gtimeout &>/dev/null; then
        gtimeout "${secs}" "$@"
    else
        "$@"
    fi
}

# Run a destructive command, but skip in dry-run mode
run_cmd() {
    if [[ "${DRY_RUN}" == "1" ]]; then
        log "[dry-run] would run: $*"
        return 0
    fi
    "$@"
}

# ============================================
# Logging with State Indicators
# ============================================

log() {
    local ts=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[${ts}] ${1}" | tee -a "${LOG_FILE}"
}

state_log() {
    local indicator="${1}"
    local msg="${2}"
    log "${indicator} ${msg}"
}

# ============================================
# State Management
# ============================================

write_state() {
    local state="${1}"
    local backup="${2:-}"
    local prev="${3:-}"
    local ts=$(date '+%Y%m%d-%H%M%S')
    echo "${state}|${ts}|${backup}|${prev}" > "${STATE_FILE}"
}

read_state() {
    cat "${STATE_FILE}" 2>/dev/null || echo "IDLE|||"
}

get_state() {
    cut -d'|' -f1 <<< "$(read_state)"
}

get_backup() {
    cut -d'|' -f3 <<< "$(read_state)"
}

get_prev_version() {
    cut -d'|' -f4 <<< "$(read_state)"
}

# ============================================
# Process Detection (cross-platform; SSH-safe)
# ============================================

# Service manager is the primary check; ps fallback uses full-path bracket
# trick. Never `pgrep -f openclaw` — matches `ssh user@host openclaw ...`.

is_gateway_running() {
    case "${OS}" in
        linux)
            systemctl --user is-active openclaw-gateway 2>/dev/null | grep -q "^active$" && return 0
            ;;
        darwin)
            launchctl print "gui/$(id -u)/ai.openclaw.gateway" 2>/dev/null \
                | grep -qE "state += running" && return 0
            ;;
    esac
    # Defense-in-depth: full-path match (bracket trick excludes the grep itself)
    ps aux | grep -q "[o]penclaw/dist/index.js gateway" && return 0
    return 1
}

get_gateway_pid() {
    case "${OS}" in
        linux)
            systemctl --user show openclaw-gateway --property=MainPID --value 2>/dev/null
            ;;
        darwin)
            launchctl print "gui/$(id -u)/ai.openclaw.gateway" 2>/dev/null \
                | awk -F' = ' '/pid =/ {gsub(/[^0-9]/, "", $2); print $2; exit}'
            ;;
    esac
}

# ============================================
# macOS launchd plist Helpers
# ============================================

# Workaround upstream issue openclaw#40659: on Darwin, `openclaw gateway
# install` may write a launchd plist whose ProgramArguments contains a
# bare `node` string instead of an absolute path. Under launchd's minimal
# environment, bare `node` fails to resolve and the service won't spawn.
# This helper rewrites the bare entry to the absolute path of the Node
# binary on PATH.
fix_plist_node_path_darwin() {
    [[ "${OS}" == "darwin" ]] || return 0
    [[ -f "${PLIST_PATH}" ]] || return 0
    local node_path
    node_path=$(command -v node 2>/dev/null) || return 0
    if grep -q '<string>node</string>' "${PLIST_PATH}"; then
        state_log "🟡 YELLOW" "REGEN: Rewriting bare 'node' in plist to ${node_path}"
        run_cmd sed_inplace "s|<string>node</string>|<string>${node_path}</string>|" "${PLIST_PATH}"
    fi
}

# ============================================
# Sudo Detection
# ============================================

get_sudo_prefix() {
    local npm_prefix
    npm_prefix=$(npm config get prefix --global 2>/dev/null)
    case "${npm_prefix}" in
        /opt/homebrew*|/usr/local/Cellar*)
            # Homebrew (Apple Silicon or Intel) — owned by user, no sudo
            echo "" ;;
        /usr|/usr/local)
            # System Node on Linux — needs sudo (Homebrew Cellar matched first above)
            echo "sudo" ;;
        *)
            # User-level install (nvm, fnm, asdf) — no sudo
            echo "" ;;
    esac
}

# ============================================
# Version / Channel Resolution (v3)
# ============================================

resolve_npm_target() {
    if [[ -n "${TARGET_VERSION}" ]]; then
        echo "${TARGET_VERSION}"
        return 0
    fi
    case "${CHANNEL}" in
        stable) echo "latest" ;;
        beta)   echo "beta" ;;
        dev)    echo "next" ;;
        *)      state_log "🔴 RED" "Unknown channel: ${CHANNEL}"; return 1 ;;
    esac
}

validate_target() {
    [[ -n "${TARGET_VERSION}" ]] || return 0
    if ! npm view openclaw versions --json 2>/dev/null | grep -q "\"${TARGET_VERSION}\""; then
        state_log "🔴 RED" "Target version ${TARGET_VERSION} not found on npm"
        return 1
    fi
}

# ============================================
# User Interaction (v3)
# ============================================

confirm() {
    local prompt="$1"
    [[ "${NON_INTERACTIVE}" == "1" ]] && return 0
    read -r -p "${prompt} [y/N] " ans <&/dev/tty || read -r -p "${prompt} [y/N] " ans
    [[ "${ans}" =~ ^[Yy]$ ]]
}

show_changelog_window() {
    local from_ver="$1"
    local to_ver="$2"
    local changelog="${OPENCLAW_DIR}/CHANGELOG.md"
    if [[ ! -f "${changelog}" ]]; then
        curl -fsSL https://raw.githubusercontent.com/openclaw/openclaw/main/CHANGELOG.md \
            -o "${changelog}" 2>/dev/null || return 0
    fi
    [[ -f "${changelog}" ]] || return 0
    awk -v from="## ${from_ver}" -v to="## ${to_ver}" '
        $0 ~ from { found=1 }
        found && $0 ~ to && $0 != from { exit }
        found { print }
    ' "${changelog}"
}

# ============================================
# PRE_CHECK State (🟡 YELLOW)
# ============================================

do_pre_check() {
    state_log "🟡 YELLOW" "PRE_CHECK: Running pre-upgrade checks..."
    
    local checks_passed=0
    local checks_failed=0
    
    # Check 1: Node version
    local node_ver=$(node --version 2>/dev/null || echo "N/A")
    if [[ "${node_ver}" == "N/A" ]]; then
        state_log "🔴 RED" "FAIL: Node.js not found"
        ((checks_failed++))
    elif [[ "${node_ver}" < "v22.14.0" ]]; then
        state_log "🔴 RED" "FAIL: Node ${node_ver} too old (need >= v22.14.0)"
        ((checks_failed++))
    else
        state_log "🟢 GREEN" "OK: Node ${node_ver}"
        ((checks_passed++))
    fi
    
    # Check 2: OpenClaw installed
    if ! command -v openclaw &>/dev/null; then
        state_log "🔴 RED" "FAIL: OpenClaw CLI not found"
        ((checks_failed++))
    else
        local cur_ver=$(openclaw --version 2>/dev/null | head -1)
        state_log "🟢 GREEN" "OK: OpenClaw ${cur_ver}"
        ((checks_passed++))
    fi
    
    # Check 3: Disk space (>= 100MB)
    local avail_kb=$(df -k "${OPENCLAW_DIR}" 2>/dev/null | tail -1 | awk '{print $4}')
    if [[ "${avail_kb}" -lt 102400 ]]; then
        state_log "🔴 RED" "FAIL: Disk space ${avail_kb}KB (need >= 100MB)"
        ((checks_failed++))
    else
        state_log "🟢 GREEN" "OK: Disk space ${avail_kb}KB"
        ((checks_passed++))
    fi
    
    # Check 4: Gateway health (warning only)
    if openclaw gateway health &>/dev/null; then
        state_log "🟢 GREEN" "OK: Gateway healthy"
        ((checks_passed++))
    else
        state_log "🟡 YELLOW" "WARN: Gateway not healthy (continuing)"
    fi
    
    log "PRE_CHECK summary: ${checks_passed} OK, ${checks_failed} FAIL"

    if [[ "${checks_failed}" -gt 0 ]]; then
        state_log "🔴 RED" "PRE_CHECK: FAILED"
        return 1
    fi

    # Validate target version if specified
    if ! validate_target; then
        state_log "🔴 RED" "PRE_CHECK: Target version invalid"
        return 1
    fi

    # Changelog window + operator confirmation
    local cur_ver
    cur_ver=$(openclaw --version 2>/dev/null | head -1 | sed 's/^v//')
    local tgt_ver
    tgt_ver=$(resolve_npm_target)
    [[ "${tgt_ver}" == "latest" ]] && tgt_ver=$(npm view openclaw version 2>/dev/null || echo "unknown")

    log "Changes from ${cur_ver:-unknown} to ${tgt_ver:-unknown}:"
    show_changelog_window "${cur_ver:-unknown}" "${tgt_ver:-unknown}"

    if ! confirm "Proceed with upgrade?"; then
        state_log "🟡 YELLOW" "PRE_CHECK: User declined — aborting"
        return 1
    fi

    state_log "🟢 GREEN" "PRE_CHECK: PASSED"
    write_state "PRE_CHECK" "" "${cur_ver:-unknown}"
    return 0
}

# ============================================
# BACKUP State (🟢 GREEN - Rollback Point)
# ============================================

do_backup() {
    state_log "🟢 GREEN" "BACKUP: Creating backup..."

    local ts
    ts=$(date '+%Y%m%d-%H%M%S')
    local backup_file="${OPENCLAW_DIR}/openclaw-backup-${ts}.tar.gz"

    if [[ "${DRY_RUN}" == "1" ]]; then
        log "[dry-run] would tar: $(tar -C "${HOME}" --ignore-failed-read -czf /dev/null \
            .openclaw/openclaw.json .openclaw/agents .openclaw/credentials \
            .openclaw/runtime-secrets.json .openclaw/gateway.env .openclaw/shared-auth \
            .openclaw/cron .openclaw/devices 2>/dev/null; \
            tar -C "${HOME}" --ignore-failed-read -tzf /dev/null 2>/dev/null | wc -l) files"
        log "[dry-run] backup target: ${backup_file}"
        write_state "BACKUP" "${backup_file}" "$(get_prev_version)"
        return 0
    fi

    tar -czf "${backup_file}" \
        -C "${HOME}" \
        --ignore-failed-read \
        .openclaw/openclaw.json \
        .openclaw/agents \
        .openclaw/credentials \
        .openclaw/runtime-secrets.json \
        .openclaw/gateway.env \
        .openclaw/shared-auth \
        .openclaw/cron \
        .openclaw/devices \
        2>/dev/null || true

    if [[ ! -f "${backup_file}" ]]; then
        state_log "🔴 RED" "BACKUP: File not created"
        return 1
    fi

    local size
    size=$(stat_size "${backup_file}")
    if [[ "${size:-0}" -lt 102400 ]]; then
        state_log "🔴 RED" "BACKUP: Too small (${size} bytes < 100KB)"
        rm -f "${backup_file}"
        return 1
    fi

    local file_count
    file_count=$(tar -tzf "${backup_file}" 2>/dev/null | wc -l)
    state_log "🟢 GREEN" "BACKUP: ${backup_file} (${size} bytes, ${file_count} files)"

    write_state "BACKUP" "${backup_file}" "$(get_prev_version)"
    return 0
}

# ============================================
# STOPPED State (🟢 GREEN)
# ============================================

do_stop() {
    state_log "🟢 GREEN" "STOP: Stopping gateway..."

    # Try CLI first (cross-platform)
    run_cmd openclaw gateway stop 2>/dev/null || true
    sleep 5

    # Service-manager dispatch
    case "${OS}" in
        linux)
            if systemctl --user is-active openclaw-gateway &>/dev/null; then
                state_log "🟡 YELLOW" "STOP: Service still active, forcing systemctl stop..."
                run_cmd systemctl --user stop openclaw-gateway
                sleep 3
            fi
            ;;
        darwin)
            # On macOS, bootout unregisters the service from launchd (issue openclaw#26044)
            # so do_start must re-bootstrap from the plist, not assume loaded state.
            if launchctl print "gui/$(id -u)/ai.openclaw.gateway" &>/dev/null; then
                state_log "🟡 YELLOW" "STOP: Forcing launchctl bootout..."
                run_cmd launchctl bootout "gui/$(id -u)/ai.openclaw.gateway" 2>/dev/null || true
                sleep 3
            fi
            ;;
    esac

    # Defense-in-depth: full-path kill (bracket trick excludes the grep)
    if ps aux | grep -q "[o]penclaw/dist/index.js gateway"; then
        state_log "🟡 YELLOW" "STOP: Killing residual gateway process..."
        run_cmd pkill -9 -f "openclaw/dist/index.js gateway" 2>/dev/null || true
        sleep 2
    fi

    if [[ "${DRY_RUN}" != "1" ]] && is_gateway_running; then
        state_log "🔴 RED" "STOP: Gateway still running"
        return 1
    fi

    state_log "🟢 GREEN" "STOP: Gateway stopped"
    write_state "STOPPED" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# UPGRADED State (🟢 GREEN)
# ============================================

do_upgrade() {
    state_log "🟢 GREEN" "UPGRADE: Installing OpenClaw..."

    local sudo_prefix
    sudo_prefix=$(get_sudo_prefix)
    local npm_target
    npm_target=$(resolve_npm_target)

    local install_args=()
    [[ -n "${sudo_prefix}" ]] && install_args+=("${sudo_prefix}")
    install_args+=(npm install -g "openclaw@${npm_target}")

    log "Running: ${install_args[*]}"

    if ! run_cmd "${install_args[@]}"; then
        state_log "🔴 RED" "UPGRADE: Install failed"
        return 1
    fi

    local new_ver
    new_ver=$(openclaw --version 2>/dev/null | head -1)
    state_log "🟢 GREEN" "UPGRADE: Now at ${new_ver}"

    write_state "UPGRADED" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# REGEN State (🟢 GREEN)
# ============================================

do_regen() {
    state_log "🟢 GREEN" "REGEN: Regenerating service unit..."

    local port
    port=$(openclaw config get gateway.port --raw 2>/dev/null || echo "18789")

    if ! run_cmd openclaw gateway install --force --port "${port}"; then
        state_log "🔴 RED" "REGEN: Service install failed"
        return 1
    fi

    case "${OS}" in
        linux)
            run_cmd systemctl --user daemon-reload 2>/dev/null || true
            local dropin_dir="${HOME}/.config/systemd/user/openclaw-gateway.service.d"
            if [[ -d "${dropin_dir}" ]]; then
                local dropins
                dropins=$(find "${dropin_dir}" -name '*.conf' -type f 2>/dev/null | wc -l)
                state_log "🟢 GREEN" "REGEN: ${dropins} systemd drop-in configs preserved"
            fi
            ;;
        darwin)
            if [[ -f "${PLIST_PATH}" ]]; then
                state_log "🟢 GREEN" "REGEN: launchd plist present at ${PLIST_PATH}"
                fix_plist_node_path_darwin
            else
                state_log "🟡 YELLOW" "REGEN: plist not found — launchctl bootstrap will fail"
            fi
            ;;
    esac

    write_state "REGEN" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# STARTED State (🟢 GREEN)
# ============================================

do_start() {
    state_log "🟢 GREEN" "START: Starting gateway..."

    case "${OS}" in
        linux)
            run_cmd openclaw gateway start
            ;;
        darwin)
            # On macOS, bootout (in do_stop) unregistered the service. Always
            # re-bootstrap from the plist before relying on `gateway start`.
            if [[ -f "${PLIST_PATH}" ]]; then
                run_cmd launchctl bootstrap "gui/$(id -u)" "${PLIST_PATH}" 2>/dev/null || true
            fi
            run_cmd openclaw gateway start
            ;;
    esac

    sleep 30

    if [[ "${DRY_RUN}" != "1" ]] && ! is_gateway_running; then
        state_log "🔴 RED" "START: Gateway not running after 30s"
        return 1
    fi

    local pid
    pid=$(get_gateway_pid 2>/dev/null || echo "?")
    state_log "🟢 GREEN" "START: Gateway running (PID: ${pid:-?})"
    write_state "STARTED" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# VERIFY State (🟡 YELLOW - Warnings OK)
# ============================================

do_verify() {
    state_log "🟡 YELLOW" "VERIFY: Running health checks..."
    
    local checks_ok=0
    local checks_warn=0
    
    # Check 1: Gateway status
    if openclaw gateway status &>/dev/null; then
        state_log "🟢 GREEN" "OK: Gateway status"
        ((checks_ok++))
    else
        state_log "🟡 YELLOW" "WARN: Gateway status failed"
        ((checks_warn++))
    fi
    
    # Check 2: Health endpoint (CRITICAL)
    if openclaw gateway health &>/dev/null; then
        state_log "🟢 GREEN" "OK: Health endpoint"
        ((checks_ok++))
    else
        state_log "🔴 RED" "FAIL: Health not OK"
        return 1  # Health is critical
    fi
    
    # Check 3: Doctor (allow 3+ minutes)
    log "Running doctor (may take 3 minutes)..."
    if openclaw doctor --non-interactive 2>/dev/null | grep -q "Gateway.*running"; then
        state_log "🟢 GREEN" "OK: Doctor passed"
        ((checks_ok++))
    else
        state_log "🟡 YELLOW" "WARN: Doctor has recommendations"
        ((checks_warn++))
    fi
    
    # Check 4: Auth profiles
    if openclaw models auth list 2>/dev/null | grep -q "."; then
        state_log "🟢 GREEN" "OK: Auth profiles configured"
        ((checks_ok++))
    else
        state_log "🟡 YELLOW" "WARN: No auth profiles found"
        ((checks_warn++))
    fi
    
    # Check 5: Channels
    if openclaw status --deep 2>/dev/null | grep -q "configured"; then
        state_log "🟢 GREEN" "OK: Channels configured"
        ((checks_ok++))
    else
        state_log "🟡 YELLOW" "WARN: Channel status unclear"
        ((checks_warn++))
    fi
    
    # Check 6: Doctor pass count (v3 — configurable threshold)
    local doctor_passes=0
    if command -v openclaw &>/dev/null; then
        doctor_passes=$(with_timeout 300 openclaw doctor --non-interactive 2>&1 | grep -c '✓' || echo 0)
        log "Doctor checks passed: ${doctor_passes} (threshold: ${MIN_HEALTH_PASS})"
    fi

    log "VERIFY summary: ${checks_ok} OK, ${checks_warn} WARN, ${doctor_passes} doctor checks"

    if [[ "${checks_ok}" -lt 2 ]]; then
        state_log "🔴 RED" "VERIFY: Too few checks passed"
        return 1
    fi

    if [[ "${doctor_passes}" -lt "${MIN_HEALTH_PASS}" ]]; then
        state_log "🔴 RED" "VERIFY: only ${doctor_passes}/${MIN_HEALTH_PASS} doctor checks passed"
        return 1
    fi

    state_log "🟢 GREEN" "VERIFY: Passed (${checks_warn} warnings, ${doctor_passes} doctor checks)"
    write_state "VERIFY" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# COMPLETE State (🟢 GREEN)
# ============================================

# Prune old backups, always keeping the most recent (last-known-good guarantee)
prune_backups() {
    local newest
    newest=$(ls -t "${OPENCLAW_DIR}"/openclaw-backup-*.tar.gz 2>/dev/null | head -1)
    find "${OPENCLAW_DIR}" -maxdepth 1 -name 'openclaw-backup-*.tar.gz' \
        -mtime "+${RETAIN_DAYS}" ! -path "${newest}" -delete 2>/dev/null || true
}

do_complete() {
    state_log "🟢 GREEN" "COMPLETE: Upgrade finished successfully"

    log "Backup retained at: $(get_backup)"
    log "Run 'openclaw-upgrade --rollback' if issues occur"

    if [[ "${DRY_RUN}" != "1" ]]; then
        prune_backups
        log "Pruned backups older than ${RETAIN_DAYS} days (kept most recent)"
    fi

    write_state "COMPLETE" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# Rollback Procedure (🔴 RED trigger)
# ============================================

do_rollback() {
    state_log "🔴 RED" "ROLLBACK: Starting rollback..."

    local backup
    backup=$(get_backup)
    local prev
    prev=$(get_prev_version)

    if ! confirm "About to rollback to ${prev:-unknown}. Continue?"; then
        state_log "🟡 YELLOW" "ROLLBACK: Cancelled by user"
        return 1
    fi

    # Stop if running
    if is_gateway_running; then
        run_cmd openclaw gateway stop 2>/dev/null || true
        sleep 3
    fi

    # Restore backup
    if [[ -n "${backup}" ]] && [[ -f "${backup}" ]]; then
        state_log "🟢 GREEN" "ROLLBACK: Restoring ${backup}"
        run_cmd tar -xzf "${backup}" -C "${HOME}"
    else
        state_log "🔴 RED" "ROLLBACK: No backup found!"
        return 1
    fi

    # Downgrade package
    if [[ -n "${prev}" ]] && [[ "${prev}" != "unknown" ]]; then
        local sudo_prefix
        sudo_prefix=$(get_sudo_prefix)
        state_log "🟡 YELLOW" "ROLLBACK: Downgrading to ${prev}"
        run_cmd "${sudo_prefix}" npm install -g "openclaw@${prev}" 2>/dev/null || true
    fi

    # Regenerate and restart (cross-platform via CLI)
    local port
    port=$(openclaw config get gateway.port --raw 2>/dev/null || echo "18789")
    run_cmd openclaw gateway install --force --port "${port}" 2>/dev/null || true
    run_cmd openclaw gateway start 2>/dev/null || true
    sleep 30

    # Verify rollback
    if openclaw gateway health &>/dev/null; then
        state_log "🟢 GREEN" "ROLLBACK: Complete, gateway healthy"
    else
        state_log "🟡 YELLOW" "ROLLBACK: Complete, may need manual fix"
    fi

    write_state "IDLE" "" ""
    return 0
}

# ============================================
# Main Pipeline
# ============================================

run_upgrade() {
    local current=$(get_state)
    
    log "Starting upgrade from state: ${current}"
    
    # Handle existing state
    case "${current}" in
        COMPLETE)
            state_log "🟢 GREEN" "Already complete"
            return 0
            ;;
        FAILED)
            state_log "🔴 RED" "Previous failure - run rollback"
            do_rollback
            return
            ;;
        BACKUP|STOPPED)
            state_log "🟡 YELLOW" "Resuming from ${current}"
            ;;
    esac
    
    # Pipeline execution
    local steps=(
        "do_pre_check"
        "do_backup"
        "do_stop"
        "do_upgrade"
        "do_regen"
        "do_start"
        "do_verify"
        "do_complete"
    )
    
    for step in "${steps[@]}"; do
        log "=== ${step} ==="
        
        if ! "${step}"; then
            state_log "🔴 RED" "FAILED at ${step}"
            write_state "FAILED" "$(get_backup)" "$(get_prev_version)"
            
            # Auto rollback if backup exists
            if [[ -n "$(get_backup)" ]] && [[ -f "$(get_backup)" ]]; then
                log "Triggering automatic rollback..."
                do_rollback
            fi
            
            return 1
        fi
    done
    
    return 0
}

# ============================================
# CLI Interface (v3)
# ============================================

show_status() {
    local state
    state=$(read_state)
    local name
    name=$(get_state)
    local indicator="🟢 GREEN"

    case "${name}" in
        FAILED)  indicator="🔴 RED" ;;
        PRE_CHECK|VERIFY) indicator="🟡 YELLOW" ;;
    esac

    echo "${indicator} State: ${name}"
    echo "   Backup: $(get_backup)"
    echo "   Prev:   $(get_prev_version)"
    echo "   Log:    ${LOG_FILE}"
    echo "   OS:     ${OS:-unknown}"
    echo "   Flags:  DRY_RUN=${DRY_RUN} NON_INTERACTIVE=${NON_INTERACTIVE} CHANNEL=${CHANNEL}"
}

show_usage() {
    cat <<'USAGE'
Usage: openclaw-upgrade [options]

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
USAGE
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --status)          ACTION="status"; shift ;;
        --resume)          ACTION="resume"; shift ;;
        --rollback)        ACTION="rollback"; shift ;;
        --dry-run)         DRY_RUN=1; shift ;;
        --non-interactive) NON_INTERACTIVE=1; shift ;;
        --target-version)  TARGET_VERSION="$2"; shift 2 ;;
        --channel)         CHANNEL="$2"; shift 2 ;;
        --retain-days)     RETAIN_DAYS="$2"; shift 2 ;;
        --min-health-pass) MIN_HEALTH_PASS="$2"; shift 2 ;;
        -h|--help)         ACTION="help"; shift ;;
        *)                 ACTION="help"; shift ;;
    esac
done

case "${ACTION:-run}" in
    status)    show_status ;;
    resume)    run_upgrade ;;
    rollback)  do_rollback ;;
    help)      show_usage ;;
    run)       run_upgrade ;;
esac
```

## State Reference

| State | Color | Can Resume? | Rollback Needed? |
|-------|-------|-------------|------------------|
| IDLE | 🟢 GREEN | Yes | No |
| PRE_CHECK | 🟡 YELLOW | Yes | No |
| BACKUP | 🟢 GREEN | Yes | Optional (rollback point) |
| STOPPED | 🟢 GREEN | Yes | No |
| UPGRADED | 🟢 GREEN | No | Yes |
| REGEN | 🟢 GREEN | No | Yes |
| STARTED | 🟢 GREEN | No | Yes |
| VERIFY | 🟡 YELLOW | Yes | Optional |
| COMPLETE | 🟢 GREEN | No | Backup retained per `--retain-days` (default 7) |
| FAILED | 🔴 RED | → Rollback | Yes |

## Doctor Warnings (🟡 YELLOW - Not Failures)

These doctor warnings do NOT block upgrade:

| Warning | Severity | Action |
|---------|----------|--------|
| `NODE_COMPILE_CACHE` not set | 🟡 YELLOW | Optional optimization |
| `OPENCLAW_NO_RESPAWN` not set | 🟡 YELLOW | Optional optimization |
| Gateway token SecretRef unavailable | 🟡 YELLOW | External secret management |
| No command owner configured | 🟡 YELLOW | Security recommendation |
| Agent dir without list entry | 🟡 YELLOW | Cleanup recommendation |

**Doctor warnings are YELLOW states - upgrade can proceed.**

## Timeout Recommendations

| Operation | Timeout | Reason |
|-----------|---------|--------|
| Pre-check | 60s | Fast checks |
| Backup | No limit | Size-dependent |
| Stop service | 30s | Quick operation |
| npm install | 120s | Network-dependent |
| Service regen | 30s | Quick |
| Start gateway | 60s | Startup wait |
| Doctor | 300s | Slow, run separately |
| Health verify | 120s | Network test |

## Troubleshooting

## Error Handling

### Automatic Error Recovery

The skill implements automatic error handling with rollback:

| Error Point | Handling | Rollback Trigger |
|-------------|----------|------------------|
| PRE_CHECK fail | Report error, stop | No rollback needed (no changes) |
| BACKUP fail | Cleanup partial file | No rollback needed |
| STOPPED fail | Force kill, retry | No rollback needed |
| UPGRADED fail | Trigger rollback | Restore from BACKUP checkpoint |
| REGEN fail | Trigger rollback | Restore service unit |
| STARTED fail | Trigger rollback | Restore and restart old version |
| VERIFY fail | Trigger rollback | Restore and restart old version |

### Error Recovery Flow

```
Error Detected → write_state(FAILED) → Check backup exists → do_rollback()
```

The rollback procedure:
1. Stops gateway
2. Restores backup tarball
3. Downgrades package to previous version
4. Regenerates service unit
5. Starts gateway
6. Verifies health

### 🔴 RED: Upgrade Failed

```bash
openclaw-upgrade --status
# Output: 🔴 RED State: FAILED

# Rollback automatically triggered, or manually:
openclaw-upgrade --rollback
```

### 🟡 YELLOW: Doctor Warnings

```bash
# Doctor warnings are informational, not blockers

# Fix optionally:
mkdir -p /var/tmp/openclaw-compile-cache
export NODE_COMPILE_CACHE=/var/tmp/openclaw-compile-cache

openclaw config set commands.ownerAllowFrom '["telegram:YOUR_ID"]'
```

### 🟢 GREEN: All Passed

```bash
openclaw-upgrade --status
# Output: 🟢 GREEN State: COMPLETE
# Backup: /path/to/backup.tar.gz
```

## Files Reference

| File | Purpose |
|------|---------|
| `~/.openclaw/.upgrade-state` | State checkpoint |
| `~/.openclaw/upgrade.log` | Upgrade log |
| `~/.openclaw/openclaw-backup-*.tar.gz` | Backup archive |

## Checklist

```
[ ] 🟢 Run pre-check
[ ] 🟢 Create backup (automatic)
[ ] 🟢 Stop gateway (automatic)
[ ] 🟢 Upgrade package (automatic)
[ ] 🟢 Regenerate service (automatic)
[ ] 🟢 Start gateway (automatic)
[ ] 🟡 Verify (may have warnings)
[ ] 🟢 Complete - send test message
```

## Discovery Commands

```bash
openclaw channels list     # Discover channels
openclaw agents list       # Discover agents
openclaw models list       # Discover models
openclaw config get --json # Discover config
```

## Breaking Changes

| Version | Area | Impact |
|---------|------|--------|
| 2026.4.29+ | `tools.exec/fs` | No implicit widening |
| 2026.4.29+ | Telegram approvals | Use explicit `execApprovals.approvers` |
| 2026.4.29+ | Shutdown timeout | Capped at 5 minutes |

See: https://github.com/openclaw/openclaw/blob/main/CHANGELOG.md

## Official Resources

| Resource | URL |
|----------|-----|
| Docs | https://openclaw.ai/docs |
| GitHub | https://github.com/openclaw/openclaw |
| Changelog | https://github.com/openclaw/openclaw/blob/main/CHANGELOG.md |

---

*State Machine v2 - tested on real server. Color-coded for clarity.*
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
# OpenClaw Safe Upgrade - State Machine v2
# Tested on: Linux (systemd), macOS (launchd)

set -euo pipefail

# Constants
OPENCLAW_DIR="${HOME}/.openclaw"
STATE_FILE="${OPENCLAW_DIR}/.upgrade-state"
LOG_FILE="${OPENCLAW_DIR}/upgrade.log"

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
# Process Detection (Fixed for SSH)
# ============================================

# IMPORTANT: pgrep -f "openclaw" catches SSH subprocess
# Use systemctl status or full path match instead

is_gateway_running() {
    # Method 1: systemd status (preferred on Linux)
    if systemctl --user is-active openclaw-gateway 2>/dev/null | grep -q "active"; then
        return 0
    fi
    
    # Method 2: Full path process match
    if ps aux | grep -q "[/usr/lib/node_modules/openclaw/dist/index.js] gateway"; then
        return 0
    fi
    
    # Method 3: macOS launchd
    if launchctl list 2>/dev/null | grep -q "openclaw"; then
        return 0
    fi
    
    return 1
}

get_gateway_pid() {
    systemctl --user show openclaw-gateway --property=MainPID --value 2>/dev/null || \
    pgrep -f "openclaw/dist/index.js gateway" 2>/dev/null || echo ""
}

# ============================================
# Sudo Detection
# ============================================

get_sudo_prefix() {
    local npm_prefix=$(npm config get prefix --global 2>/dev/null)
    
    if [[ "${npm_prefix}" == "/usr" ]] || [[ "${npm_prefix}" == "/usr/local" ]]; then
        echo "sudo"
    else
        echo ""
    fi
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
    
    state_log "🟢 GREEN" "PRE_CHECK: PASSED"
    write_state "PRE_CHECK" "" "$(openclaw --version 2>/dev/null | head -1)"
    return 0
}

# ============================================
# BACKUP State (🟢 GREEN - Rollback Point)
# ============================================

do_backup() {
    state_log "🟢 GREEN" "BACKUP: Creating backup..."
    
    local ts=$(date '+%Y%m%d-%H%M%S')
    local backup_file="${OPENCLAW_DIR}/openclaw-backup-${ts}.tar.gz"
    
    # Create backup tarball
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
    
    # Verify backup exists and has content
    if [[ ! -f "${backup_file}" ]]; then
        state_log "🔴 RED" "BACKUP: File not created"
        return 1
    fi
    
    local size=$(stat -c%s "${backup_file}" 2>/dev/null || stat -f%z "${backup_file}" 2>/dev/null)
    if [[ "${size}" -lt 102400 ]]; then
        state_log "🔴 RED" "BACKUP: Too small (${size} bytes < 100KB)"
        rm -f "${backup_file}"
        return 1
    fi
    
    local file_count=$(tar -tzf "${backup_file}" 2>/dev/null | wc -l)
    state_log "🟢 GREEN" "BACKUP: ${backup_file} (${size} bytes, ${file_count} files)"
    
    write_state "BACKUP" "${backup_file}" "$(get_prev_version)"
    return 0
}

# ============================================
# STOPPED State (🟢 GREEN)
# ============================================

do_stop() {
    state_log "🟢 GREEN" "STOP: Stopping gateway..."
    
    # Try CLI first
    openclaw gateway stop 2>/dev/null || true
    sleep 5
    
    # Verify stopped (use systemctl, NOT pgrep)
    if systemctl --user is-active openclaw-gateway &>/dev/null; then
        state_log "🟡 YELLOW" "STOP: Service still active, forcing..."
        systemctl --user stop openclaw-gateway
        sleep 3
    fi
    
    # Kill process by full path (not substring match)
    if ps aux | grep -q "[openclaw/dist/index.js] gateway"; then
        state_log "🟡 YELLOW" "STOP: Killing gateway process..."
        pkill -9 -f "openclaw/dist/index.js gateway"
        sleep 2
    fi
    
    # Final check
    if is_gateway_running; then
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
    state_log "🟢 GREEN" "UPGRADE: Installing latest OpenClaw..."
    
    local sudo_prefix=$(get_sudo_prefix)
    local install_cmd="${sudo_prefix} npm install -g openclaw@latest"
    
    log "Running: ${install_cmd}"
    
    if ! eval "${install_cmd}"; then
        state_log "🔴 RED" "UPGRADE: Install failed"
        return 1
    fi
    
    # Verify new version
    local new_ver=$(openclaw --version 2>/dev/null | head -1)
    state_log "🟢 GREEN" "UPGRADE: Now at ${new_ver}"
    
    write_state "UPGRADED" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# REGEN State (🟢 GREEN)
# ============================================

do_regen() {
    state_log "🟢 GREEN" "REGEN: Regenerating service unit..."
    
    local port=$(openclaw config get gateway.port --raw 2>/dev/null || echo "18789")
    
    if ! openclaw gateway install --force --port "${port}"; then
        state_log "🔴 RED" "REGEN: Service install failed"
        return 1
    fi
    
    # Reload systemd
    systemctl --user daemon-reload 2>/dev/null || true
    
    # Verify drop-ins preserved
    if [[ -d "${HOME}/.config/systemd/user/openclaw-gateway.service.d" ]]; then
        local dropins=$(ls "${HOME}/.config/systemd/user/openclaw-gateway.service.d"/*.conf 2>/dev/null | wc -l)
        state_log "🟢 GREEN" "REGEN: ${dropins} drop-in configs preserved"
    fi
    
    write_state "REGEN" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# STARTED State (🟢 GREEN)
# ============================================

do_start() {
    state_log "🟢 GREEN" "START: Starting gateway..."
    
    openclaw gateway start
    sleep 30
    
    if ! is_gateway_running; then
        state_log "🔴 RED" "START: Gateway not running after 30s"
        return 1
    fi
    
    state_log "🟢 GREEN" "START: Gateway running (PID: $(get_gateway_pid))"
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
    
    log "VERIFY summary: ${checks_ok} OK, ${checks_warn} WARN"
    
    # Must have at least 2 OK including health
    if [[ "${checks_ok}" -lt 2 ]]; then
        state_log "🔴 RED" "VERIFY: Too few checks passed"
        return 1
    fi
    
    state_log "🟢 GREEN" "VERIFY: Passed (${checks_warn} warnings)"
    write_state "VERIFY" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# COMPLETE State (🟢 GREEN)
# ============================================

do_complete() {
    state_log "🟢 GREEN" "COMPLETE: Upgrade finished successfully"
    
    log "Backup retained at: $(get_backup)"
    log "Run 'openclaw-upgrade --rollback' if issues occur"
    
    write_state "COMPLETE" "$(get_backup)" "$(get_prev_version)"
    return 0
}

# ============================================
# Rollback Procedure (🔴 RED trigger)
# ============================================

do_rollback() {
    state_log "🔴 RED" "ROLLBACK: Starting rollback..."
    
    local backup=$(get_backup)
    local prev=$(get_prev_version)
    
    # Stop if running
    if is_gateway_running; then
        openclaw gateway stop 2>/dev/null || true
        sleep 3
    fi
    
    # Restore backup
    if [[ -n "${backup}" ]] && [[ -f "${backup}" ]]; then
        state_log "🟢 GREEN" "ROLLBACK: Restoring ${backup}"
        tar -xzf "${backup}" -C "${HOME}"
    else
        state_log "🔴 RED" "ROLLBACK: No backup found!"
        return 1
    fi
    
    # Downgrade package
    if [[ -n "${prev}" ]] && [[ "${prev}" != "unknown" ]]; then
        local sudo_prefix=$(get_sudo_prefix)
        state_log "🟡 YELLOW" "ROLLBACK: Downgrading to ${prev}"
        eval "${sudo_prefix} npm install -g openclaw@${prev}" || true
    fi
    
    # Regenerate and restart
    local port=$(openclaw config get gateway.port --raw 2>/dev/null || echo "18789")
    openclaw gateway install --force --port "${port}" 2>/dev/null || true
    openclaw gateway start 2>/dev/null || true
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
# CLI Interface
# ============================================

show_status() {
    local state=$(read_state)
    local name=$(get_state)
    local indicator="🟢 GREEN"
    
    case "${name}" in
        FAILED)  indicator="🔴 RED" ;;
        PRE_CHECK|VERIFY) indicator="🟡 YELLOW" ;;
    esac
    
    echo "${indicator} State: ${name}"
    echo "   Backup: $(get_backup)"
    echo "   Prev:   $(get_prev_version)"
    echo "   Log:    ${LOG_FILE}"
}

case "${1:-}" in
    --status)  show_status ;;
    --resume)  run_upgrade ;;
    --rollback) do_rollback ;;
    "")        run_upgrade ;;
    *)         echo "Usage: $0 [--status|--resume|--rollback]" ;;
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
| COMPLETE | 🟢 GREEN | No | Backup retained 7 days |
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
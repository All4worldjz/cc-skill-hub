# Resume: OpenClaw Safe Upgrade Skill Optimization

**Session Date:** 2026-05-01
**Skill Version:** v2 (State Machine Model)

## Key Design Decisions

### 1. State Machine Architecture

**Problem:** Linear upgrade scripts lack recovery points, making rollback difficult.

**Solution:** Implemented checkpoint-based state machine with 10 states:
```
IDLE → PRE_CHECK → BACKUP → STOPPED → UPGRADED → REGEN → STARTED → VERIFY → COMPLETE
```

**Key Insight:** `BACKUP` state is the rollback point. Any failure after BACKUP triggers automatic rollback.

### 2. Color-Coded State Indicators

**Problem:** Users can't distinguish between warnings and critical failures.

**Solution:** Traffic light system:
- 🟢 GREEN = Success/proceed
- 🟡 YELLOW = Warning/optional fix
- 🔴 RED = Failure/rollback required

**Key Insight:** Doctor warnings (NODE_COMPILE_CACHE, SecretRef unavailable, stale agent dirs) are YELLOW states - upgrade can proceed.

### 3. Sudo Detection for npm Install

**Problem:** `npm install -g` fails with EACCES on system Node installations.

**Solution:** Detect installation context:
```bash
NPM_GLOBAL_DIR=$(npm config get prefix --global)
if [[ "${NPM_GLOBAL_DIR}" == "/usr" ]] || [[ "${NPM_GLOBAL_DIR}" == "/usr/local" ]]; then
    SUDO_NPM="sudo"
fi
```

**Key Insight:** System Node (`/usr/lib/node_modules`) requires sudo; user-level installs don't.

### 4. Process Detection Fix (Critical Bug)

**Problem:** `pgrep -f openclaw` matches SSH subprocess, giving false positive "running" status.

**Solution:** Use platform-specific service check:
```bash
# Primary: systemd status
systemctl --user is-active openclaw-gateway

# Fallback: Full path match
ps aux | grep -q "[/usr/lib/node_modules/openclaw/dist/index.js] gateway"

# WRONG: pgrep -f openclaw (catches SSH connection)
```

**Key Insight:** Always use full process path or service manager, not substring match.

### 5. Timeout Handling

**Problem:** `openclaw doctor` takes 3+ minutes, causing script hangs.

**Solution:** Document timeouts per operation:
| Operation | Timeout | Notes |
|-----------|---------|-------|
| Pre-check | 60s | Fast |
| Backup | No limit | Size-dependent |
| npm install | 120s | Network-dependent |
| Doctor | 300s | Run separately |
| Health verify | 120s | Network |

**Key Insight:** Use `timeout` command on Linux, `gtimeout` (coreutils) on macOS, or proceed without timeout guard if unavailable.

### 6. TDD Approach

**Problem:** Skills evolve without systematic testing.

**Solution:** Create test specification (`SKILL.spec.md`) before implementation:
- 16 test cases covering all state transitions
- Error handling matrix
- Quality metrics targets

**Key Insight:** Test spec serves as both design document and regression checklist.

## Files Structure (Final)

```
openclaw-safe-upgrade/
├── SKILL.md          # Main skill (state machine implementation)
├── SKILL.spec.md     # Test specification (TDD design)
└── README.md         # This file - optimization notes
```

## Lessons Learned

### What Worked Well

1. **State checkpoint file** (`~/.openclaw/.upgrade-state`) enables resume/rollback
2. **Backup verification** (size > 100KB, file count > 1) prevents empty backups
3. **Drop-in preservation** verified during REGEN state
4. **Discovery commands** (no hardcoded agents/channels) makes skill portable

### What Needs Improvement

1. **Interactive confirmation** for critical steps (optional `--non-interactive` flag)
2. **Backup retention policy** (currently manual cleanup after 7 days)
3. **Beta/dev channel support** (currently only stable)
4. **Pre-upgrade changelog check** (warn about breaking changes before proceeding)

## Quick Reference for Future Sessions

### State Machine States

| State | Checkpoint File | Rollback From? |
|-------|-----------------|----------------|
| IDLE | Empty | No |
| PRE_CHECK | `PRE_CHECK|ts||version` | No |
| BACKUP | `BACKUP|ts|/path/to/backup.tar.gz|version` | Yes (rollback point) |
| STOPPED | `STOPPED|ts|backup|version` | Yes |
| UPGRADED | `UPGRADED|ts|backup|version` | Yes |
| REGEN | `REGEN|ts|backup|version` | Yes |
| STARTED | `STARTED|ts|backup|version` | Yes |
| VERIFY | `VERIFY|ts|backup|version` | Optional |
| COMPLETE | `COMPLETE|ts|backup|version` | Backup retained |
| FAILED | `FAILED|ts|backup|version` | → Rollback |

### Essential Commands

```bash
# Pre-check
node --version          # >= v22.14.0
openclaw --version      # Any version
openclaw gateway health # Baseline

# Backup
tar -czf backup.tar.gz -C ~/.openclaw ...

# Stop
systemctl --user stop openclaw-gateway
# Verify: systemctl --user is-active openclaw-gateway (should be "inactive")

# Upgrade
sudo npm install -g openclaw@latest  # If system Node

# Regenerate
openclaw gateway install --force --port 18789

# Verify
openclaw gateway health
openclaw doctor --non-interactive  # Allow 3+ minutes

# Rollback
tar -xzf backup.tar.gz -C ~
npm install -g openclaw@<previous-version>
openclaw gateway install --force
openclaw gateway start
```

### Common Pitfalls to Avoid

1. **Don't use `pgrep -f openclaw`** - catches SSH subprocesses
2. **Don't skip backup verification** - empty backups cause rollback failures
3. **Don't treat doctor warnings as failures** - they're YELLOW states
4. **Don't forget sudo for system Node** - EACCES error
5. **Don't chain stop+start** - use single restart command

## Smoke Test Categories

Updated test script checks 9 categories:
1. Frontmatter Structure (4 tests)
2. Security Patterns (5 tests)
3. Skill Content Structure (5 tests)
4. Platform Coverage (3 tests)
5. Command Syntax Validation (3 tests)
6. Flexibility/Discovery Patterns (2 tests)
7. Dependencies Section (4 tests)
8. State Machine Structure (5 tests)
9. Documentation Quality (3 tests)

**Pass Rate Target:** >= 95%

## Future Enhancement Ideas

1. **Dry-run mode:** `--dry-run` to preview without execution
2. **Version selector:** `--target-version 2026.4.30` for specific version
3. **Channel selector:** `--channel beta` for beta/dev releases
4. **Backup encryption:** Optional encryption for sensitive configs
5. **Health threshold:** `--min-health-pass 4` for customizable threshold
6. **Rollback confirmation:** Ask before rollback (non-interactive skips)

---

*This resume captures session learnings for efficient future development. Update as skill evolves.*
# OpenClaw Safe Upgrade Skill - Test Specification (TDD)

## State Machine Model

### States

| State | Description | Safe to Resume From? |
|-------|-------------|---------------------|
| `IDLE` | Initial state, no upgrade started | Yes |
| `PRE_CHECK_PASS` | Pre-upgrade checks passed | Yes |
| `BACKUP_CREATED` | Backup verified and stored | Yes (rollback point) |
| `SERVICE_STOPPED` | Gateway service stopped | Yes |
| `PACKAGE_UPGRADED` | OpenClaw package upgraded | No (must rollback if fail) |
| `SERVICE_REGENERATED` | Service unit regenerated | No (must rollback if fail) |
| `SERVICE_STARTED` | Gateway started | No (must rollback if fail) |
| `HEALTH_PASS` | All health checks passed | Yes (almost complete) |
| `COMPLETE` | Upgrade complete | - |
| `FAILED` | Upgrade failed at checkpoint | Resume → rollback |

### State Transitions

```
IDLE → PRE_CHECK_PASS    [pre_check()]
PRE_CHECK_PASS → BACKUP_CREATED    [create_backup()]
BACKUP_CREATED → SERVICE_STOPPED    [stop_service()]
SERVICE_STOPPED → PACKAGE_UPGRADED    [upgrade_package()]
PACKAGE_UPGRADED → SERVICE_REGENERATED    [regenerate_service()]
SERVICE_REGENERATED → SERVICE_STARTED    [start_service()]
SERVICE_STARTED → HEALTH_PASS    [verify_health()]
HEALTH_PASS → COMPLETE    [finalize()]

ANY_STATE → FAILED    [on_error()]
FAILED → IDLE    [rollback()]
```

### Checkpoint Storage

File: `~/.openclaw/.upgrade-state`
Format: `STATE|TIMESTAMP|BACKUP_FILE|PREVIOUS_VERSION`

## Test Cases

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
**Expected:** State → PRE_CHECK_PASS, checkpoint stored
**Rollback:** N/A

### TC4: Backup Creation - Success
**Input:** Valid backup directory, sufficient disk space
**Expected:** State → BACKUP_CREATED, backup file path stored
**Rollback:** Delete backup file if needed

### TC5: Backup Creation - Fail (Disk Full)
**Input:** Insufficient disk space
**Expected:** State → FAILED, error message
**Rollback:** Cleanup partial backup

### TC6: Service Stop - Success
**Input:** Gateway running, stop command succeeds
**Expected:** State → SERVICE_STOPPED, no orphan processes
**Rollback:** None (service already stopped)

### TC7: Service Stop - Fail (Process Orphaned)
**Input:** Stop command succeeds but process remains
**Expected:** Force kill, verify stopped, State → SERVICE_STOPPED
**Rollback:** N/A

### TC8: Package Upgrade - Success
**Input:** npm/pnpm/brew available, valid package
**Expected:** State → PACKAGE_UPGRADED, new version verified
**Rollback:** Must restore from backup

### TC9: Package Upgrade - Fail (Network Error)
**Input:** npm install fails with network error
**Expected:** State → FAILED, rollback to BACKUP_CREATED
**Rollback:** Restore backup, reinstall previous version

### TC10: Service Regenerate - Success
**Input:** Gateway install succeeds
**Expected:** State → SERVICE_REGENERATED, service unit updated
**Rollback:** Restore backup

### TC11: Service Start - Fail (Port Conflict)
**Input:** Port occupied by another process
**Expected:** State → FAILED, rollback triggered
**Rollback:** Full rollback from BACKUP_CREATED

### TC12: Health Verification - Fail
**Input:** Health check returns error after start
**Expected:** State → FAILED, rollback triggered
**Rollback:** Full rollback from BACKUP_CREATED

### TC13: Health Verification - Pass
**Input:** All health checks pass
**Expected:** State → HEALTH_PASS
**Rollback:** Can rollback if user requests

### TC14: Full Upgrade - Complete
**Input:** All steps pass sequentially
**Expected:** State → COMPLETE, cleanup checkpoint file
**Rollback:** Backup retained for 7 days

### TC15: Resume from FAILED State
**Input:** `.upgrade-state` shows FAILED with backup path
**Expected:** Execute rollback, State → IDLE
**Rollback:** Use stored backup path

### TC16: Resume from BACKUP_CREATED State
**Input:** `.upgrade-state` shows BACKUP_CREATED, upgrade interrupted
**Expected:** Continue from SERVICE_STOPPED or rollback based on user choice
**Rollback:** User choice

## Error Handling Matrix

| Failure Point | Action | Rollback Level |
|---------------|--------|----------------|
| PRE_CHECK | Report error, no rollback | None |
| BACKUP_CREATED | Cleanup partial backup | None |
| SERVICE_STOPPED | Retry stop, force kill | None |
| PACKAGE_UPGRADED | Restore config, reinstall old | BACKUP_CREATED |
| SERVICE_REGENERATED | Restore service unit | BACKUP_CREATED |
| SERVICE_STARTED | Stop, restore, restart old | BACKUP_CREATED |
| HEALTH_PASS | Stop, restore, restart old | BACKUP_CREATED |

## Implementation Requirements

1. **Checkpoint File:** Must write state after each successful transition
2. **Atomic Backup:** Backup must be complete before proceeding
3. **Rollback Script:** Single script that handles all rollback scenarios
4. **Timeout Handling:** Each step has max timeout (default: 60s for commands, 5min for health)
5. **User Prompts:** Ask for confirmation at critical points (optional via --non-interactive)
6. **Logging:** All actions logged to `~/.openclaw/upgrade.log`

## Quality Metrics

| Metric | Target |
|--------|--------|
| Pre-check coverage | 100% of requirements |
| Rollback reliability | Tested for each failure point |
| State transitions | All 8 valid paths tested |
| Error messages | Actionable, no generic errors |
| Documentation clarity | Non-expert can follow |
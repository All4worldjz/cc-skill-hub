# CC Skill Hub

A collection of operational skills (runbooks) for OpenClaw gateway management.

## Skills

| Skill | Description |
|-------|-------------|
| [openclaw-safe-upgrade](./openclaw-safe-upgrade/) | Safe upgrade with state machine model, checkpoint recovery, color-coded states, dry-run, target-version/channel selection, changelog window, backup retention, configurable health threshold. Linux + macOS first-class. |
| [openclaw-plugin-channel-recovery](./openclaw-plugin-channel-recovery/) | Multi-channel deployment and recovery runbook |
| [backup-openclaw](./backup-openclaw/) | Backup/restore procedures for remote OpenClaw servers |

## Skill Format

Each skill follows ClawHub standards:

```markdown
---
name: skill-name
description: One-line description of when to use this skill
---

# Skill Title

[Detailed documentation...]
```

## Validation

Run the smoke test to validate skills:

```bash
./scripts/smoke-test-skill.sh <skill-file>
```

## Project Structure

```
cc-skill-hub/
├── openclaw-safe-upgrade/
│   ├── SKILL.md          # Main skill
│   ├── SKILL.spec.md     # Test specification
│   └── RESUME.md         # Optimization notes
├── openclaw-plugin-channel-recovery/
│   └── SKILL.md
├── backup-openclaw/
│   └── SKILL.md
├── scripts/
│   └── smoke-test-skill.sh
├── QWEN.md               # Project context for AI assistant
└── README.md             # This file
```

## Security Standards

All skills follow ClawHub security standards:
- No hardcoded credentials, tokens, or secrets
- No hardcoded IP addresses or server names
- No hardcoded agent/channel configurations
- Uses discovery commands for dynamic values
- Includes backup and rollback procedures

## Official Resources

| Resource | URL |
|----------|-----|
| OpenClaw Docs | https://openclaw.ai/docs |
| GitHub | https://github.com/openclaw/openclaw |
| ClawHub | https://clawhub.openclaw.ai |

---

*This repository provides operational skills for OpenClaw gateway management.*
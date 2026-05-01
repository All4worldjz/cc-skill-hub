# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Purpose

This is the **OpenClaw Skill Hub** — a collection of operational skills (runbooks) for managing OpenClaw gateway deployments. Each skill is a self-contained markdown document, not executable code. There is no application to build, no test suite to run; "tests" here mean running the smoke validator against a skill file.

OpenClaw is an AI-assistant gateway that orchestrates multiple agents across channels (Telegram, Feishu/Lark) and LLM providers (Gemini, MiniMax). The skills in this repo are consumed by AI assistants to operate that gateway — they are the deliverables.

## Common Commands

Validate a skill file against ClawHub security/structural standards:

```bash
./scripts/smoke-test-skill.sh openclaw-safe-upgrade/SKILL.md
```

The smoke test exits non-zero on any FAIL. It checks 9 categories: frontmatter, security patterns (no hardcoded IPs/secrets/SSH hosts), content structure, platform coverage (Linux + macOS), command syntax, discovery-based commands, dependencies section, state-machine structure, and documentation quality. Target pass rate is **>= 95%**.

There are no build/lint/unit-test commands — skill files are markdown, not source code.

## Architecture

### Skill format (load-bearing contract)

Every skill lives at `<skill-name>/SKILL.md` (kebab-case directory, file always named `SKILL.md`) with YAML frontmatter:

```markdown
---
name: skill-name
description: One-line description of when to use this skill
---
```

The `description` is how AI assistants match skills to user requests, so it must clearly state *when* to invoke the skill, not just *what* it does. The smoke test enforces frontmatter shape and warns if `description` is too short.

### What a skill must contain

The smoke test (`scripts/smoke-test-skill.sh`) is the canonical spec — read it before authoring or modifying any skill. Key requirements:

- **Dependencies section** documenting Node.js >= 22.14.0 and OpenClaw CLI, with verification commands (`node --version`, `openclaw --version`).
- **Discovery-based commands** (`openclaw channels list`, `openclaw agents list`, `openclaw models list`, `openclaw config get`) — at least 3 of these must appear. Hardcoded agent/channel names like `chief-of-staff` count against you if used as commands rather than examples.
- **Backup, rollback, and verification/health steps** — the absence of these is an automatic FAIL.
- **Platform coverage** for both Linux (`systemctl`) and macOS (`launchctl` / `brew`).
- **State machine structure** with checkpoint file (e.g., `~/.openclaw/.upgrade-state`), state reference table, and explicit rollback procedure.
- **No hardcoded** IPs, SSH hosts, secrets/tokens, or emails. Use `<your-key-here>`-style placeholders.

### State machine model (openclaw-safe-upgrade)

The flagship skill uses a **checkpointed state machine** (see `openclaw-safe-upgrade/SKILL.spec.md` for the formal spec): `IDLE → PRE_CHECK → BACKUP → STOPPED → UPGRADED → REGEN → STARTED → VERIFY → COMPLETE`, with `BACKUP_CREATED` as the rollback point. State is persisted to `~/.openclaw/.upgrade-state` so a failed run can be resumed or rolled back. Color codes: 🟢 proceed, 🟡 warn-but-proceed, 🔴 must-rollback. New skills that perform multi-step mutations should follow this pattern.

### Skill-to-skill relationship

The three skills are independent runbooks but share the OpenClaw deployment shape (7-agent topology: `chief-of-staff`, `work-hub`, `venture-hub`, `life-hub`, `product-studio`, `zh-scribe`, `tech-mentor`; channels: Telegram + Feishu via `openclaw-lark`). When changing one skill, check whether the topology assumption is still consistent across the others.

## Authoring Conventions

- **TDD for skills:** non-trivial skills get a `SKILL.spec.md` alongside `SKILL.md` (see `openclaw-safe-upgrade/`) — test cases double as design doc and regression checklist.
- **`RESUME.md`** captures session learnings and gotchas for a skill (e.g., `pgrep -f openclaw` matches SSH subprocesses — use `systemctl --user is-active` instead). Read these before modifying the corresponding skill.
- **Language:** most skills are English; `backup-openclaw/SKILL.md` is in Chinese — preserve the original language when editing.
- **Don't add a third copy of repo overview:** `README.md` (English) and `QWEN.md` (Chinese-flavored, for Qwen Code) already exist. Update them rather than creating new index files.

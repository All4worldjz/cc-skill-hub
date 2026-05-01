# QWEN.md - Project Context for AI Assistant

## Project Overview

This is the **OpenClaw Skill Hub** — a collection of operational skills (runbooks) for managing and maintaining OpenClaw gateway deployments. Each skill is a self-contained markdown document with frontmatter metadata and detailed procedures.

**OpenClaw** is an AI assistant gateway platform that orchestrates multiple AI agents across channels like Telegram and Feishu (Lark). It supports multi-agent collaboration, channel routing, plugin extensions, and various LLM providers.

## Repository Structure

```
cc-skill-hub/
├── openclaw-safe-upgrade/
│   └── SKILL.md           # Safe upgrade procedures for OpenClaw gateway
├── openclaw-plugin-channel-recovery/
│   └── SKILL.md           # Deployment and recovery runbook for multi-channel setups
├── backup-openclaw/
│   └── SKILL.md           # Backup procedures for OpenClaw configurations
└── QWEN.md                # This file
```

## Skills Overview

### 1. openclaw-safe-upgrade
**Purpose:** Safe upgrade procedures for OpenClaw gateway on Linux systems.

**Covers:**
- Pre-upgrade checklist (version check, health baseline)
- Mandatory upgrade sequence with backup
- Breaking changes watch (version 2026.4.29+)
- Service management (user-level vs system-level systemd)
- Rollback procedures
- Health verification standards
- Troubleshooting common issues

**Key Principle:** Never upgrade without a verified backup and rollback path.

### 2. openclaw-plugin-channel-recovery
**Purpose:** One-pass production deployment and recovery for multi-channel OpenClaw systems.

**Covers:**
- Mandatory config guardrails (validation scripts)
- Config clobber failure mode and recovery
- Plugin policy (`plugins.allow` / `plugins.deny`)
- Account-to-agent bindings
- Multi-agent best practices
- New-agent auth file requirements
- Gemini multi-key failover setup
- Feishu-specific lessons (duplicate account issues)
- Telegram-specific lessons
- Fast triage rules

**Target Topology:** 7-agent system with `chief-of-staff`, `work-hub`, `venture-hub`, `life-hub`, `product-studio`, `zh-scribe`, `tech-mentor`.

### 3. backup-openclaw
**Purpose:** Backup OpenClaw configurations, memories, and system files from remote servers.

**Covers:**
- Agent workspace configuration files (`AGENTS.md`, `MEMORY.md`, `SOUL.md`, etc.)
- Agent memory files (`memory/*.md`)
- System configuration files (`openclaw.json`, cron jobs, device pairing, etc.)
- Exclusion of sensitive secrets
- Recovery procedures via `scp`/`rsync`

**Note:** This skill documentation is in Chinese.

## Skill Document Format

Each skill follows this format:

```markdown
---
name: skill-name
description: One-line description of when to use this skill
---

# Skill Title

[Detailed documentation...]
```

## Usage

Skills are designed to be invoked by AI assistants when encountering relevant operational scenarios. The `description` field in frontmatter helps match skills to user requests.

## Development Conventions

- **File Naming:** Skill directories use kebab-case; skill files are always `SKILL.md`
- **Frontmatter:** YAML format with `name` and `description` fields
- **Language:** Most skills in English; `backup-openclaw` in Chinese
- **Content Style:** Operational runbooks with commands, troubleshooting, and checklists

## Related Systems

- **Remote Server:** Skills reference `admin@47.82.234.46` as the production OpenClaw host
- **Node Requirement:** OpenClaw requires Node.js >= 22.14.0
- **Primary Channels:** Telegram, Feishu (via `openclaw-lark` plugin)
- **Primary LLM Providers:** Google Gemini, MiniMax

## Getting Started

1. Read the relevant `SKILL.md` for the task at hand
2. Follow the procedures sequentially
3. Use the troubleshooting sections if issues arise
4. Always verify changes with health checks

---

*This file provides context for Qwen Code to understand and assist with the project. Keep it updated as new skills are added.*
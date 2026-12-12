# Archived: cursor-box-channel native marketplace plugin

- **Status**: Archived
- **Date**: 2026-12-12
- **Reason**: Owner retired the native Cursor/Claude/Codex marketplace plugin from `karlorz/agent-skills`. Content is preserved here for reference.

## Archived artifacts

Moved from `skills/cursor-box-channel/` with working-tree leaf-chat edits kept byte-for-byte:

- Nested skill: `skills/cursor-box-channel/SKILL.md`
- Marketplace manifests: `.claude-plugin/plugin.json`, `.codex-plugin/plugin.json`, `.cursor-plugin/plugin.json`
- MCP examples and readiness probe: `.mcp.json`, `mcp.json`, `codex-mcp.json`, `cursor-cli-mcp.example.json`, `scripts/check_readiness.py`
- Mac Leaf chat helpers: `scripts/grok-com-bot-leaf-chat.mjs`, `scripts/grok-com-bot-leaf-chat-ego.mjs`, and their tests
- Historical active-tree contract tests: `scripts/test-cursor-box-channel-plugin.sh`, `scripts/test-cursor-box-channel-readiness.sh` (paths still describe the former `skills/cursor-box-channel` layout)

## Not archived

`skills/cursor-box-channel-web/` remains an active skills-only ChatGPT package. It has no native MCP, Leaf chat helpers, or KEEP listing, and it talks to the hosted `karlorz/cursor-box-channel` service rather than this plugin tree.

Installed copies under `~/.cursor`, `~/.claude`, and `~/.grok` were not removed.

#!/usr/bin/env bash
# approval-desk-mcp marketplace, HTTP MCP env pin, first-run traps, and sanitization.
# Catalog/manifest inventory is covered by scripts/test-dev-loop-release-tooling.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_ROOT="$ROOT/skills/approval-desk-mcp"

python3 - "$ROOT" "$PLUGIN_ROOT" <<'PY'
import json
import re
import sys
from pathlib import Path

repo_root = Path(sys.argv[1])
root = Path(sys.argv[2])
expected_version = "0.1.0"
plugin_name = "approval-desk-mcp"

skill_path = root / "skills" / plugin_name / "SKILL.md"
readme_path = root / "README.md"
changelog_path = root / "CHANGELOG.md"
claude_manifest_path = root / ".claude-plugin" / "plugin.json"
codex_manifest_path = root / ".codex-plugin" / "plugin.json"
cursor_manifest_path = root / ".cursor-plugin" / "plugin.json"
mcp_path = root / ".mcp.json"
cursor_mcp_path = root / "mcp.json"
claude_marketplace_path = repo_root / ".claude-plugin" / "marketplace.json"
cursor_marketplace_path = repo_root / ".cursor-plugin" / "marketplace.json"
agents_marketplace_path = repo_root / ".agents" / "plugins" / "marketplace.json"

required = (
    skill_path,
    readme_path,
    changelog_path,
    claude_manifest_path,
    codex_manifest_path,
    cursor_manifest_path,
    mcp_path,
    cursor_mcp_path,
    claude_marketplace_path,
    cursor_marketplace_path,
    agents_marketplace_path,
)
texts = {}
for path in required:
    try:
        texts[path] = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        raise SystemExit(f"missing {path}") from None

if (root / "SKILL.md").exists():
    raise SystemExit(f"{root / 'SKILL.md'}: nested-only layout forbids a root SKILL.md")

for leftover in (
    root / "codex-mcp.json",
    root / "cursor-cli-mcp.example.json",
    root / "scripts",
):
    if leftover.exists():
        raise SystemExit(f"{leftover}: approval-desk-mcp must not ship a CLI wrapper or Codex URL pin")

# Nested skill frontmatter
skill_text = texts[skill_path]
if not skill_text.startswith("---\n"):
    raise SystemExit(f"{skill_path}: missing frontmatter")
end = skill_text.find("\n---", 4)
if end < 0:
    raise SystemExit(f"{skill_path}: missing frontmatter terminator")
fm = skill_text[4:end]
body = skill_text[end + 4 :]
if not re.search(r"^name:\s*approval-desk-mcp\s*$", fm, re.M):
    raise SystemExit(f"{skill_path}: frontmatter name must be approval-desk-mcp")
desc_match = re.search(r"^description:\s*(.+)$", fm, re.M)
if not desc_match:
    raise SystemExit(f"{skill_path}: missing description")
description = desc_match.group(1).strip().strip("\"'")
if len(description) > 220:
    raise SystemExit(f"{skill_path}: description is {len(description)} chars (max 220)")
if "v0.1.0:" in description:
    raise SystemExit(f"{skill_path}: description must not carry a release marker")

needles = (
    "$APPROVAL_DESK_URL",
    "$APPROVAL_DESK_TOKEN",
    "https://<your-approval-desk-host>/mcp",
    "error.data.code",
    "HTTP 200",
    "tools/list",
    "17",
    "approval:review",
    "approval:read",
    "**not** imply read",
    "decisionId",
    "D-001",
    'verdict: "APPROVE"',
    "digest",
    "supersedes the prior revision",
    '"arguments":{}',
    "invalid_params",
    "forbidden_scope",
    "Never approve",
    "cadenceBadge",
    "displayStatus",
    "idempotencyKey",
)
# Allow either compact JSON in curl or pretty-printed arguments: {}
if '"arguments":{}' not in body.replace(" ", "") and "arguments: {}" not in body:
    raise SystemExit(f"{skill_path}: must document approval_propose_item with arguments: {{}}")
for needle in needles:
    if needle == '"arguments":{}':
        continue
    if needle not in body and needle not in fm:
        raise SystemExit(f"{skill_path}: missing required guidance {needle!r}")

for method in ("initialize", "tools/list", "tools/call"):
    if method not in body:
        raise SystemExit(f"{skill_path}: missing JSON-RPC method example {method!r}")

# Manifests
claude_manifest = json.loads(texts[claude_manifest_path])
codex_manifest = json.loads(texts[codex_manifest_path])
cursor_manifest = json.loads(texts[cursor_manifest_path])
for label, manifest in (
    ("Claude", claude_manifest),
    ("Codex", codex_manifest),
    ("Cursor", cursor_manifest),
):
    if manifest.get("name") != plugin_name:
        raise SystemExit(f"{label} manifest name must be {plugin_name}")
    if manifest.get("version") != expected_version:
        raise SystemExit(f"{label} manifest version must be {expected_version}")
    if manifest.get("skills") != "./skills/":
        raise SystemExit(f"{label} manifest skills must be ./skills/")
    if "userConfig" in manifest:
        raise SystemExit(f"{label} manifest must not have userConfig")
    if "hooks" in manifest:
        raise SystemExit(f"{label} manifest must not expose Claude hooks")

if "mcpServers" in claude_manifest:
    raise SystemExit(f"{claude_manifest_path}: Claude manifest uses .mcp.json, not mcpServers")
if "mcpServers" in codex_manifest:
    raise SystemExit(f"{codex_manifest_path}: Codex overlay must omit mcpServers")
if cursor_manifest.get("mcpServers") != "./mcp.json":
    raise SystemExit(f"{cursor_manifest_path}: mcpServers must point to ./mcp.json")

codex_interface = codex_manifest.get("interface")
if not isinstance(codex_interface, dict):
    raise SystemExit(f"{codex_manifest_path}: interface must be an object")
if "omits mcpServers" not in codex_interface.get("longDescription", ""):
    raise SystemExit(f"{codex_manifest_path}: longDescription must say the overlay omits mcpServers")
if "APPROVAL_DESK_URL" not in codex_interface.get("longDescription", ""):
    raise SystemExit(f"{codex_manifest_path}: longDescription must name APPROVAL_DESK_URL")
if "APPROVAL_DESK_TOKEN" not in codex_interface.get("longDescription", ""):
    raise SystemExit(f"{codex_manifest_path}: longDescription must name APPROVAL_DESK_TOKEN")

# HTTP MCP configs: env-only, no private host, byte-identical shared files
expected_mcp = {
    "mcpServers": {
        "approval-desk-mcp": {
            "type": "http",
            "url": "${APPROVAL_DESK_URL}",
            "headers": {
                "Authorization": "Bearer ${APPROVAL_DESK_TOKEN}",
            },
        }
    }
}
mcp = json.loads(texts[mcp_path])
cursor_mcp = json.loads(texts[cursor_mcp_path])
if mcp != expected_mcp:
    raise SystemExit(f"{mcp_path}: expected env-only HTTP MCP {expected_mcp}")
if cursor_mcp != expected_mcp:
    raise SystemExit(f"{cursor_mcp_path}: must match .mcp.json env-only HTTP MCP")
if texts[mcp_path] != texts[cursor_mcp_path]:
    raise SystemExit(".mcp.json and mcp.json must be byte-identical")
for json_path in (mcp_path, cursor_mcp_path):
    server = json.loads(texts[json_path])["mcpServers"]["approval-desk-mcp"]
    for forbidden in ("command", "args", "env", "bearer_token_env_var"):
        if forbidden in server:
            raise SystemExit(f"{json_path}: server must not contain {forbidden!r}")

# Marketplace entries
claude_market = json.loads(texts[claude_marketplace_path])
claude_entry = next(
    (item for item in claude_market.get("plugins") or [] if item.get("name") == plugin_name),
    None,
)
if not claude_entry:
    raise SystemExit(f"{claude_marketplace_path}: {plugin_name} entry missing")
if claude_entry.get("version") != expected_version:
    raise SystemExit(f"{claude_marketplace_path}: version must be {expected_version}")
if claude_entry.get("source") != "./skills/approval-desk-mcp":
    raise SystemExit(f"{claude_marketplace_path}: source must be ./skills/approval-desk-mcp")
if claude_entry.get("description") != claude_manifest.get("description"):
    raise SystemExit(f"{claude_marketplace_path}: description must match Claude plugin.json")
if expected_version in claude_entry.get("description", ""):
    raise SystemExit(f"{claude_marketplace_path}: description must not contain {expected_version}")

cursor_market = json.loads(texts[cursor_marketplace_path])
if cursor_market.get("name") != "karlorz-agent-skills":
    raise SystemExit(f"{cursor_marketplace_path}: marketplace name must be karlorz-agent-skills")
cursor_entry = next(
    (item for item in cursor_market.get("plugins") or [] if item.get("name") == plugin_name),
    None,
)
if not cursor_entry:
    raise SystemExit(f"{cursor_marketplace_path}: {plugin_name} entry missing")
if cursor_entry.get("source") != "skills/approval-desk-mcp":
    raise SystemExit(f"{cursor_marketplace_path}: source must be skills/approval-desk-mcp")

agents_market = json.loads(texts[agents_marketplace_path])
agents_entry = next(
    (item for item in agents_market.get("plugins") or [] if item.get("name") == plugin_name),
    None,
)
if not agents_entry:
    raise SystemExit(f"{agents_marketplace_path}: {plugin_name} entry missing")
source = agents_entry.get("source") or {}
if source.get("path") != "./skills/approval-desk-mcp":
    raise SystemExit(f"{agents_marketplace_path}: source.path must be ./skills/approval-desk-mcp")

# README
readme = texts[readme_path]
for needle in (
    "claude plugin install approval-desk-mcp@karlorz-agent-skills",
    "codex plugin add approval-desk-mcp@karlorz-agent-skills",
    "$APPROVAL_DESK_URL",
    "$APPROVAL_DESK_TOKEN",
    "https://<your-approval-desk-host>/mcp",
    "Never print",
    "omits `mcpServers`",
):
    if needle not in readme:
        raise SystemExit(f"{readme_path}: missing {needle!r}")

# CHANGELOG heading matches version
changelog = texts[changelog_path]
heading = re.search(
    r"^## \[(?!Unreleased\])([^]]+)\] - (\d{4}-\d{2}-\d{2})$",
    changelog,
    re.MULTILINE,
)
if not heading:
    raise SystemExit(f"{changelog_path}: must contain a dated release heading")
if heading.group(1) != expected_version:
    raise SystemExit(f"{changelog_path}: latest release heading must match {expected_version}")

# Sanitization of the shipped plugin only (no private hosts, local paths, or tokens).
plugin_blob = "\n".join(
    path.read_text(encoding="utf-8")
    for path in sorted(root.rglob("*"))
    if path.is_file()
)
forbidden = (
    r"apps\.grok\.bot",
    r"/Users/",
    r"/home/",
    r"gsk_",
)
for pattern in forbidden:
    if re.search(pattern, plugin_blob):
        raise SystemExit(f"sanitization failed: forbidden pattern {pattern} in approval-desk-mcp files")
allowed_https = {
    "https://<your-approval-desk-host>/mcp",
    "https://github.com/karlorz/agent-skills",
    "https://keepachangelog.com/en/1.0.0/",
    "https://semver.org/spec/v2.0.0.html",
}
found_https = set(re.findall(r"https://[^\s\"'`)]+", plugin_blob))
unexpected_https = found_https - allowed_https
if unexpected_https:
    raise SystemExit(f"sanitization failed: unexpected https URL(s) {sorted(unexpected_https)}")
if re.search(r"Bearer (?!\$\{APPROVAL_DESK_TOKEN\}|\$APPROVAL_DESK_TOKEN)", plugin_blob):
    raise SystemExit("sanitization failed: Bearer header must use APPROVAL_DESK_TOKEN placeholder only")

print("test-approval-desk-mcp-plugin: all checks passed")
PY

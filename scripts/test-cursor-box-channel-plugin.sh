#!/usr/bin/env bash
# Cursor-box-channel-specific HTTP MCP pin, host manifests, companion skill, and secret scan.
# Catalog/manifest inventory is covered by scripts/test-dev-loop-release-tooling.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_ROOT="$ROOT/skills/cursor-box-channel"

python3 - "$PLUGIN_ROOT" <<'PY'
import json
import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
repo_root = root.parent.parent
mcp_path = root / ".mcp.json"
cursor_mcp_path = root / "mcp.json"
skill_path = root / "skills" / "cursor-box-channel" / "SKILL.md"
readme_path = root / "README.md"
manifest_path = root / ".claude-plugin" / "plugin.json"
cursor_manifest_path = root / ".cursor-plugin" / "plugin.json"
codex_manifest_path = root / ".codex-plugin" / "plugin.json"
codex_mcp_path = root / "codex-mcp.json"
example_path = root / "cursor-cli-mcp.example.json"
changelog_path = root / "CHANGELOG.md"
cursor_marketplace_path = repo_root / ".cursor-plugin" / "marketplace.json"
claude_marketplace_path = repo_root / ".claude-plugin" / "marketplace.json"
keep_skill_path = repo_root / "skills" / "cursor-github-marketplace-repin" / "skills" / "cursor-github-marketplace-repin" / "SKILL.md"
keep_default_path = repo_root / "skills" / "cursor-github-marketplace-repin" / "scripts" / "keep.default.json"

texts = {}
for path in (
    mcp_path,
    cursor_mcp_path,
    skill_path,
    readme_path,
    manifest_path,
    cursor_manifest_path,
    codex_manifest_path,
    codex_mcp_path,
    example_path,
    changelog_path,
    cursor_marketplace_path,
    claude_marketplace_path,
    keep_skill_path,
    keep_default_path,
):
    try:
        texts[path] = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        raise SystemExit(f"missing {path}") from None

production_url = "https://channel.termolo.com/mcp"
expected_shared_url = f"${{CURSOR_BOX_MCP_URL:-{production_url}}}"
expected_bearer = "Bearer ${CURSOR_BOX_MCP_TOKEN}"

# 1. Claude/Grok .mcp.json (allow URL override)
data = json.loads(texts[mcp_path])
servers = data.get("mcpServers")
if not isinstance(servers, dict) or set(servers.keys()) != {"cursor-box-channel"}:
    raise SystemExit(f"{mcp_path}: mcpServers must contain exactly one key: cursor-box-channel")
server = servers["cursor-box-channel"]
if server.get("type") != "http":
    raise SystemExit(f"{mcp_path}: type must be http")
if server.get("url") != expected_shared_url:
    raise SystemExit(f"{mcp_path}: url must be exactly {expected_shared_url}")
headers = server.get("headers")
if not isinstance(headers, dict) or headers.get("Authorization") != expected_bearer:
    raise SystemExit(f"{mcp_path}: headers.Authorization must be exactly {expected_bearer}")
if "bearer_token_env_var" in texts[mcp_path]:
    raise SystemExit(f"{mcp_path}: shared Claude/Grok config must keep header auth, not Codex fields")
for forbidden in ("command", "args", "env"):
    if forbidden in server:
        raise SystemExit(f"{mcp_path}: server must not contain {forbidden!r}")

# 2. Cursor-native mcp.json pin (no shell fallback)
cursor_mcp = json.loads(texts[cursor_mcp_path])
cursor_servers = cursor_mcp.get("mcpServers")
if not isinstance(cursor_servers, dict) or set(cursor_servers) != {"cursor-box-channel"}:
    raise SystemExit(f"{cursor_mcp_path}: must contain only server key cursor-box-channel")
cursor_server = cursor_servers["cursor-box-channel"]
if cursor_server.get("type") != "http":
    raise SystemExit(f"{cursor_mcp_path}: type must be http")
if cursor_server.get("url") != production_url:
    raise SystemExit(f"{cursor_mcp_path}: must pin {production_url}")
if (cursor_server.get("headers") or {}).get("Authorization") != expected_bearer:
    raise SystemExit(f"{cursor_mcp_path}: must interpolate CURSOR_BOX_MCP_TOKEN")
if "bearer_token_env_var" in texts[cursor_mcp_path]:
    raise SystemExit(f"{cursor_mcp_path}: Cursor-native config must keep header auth, not Codex fields")
for forbidden in ("command", "args", "env"):
    if forbidden in cursor_server:
        raise SystemExit(f"{cursor_mcp_path}: server must not contain {forbidden!r}")
if "${CURSOR_BOX_MCP_URL" in texts[cursor_mcp_path]:
    raise SystemExit(f"{cursor_mcp_path}: Cursor-native pin must not use a URL fallback")

# 3. Example config
ex = json.loads(texts[example_path])
ex_servers = ex.get("mcpServers")
if not isinstance(ex_servers, dict) or set(ex_servers.keys()) != {"cursor-box-channel"}:
    raise SystemExit(f"{example_path}: mcpServers must contain exactly one key: cursor-box-channel")
ex_server = ex_servers["cursor-box-channel"]
if ex_server.get("type") != "http":
    raise SystemExit(f"{example_path}: type must be http")
if ex_server.get("url") != production_url:
    raise SystemExit(f"{example_path}: url must be exactly {production_url}")
ex_headers = ex_server.get("headers")
if not isinstance(ex_headers, dict) or ex_headers.get("Authorization") != expected_bearer:
    raise SystemExit(f"{example_path}: headers.Authorization must be exactly {expected_bearer}")
for forbidden in ("command", "args", "env"):
    if forbidden in ex_server:
        raise SystemExit(f"{example_path}: server must not contain {forbidden!r}")

# 4. Host manifests
claude_manifest = json.loads(texts[manifest_path])
cursor_manifest = json.loads(texts[cursor_manifest_path])
codex_manifest = json.loads(texts[codex_manifest_path])
expected_version = claude_manifest.get("version")
if expected_version != "0.3.21":
    raise SystemExit(f"{manifest_path}: version must be 0.3.21")
if cursor_manifest.get("version") != expected_version:
    raise SystemExit(f"{cursor_manifest_path}: version must match Claude manifest")
if codex_manifest.get("version") != expected_version:
    raise SystemExit(f"{codex_manifest_path}: version must match Claude manifest")

if claude_manifest.get("name") != "cursor-box-channel":
    raise SystemExit(f"{manifest_path}: name must be cursor-box-channel")
manifest_desc = claude_manifest.get("description", "")
if "HTTP" not in manifest_desc and "http" not in manifest_desc:
    raise SystemExit(f"{manifest_path}: description must mention HTTP MCP")
if "stdio" in manifest_desc.lower() or "daemon" in manifest_desc.lower():
    raise SystemExit(f"{manifest_path}: description must not mention stdio/daemon as default")

if cursor_manifest.get("name") != "cursor-box-channel":
    raise SystemExit(f"{cursor_manifest_path}: name must be cursor-box-channel")
if cursor_manifest.get("author", {}).get("name") != "karlorz":
    raise SystemExit(f"{cursor_manifest_path}: author must be karlorz")
if cursor_manifest.get("repository") != "https://github.com/karlorz/agent-skills":
    raise SystemExit(f"{cursor_manifest_path}: repository must be https://github.com/karlorz/agent-skills")
if cursor_manifest.get("mcpServers") != "./mcp.json":
    raise SystemExit(f"{cursor_manifest_path}: mcpServers must point to ./mcp.json")
if cursor_manifest.get("skills") != "./skills/":
    raise SystemExit(f"{cursor_manifest_path}: skills must be ./skills/")
variables = cursor_manifest.get("variables")
if not isinstance(variables, dict) or variables.get("type") != "object":
    raise SystemExit(f"{cursor_manifest_path}: variables must be an object schema")
required = variables.get("required")
if not isinstance(required, list) or "CURSOR_BOX_MCP_TOKEN" not in required:
    raise SystemExit(f"{cursor_manifest_path}: CURSOR_BOX_MCP_TOKEN must be required")
properties = variables.get("properties")
if not isinstance(properties, dict) or "CURSOR_BOX_MCP_TOKEN" not in properties:
    raise SystemExit(f"{cursor_manifest_path}: token variable property missing")

# Codex reads mcpServers natively; the manifest points at the dedicated Codex file.
if codex_manifest.get("mcpServers") != "./codex-mcp.json":
    raise SystemExit(f"{codex_manifest_path}: mcpServers must point to ./codex-mcp.json")
inline_native = {"type", "url", "headers", "bearer_token_env_var"} & set(codex_manifest)
if inline_native:
    raise SystemExit(
        f"{codex_manifest_path}: native fields belong in codex-mcp.json, not the manifest: "
        f"{sorted(inline_native)}"
    )
codex_interface = codex_manifest.get("interface")
if not isinstance(codex_interface, dict):
    raise SystemExit(f"{codex_manifest_path}: interface must be an object")
if codex_interface.get("displayName") != "Cursor Box Channel":
    raise SystemExit(f"{codex_manifest_path}: interface.displayName must be Cursor Box Channel")
long_desc = codex_interface.get("longDescription", "")
for required in (
    "CURSOR_BOX_MCP_TOKEN",
    "bearer_token_env_var",
    production_url,
    "fresh session",
    "Create MCP plugin",
    "OAuth",
    "desktop-only",
):
    if required not in long_desc:
        raise SystemExit(f"{codex_manifest_path}: longDescription must mention {required!r}")
if "omits mcpServers" in long_desc or "auto-wire" in long_desc:
    raise SystemExit(
        f"{codex_manifest_path}: longDescription must not claim mcpServers is omitted or MCP is not wired"
    )

codex_mcp = json.loads(texts[codex_mcp_path])
expected_codex_mcp = {
    "mcpServers": {
        "cursor-box-channel": {
            "type": "http",
            "url": production_url,
            "bearer_token_env_var": "CURSOR_BOX_MCP_TOKEN",
        }
    }
}
if codex_mcp != expected_codex_mcp:
    raise SystemExit(f"{codex_mcp_path}: expected native HTTP configuration {expected_codex_mcp}")

# 5. CHANGELOG
changelog_text = texts[changelog_path]
if "## [0.3.20]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.20")
if "## [0.3.19]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.19")
if "## [0.3.18]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.18")
if "## [0.3.17]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.17")
if "## [0.3.16]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.16")
if "## [0.3.15]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.15")
if "## [0.3.14]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.14")
if "## [0.3.13]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must retain 0.3.13 Codex overlay change")
if "## [0.3.12]" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain 0.3.12")
for helper_name in ("grok-com-bot-leaf-chat.mjs", "grok-com-bot-leaf-chat-ego.mjs"):
    if not (root / "scripts" / helper_name).is_file():
        raise SystemExit(f"missing Leaf chat helper: {helper_name}")
ego_helper = (root / "scripts" / "grok-com-bot-leaf-chat-ego.mjs").read_text(encoding="utf-8")
if "inspectPageExpression" not in ego_helper:
    raise SystemExit("Ego helper must serialize inspectPageExpression into the page")
if "page.evaluate(inspectPage" in ego_helper:
    raise SystemExit("Ego helper must not pass inspectPage into page.evaluate")
if "process.stdout.write(marker" not in ego_helper:
    raise SystemExit("Ego helper must emit the marker on process.stdout")
if "console.log(marker" in ego_helper:
    raise SystemExit("Ego helper must not emit the marker with console.log")
if "task.finish({ keep" not in ego_helper:
    raise SystemExit("Ego helper must finish({ keep: [page] }) at end of turn")
if "handOff" in ego_helper:
    raise SystemExit("Ego helper must not handOff(); that leaves Need your action")
if "page.close" in ego_helper:
    raise SystemExit("Ego helper must not page.close")
for needle in ("ego-browser", "scripts/grok-com-bot-leaf-chat-ego.mjs", "BROWSER_AUTOMATION=playwright-cli", "ego_not_running"):
    if needle not in texts[skill_path] or needle not in texts[readme_path]:
        raise SystemExit(f"Ego Leaf chat contract missing: {needle}")
for needle in ("## Leaf chat", "scripts/grok-com-bot-leaf-chat.mjs", "One writer per turn", "box-only", "Lost ask response", "/home/box/agent-data/workflows/cursor-box-channel/SKILL.md", "new macos Grok session"):
    if needle not in texts[skill_path]:
        raise SystemExit(f"Leaf chat contract missing: {needle}")
if "## [0.3.10] - 2026-09-28" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.10] - 2026-09-28")
if "## [0.3.9] - 2026-09-27" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.9] - 2026-09-27")
if "## [0.3.8] - 2026-09-27" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.8] - 2026-09-27")
if "## [0.3.7] - 2026-09-20" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.7] - 2026-09-20")
if "## [0.3.6] - 2026-09-19" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.6] - 2026-09-19")
if "## [0.3.5] - 2026-09-19" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.5] - 2026-09-19")
if "## [0.3.4] - 2026-09-19" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.4] - 2026-09-19")
if "## [0.3.3] - 2026-09-19" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.3] - 2026-09-19")
if "## [0.3.2] - 2026-09-04" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.2] - 2026-09-04")
if "## [0.3.1] - 2026-08-30" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.1] - 2026-08-30")
if "## [0.3.0] - 2026-08-30" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.3.0] - 2026-08-30")
if "## [0.2.0] - 2026-08-30" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must contain ## [0.2.0] - 2026-08-30")
if "0.1.0" not in changelog_text or "2026-08-24" not in changelog_text:
    raise SystemExit(f"{changelog_path}: must keep the 0.1.0 release note")

# Generic web and Mac Leaf chat routing must not spawn the CDP worker.
playwright_skill = (repo_root / "skills/playwright-cli/skills/playwright-cli/SKILL.md").read_text()
worker_text = (repo_root / "skills/playwright-cli/agents/browser-worker.md").read_text()
for needle in ("Generic website automation", "ego-browser", "Leaf chat prefers its Ego helper", "BROWSER_AUTOMATION=playwright-cli", "Peerd queue-wake"):
    if needle not in playwright_skill:
        raise SystemExit(f"Playwright routing contract missing: {needle}")
if "description: Spawn only for chrome-debug CDP work" not in worker_text:
    raise SystemExit("browser-worker must route only chrome-debug CDP work")
if "Ego Leaf chat stay on `/ego-browser` in the orchestrator" not in worker_text:
    raise SystemExit("browser-worker must keep Ego Leaf chat in the orchestrator")

# 6. SKILL.md
skill_text = texts[skill_path]
if not skill_text.startswith("---\n"):
    raise SystemExit(f"{skill_path}: missing frontmatter")
end = skill_text.find("\n---", 4)
if end < 0:
    raise SystemExit(f"{skill_path}: missing frontmatter terminator")
fm = skill_text[4:end]
body = skill_text[end + 4 :]
if not re.search(r"^name:\s*cursor-box-channel\s*$", fm, re.M):
    raise SystemExit(f"{skill_path}: name must be cursor-box-channel")
if "This skill should be used when" not in fm:
    raise SystemExit(f"{skill_path}: description must use third-person trigger")
for tool in ("ask", "list_replies", "heartbeat", "claim", "reply"):
    if tool not in body:
        raise SystemExit(f"{skill_path}: missing tool {tool}")
if "CURSOR_BOX_MCP_TOKEN" not in body:
    raise SystemExit(f"{skill_path}: must mention CURSOR_BOX_MCP_TOKEN")
if production_url not in body:
    raise SystemExit(f"{skill_path}: must mention {production_url}")
if "attended-only" not in body.lower() and "attended only" not in body.lower():
    raise SystemExit(f"{skill_path}: must mention attended-only")
if "HTTP" not in body and "http" not in body:
    raise SystemExit(f"{skill_path}: must mention HTTP MCP")
if "first-run" not in body.lower() and "first run" not in body.lower():
    raise SystemExit(f"{skill_path}: must mention first-run setup")
if "karlorz/cursor-box-channel" not in body:
    raise SystemExit(f"{skill_path}: must reference karlorz/cursor-box-channel repo")
if "https://channel.termolo.com/console" not in body:
    raise SystemExit(f"{skill_path}: must mention https://channel.termolo.com/console")
if "stdio (default)" in body.lower() or "via stdio mcp" in body.lower():
    raise SystemExit(f"{skill_path}: must not present stdio as default")
if "claim_lease_expired" not in body:
    raise SystemExit(f"{skill_path}: must mention claim_lease_expired")
if "final:false" not in body:
    raise SystemExit(f"{skill_path}: must mention final:false")
if "not the answer" not in body.lower():
    raise SystemExit(f"{skill_path}: must mention hold / final:false is not the answer")
if "cursor-box-close" not in body:
    raise SystemExit(f"{skill_path}: must mention cursor-box-close")
if "http://127.0.0.1:19222" not in body or "9223–9478" not in body:
    raise SystemExit(f"{skill_path}: must document the isolated box CDP tunnel and reserved sandbox ports")
if "http://127.0.0.1:9223" in body:
    raise SystemExit(f"{skill_path}: must not use the reserved sandbox port for box CDP")
if "GATEWAY_URL" not in body or "GATEWAY_TOKEN" not in body:
    raise SystemExit(f"{skill_path}: must mention GATEWAY_URL and GATEWAY_TOKEN")
if "never argv" not in body.lower():
    raise SystemExit(f"{skill_path}: must say GATEWAY_URL/GATEWAY_TOKEN are never argv")
if "same job" not in body.lower():
    raise SystemExit(f"{skill_path}: must CLOSE until final:true in the same job")
if "wait_seconds" not in body or "**15**" not in body:
    raise SystemExit(f"{skill_path}: must keep wait_seconds maximum 15")
if "end the turn" in body.lower() or "let the next turn" in body.lower():
    raise SystemExit(f"{skill_path}: must not tell the coordinator to end the turn for an operator poll")
if "200 means the run started" not in body.lower():
    raise SystemExit(f"{skill_path}: must keep official Grok Bot routine webhook 200=started")
if "check_readiness.py" not in body:
    raise SystemExit(f"{skill_path}: must mention check_readiness.py")
if "headless_oauth_loopback" not in body:
    raise SystemExit(f"{skill_path}: must mention headless_oauth_loopback")
if "leftover_stdio_config" not in body:
    raise SystemExit(f"{skill_path}: must mention leftover_stdio_config")
if "operator browser" not in body.lower():
    raise SystemExit(f"{skill_path}: must frame operator browser vs this-host loopback")
if "headed vs headless is not the discriminator" not in body.lower():
    raise SystemExit(f"{skill_path}: must state headed vs headless is not the discriminator")
if "codex-mcp.json" not in body or "bearer_token_env_var" not in body:
    raise SystemExit(f"{skill_path}: must document Codex codex-mcp.json bearer_token_env_var")
if "fresh session" not in body:
    raise SystemExit(f"{skill_path}: must require a fresh Codex session after a token change")
if "omits mcpServers" in body or "does not auto-wire" in body:
    raise SystemExit(
        f"{skill_path}: must not claim the Codex overlay omits mcpServers or does not auto-wire"
    )
if "skills-available" not in body:
    raise SystemExit(f"{skill_path}: must say ChatGPT GitHub import is skills-available")
if "desktop-only" not in body:
    raise SystemExit(f"{skill_path}: must note the possible desktop-only GitHub import label")
if len(skill_text.split()) > 1500:
    raise SystemExit(f"{skill_path}: too long ({len(skill_text.split())} words > 1500)")

# 7. README
readme_text = texts[readme_path]
if "karlorz-agent-skills" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention karlorz-agent-skills")
if "CURSOR_BOX_MCP_TOKEN" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention CURSOR_BOX_MCP_TOKEN")
if "MCP_HTTP_TOKEN" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention sidecar MCP_HTTP_TOKEN")
if production_url not in readme_text:
    raise SystemExit(f"{readme_path}: must document {production_url}")
if "Plugins" not in readme_text or "Configure" not in readme_text:
    raise SystemExit(f"{readme_path}: Cursor instructions must use Plugins -> Configure")
if "attended-only" not in readme_text.lower() and "attended only" not in readme_text.lower():
    raise SystemExit(f"{readme_path}: must mention attended-only")
if "Bearer" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention Bearer required")
if "karlorz/cursor-box-channel" not in readme_text:
    raise SystemExit(f"{readme_path}: must reference karlorz/cursor-box-channel repo")
if "agent mcp list" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention agent mcp list diagnostic note")
if "does not write" not in readme_text.lower():
    raise SystemExit(f"{readme_path}: must note plugin install does not write ~/.cursor/mcp.json")
if "https://channel.termolo.com/console" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention https://channel.termolo.com/console")
if "check_readiness.py" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention check_readiness.py")
if "headless_oauth_loopback" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention headless_oauth_loopback")
if "leftover_stdio_config" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention leftover_stdio_config")
if "headed vs headless is not the discriminator" not in readme_text.lower():
    raise SystemExit(f"{readme_path}: must state headed vs headless is not the discriminator")
if "still shadows" not in readme_text:
    raise SystemExit(f"{readme_path}: must state leftover stdio command= still shadows marketplace HTTP")
if "never writes `config.toml`" not in readme_text and "never writes config.toml" not in readme_text:
    raise SystemExit(f"{readme_path}: must state the probe never writes config.toml")
if "codex-mcp.json" not in readme_text or "bearer_token_env_var" not in readme_text:
    raise SystemExit(f"{readme_path}: must document Codex codex-mcp.json bearer_token_env_var")
if "fresh session" not in readme_text:
    raise SystemExit(f"{readme_path}: must require a fresh Codex session after a token change")
if "omits `mcpServers`" in readme_text or "does not auto-wire MCP" in readme_text:
    raise SystemExit(
        f"{readme_path}: must not claim the Codex overlay omits mcpServers or does not auto-wire"
    )
if "skills-available" not in readme_text:
    raise SystemExit(f"{readme_path}: must say ChatGPT GitHub import is skills-available")
if "Create MCP plugin" not in readme_text:
    raise SystemExit(f"{readme_path}: must mention ChatGPT Create MCP plugin")
if "desktop-only" not in readme_text:
    raise SystemExit(f"{readme_path}: must note the possible desktop-only GitHub import label")

# 8. Cursor catalog + KEEP list
cursor_marketplace = json.loads(texts[cursor_marketplace_path])
entries = cursor_marketplace.get("plugins")
if not isinstance(entries, list):
    raise SystemExit(f"{cursor_marketplace_path}: plugins must be an array")
cursor_entry = next((item for item in entries if item.get("name") == "cursor-box-channel"), None)
if not cursor_entry:
    raise SystemExit(f"{cursor_marketplace_path}: cursor-box-channel entry missing")
if cursor_entry.get("source") != "skills/cursor-box-channel":
    raise SystemExit(f"{cursor_marketplace_path}: source must be skills/cursor-box-channel")
claude_marketplace = json.loads(texts[claude_marketplace_path])
claude_entries = claude_marketplace.get("plugins")
if not isinstance(claude_entries, list):
    raise SystemExit(f"{claude_marketplace_path}: plugins must be an array")
claude_entry = next((item for item in claude_entries if item.get("name") == "cursor-box-channel"), None)
if not claude_entry:
    raise SystemExit(f"{claude_marketplace_path}: cursor-box-channel entry missing")
if claude_entry.get("source") != "./skills/cursor-box-channel":
    raise SystemExit(f"{claude_marketplace_path}: source must be ./skills/cursor-box-channel")
if claude_entry.get("version") != expected_version:
    raise SystemExit(f"{claude_marketplace_path}: version must match Claude manifest {expected_version}")

keep_skill = texts[keep_skill_path]
if "`grok-search`, `deep-research`, `cursor-box-channel`" not in keep_skill:
    raise SystemExit(f"{keep_skill_path}: KEEP table must list grok-search, deep-research, cursor-box-channel")
if "cursor-box-channel@karlorz-agent-skills" not in keep_skill:
    raise SystemExit(f"{keep_skill_path}: KEEP install commands must include cursor-box-channel@karlorz-agent-skills")
keep_default = texts[keep_default_path]
if "cursor-box-channel@karlorz-agent-skills" not in keep_default:
    raise SystemExit(f"{keep_default_path}: KEEP list must include cursor-box-channel@karlorz-agent-skills")

# 9. Secret scan — placeholders only, no live tokens
blob = "".join(
    texts[p]
    for p in (
        manifest_path,
        cursor_manifest_path,
        codex_manifest_path,
        codex_mcp_path,
        mcp_path,
        cursor_mcp_path,
        skill_path,
        readme_path,
        example_path,
        changelog_path,
        cursor_marketplace_path,
        claude_marketplace_path,
    )
)
allowed_bearer = expected_bearer
allowed_shared_url = expected_shared_url
allowed_prod = production_url
scanned = (
    blob.replace(allowed_bearer, "")
    .replace(allowed_shared_url, "")
    .replace(allowed_prod, "")
    .replace("https://channel.termolo.com/console", "")
    .replace("Bearer token", "")
    .replace("origin Bearer", "")
    .replace("required origin Bearer", "")
    .replace("Bearer is", "")
    .replace("Bearer required", "")
    .replace("Bearer <key>", "")
    .replace("Bearer wake", "")
    .replace("Bearer key", "")
    .replace("primary Bearer", "")
)
for needle in ("100.76.134.104", "18742", "18743", "search.karldigi.dev", "code.guda.studio", "gsk_", "tvly-", "Bearer "):
    if needle in scanned:
        raise SystemExit(f"forbidden token {needle!r} in cursor-box-channel plugin files")
if re.search(r"Bearer [A-Za-z0-9_\-]{16,}", blob):
    raise SystemExit("live bearer token must not appear in plugin files")
PY

printf 'test-cursor-box-channel-plugin: all checks passed\n'

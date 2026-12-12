# cursor-box-channel

Thin marketplace plugin for cursor-box-channel. Marketplace install is HTTP Streamable MCP at `https://channel.termolo.com/mcp` with a required origin Bearer.

Optional read-only audit UI: `https://channel.termolo.com/console` (Cloudflare Access). This plugin is a wrapper around that live URL, not a second dashboard.

SKILL.md is a thin wrap (routing enum + tool names). Runbook, issue guide, and LaunchAgent leftover stay in the wiki.

The tracked `skills/cursor-box-channel/SKILL.md` is the Mac/Cursor source for Queue wake and Leaf chat guidance. Mac Leaf chat prefers `scripts/grok-com-bot-leaf-chat-ego.mjs` when `ego-browser` is on PATH unless `BROWSER_AUTOMATION=playwright-cli`; the Chrome helper `scripts/grok-com-bot-leaf-chat.mjs` remains available on local :9222. Both accept prompt stdin, press Enter once, require an empty composer and a new matching user-message, and write hash-only handoff receipts. Uncertain delivery or `logStatus: write_failed` never permits an automatic resend or a switch of browser. Missing Ego CLI returns `ego_not_running` without launching Chrome. After emit, `finish({ keep: [page] })` so the TaskSpace is released and the grok.com/bot tab stays.

Peerd Queue wake stays on chrome-debug CDP; box :19222 remains the reverse tunnel for messageId-only wakes. Grok Bot Agent chats on cursor-box load only `/home/box/agent-data/workflows/cursor-box-channel/SKILL.md`; keep that workflow queue-wake only and never copy Leaf chat or either Mac helper (including the Ego helper) there. A plugin cache manifest alone does not prove marketplace skill injection into Grok Bot. Existing chats do not hot-reload; a new macos Grok session loads the installed Leaf chat text.

## Install

From `karlorz-agent-skills`:

```bash
claude plugin install cursor-box-channel@karlorz-agent-skills
```

Cursor: install the plugin, then **Plugins → Configure** and enter `CURSOR_BOX_MCP_TOKEN`. Codex: `codex plugin add cursor-box-channel@karlorz-agent-skills`. The Codex package wires `codex-mcp.json` natively at the fixed production URL with `bearer_token_env_var: CURSOR_BOX_MCP_TOKEN`; export that token before launching Codex and start a fresh session after changing it. ChatGPT GitHub import of `cursor-box-channel-web` provides the skills-available package; the native `cursor-box-channel` card may be desktop-only. A person installs the web card, checks its actual label and fresh-chat tools, then separately approves retirement of an old card. The actual web import label remains unverified; importing skills grants no service access. Live ChatGPT tools still use person-outside-chat Admin Console **Plugins** → **Create MCP plugin** (some UIs say **Create as a plugin**) with URL `https://channel.termolo.com/mcp`. Hosted `/mcp` is Origin Bearer; ChatGPT web sends OAuth and no custom headers, so live ChatGPT MCP stays a later gateway change.

## Token (MCP only)

- Plugin client variable (pinned): `CURSOR_BOX_MCP_TOKEN`
- Sidecar server env: `MCP_HTTP_TOKEN`
- Operator sets the same secret in both places. Cursor/Codex docs may mention `${MCP_HTTP_TOKEN}` as an alias; the plugin variable name stays `CURSOR_BOX_MCP_TOKEN`.
- Never print a real token.
- The browser console does **not** use this bearer. Cloudflare Access on `/console*` is the gate. `/mcp` stays Bearer-only.

Claude/Grok default URL is `https://channel.termolo.com/mcp` (`CURSOR_BOX_MCP_URL` override). Cursor-native pins that URL.

## Audit console

Open `https://channel.termolo.com/console` after Access. Read-only: queue depth, replies, per-id message lookup. No claim, retry, dead-letter, or send. HTML never calls `/mcp`.

To print the URL (no tokens):

```bash
python3 "$PLUGIN_ROOT/scripts/open-console.py"
```

Leftover `cbc-admin` CLI in `karlorz/cursor-box-channel` is legacy; use this console for read-only audit. Do not ship a second dashboard or `httpd.py`.

## Attended-only

The queue waits if Grok Bot is closed. There is no grok CLI wrapper. Origin Bearer is required for `/mcp`.

The Mac launchd+stdio daemon still exists in `karlorz/cursor-box-channel`. Marketplace install does not use that stdio runner.

Plugin install does not write `~/.cursor/mcp.json`. `agent mcp list` inspects static `~/.cursor/mcp.json`, not plugin MCP. For headless `agent -p` without plugin flags, see `cursor-cli-mcp.example.json`.

Installed `.mcp.json` sends `Authorization: Bearer ${CURSOR_BOX_MCP_TOKEN}`. Grok skips OAuth when that header is present; a missing token is a 401. Headed vs headless is not the discriminator: `DISPLAY` / VNC on the SSH host is not the operator browser. `SSH_CONNECTION` / `SSH_TTY` is a hint. `scripts/check_readiness.py` warns `headless_oauth_loopback` when SSH is set and the token is unset. Leftover `[mcp_servers.cursor-box-channel]` `command=` in `~/.grok/config.toml` still shadows marketplace HTTP (`leftover_stdio_config`). The probe never writes `config.toml`.

## License

MIT

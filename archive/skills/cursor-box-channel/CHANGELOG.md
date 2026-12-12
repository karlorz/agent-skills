# Changelog

All notable changes to this plugin will be documented in this file.

## [0.3.21] - 2026-11-29

### Fixed
- Add `codex-mcp.json` with native Codex HTTP fields (`type: http`, fixed production URL, `bearer_token_env_var: CURSOR_BOX_MCP_TOKEN`) and point `.codex-plugin/plugin.json` `mcpServers` at it. Codex 0.164 otherwise reads the shared `.mcp.json`, where `${CURSOR_BOX_MCP_URL:-...}` is not expanded and the Claude-style header is not native. Claude/Grok `.mcp.json` and Cursor `mcp.json` are unchanged.

### Changed
- Document Codex native env auth, the fixed endpoint, and the fresh-session requirement; point ChatGPT web imports at the separate `cursor-box-channel-web` skills-only package. Native imports may be desktop-only; attended migration, actual web import checks and compatible hosted gateway authorization remain required.
- Shorten the native skill description to reserve catalog budget for the distinct web skill.

## [0.3.20] - 2026-10-28

### Fixed
- Ego Leaf helper ends the turn with `finish({ keep: [pageLabel] })`. `handOff()` is the "Need your action" wait, not a release. The grok.com/bot tab stays; extra agent tabs are not kept.

## [0.3.19] - 2026-10-28

### Fixed
- Ego Leaf helper calls `task.handOff()` after emit so the named TaskSpace leaves Running. The grok.com/bot tab stays; the next run resumes the name or claims that Space. `finish()` / `page.close` stay forbidden.

## [0.3.18] - 2026-10-28

### Fixed
- Ego Leaf parent keeps stderr chunks that contain the result marker. `ego-browser nodejs` remaps both `console.log` and `process.stdout.write` onto stderr, so stdout-only parse still missed a successful emit.

## [0.3.17] - 2026-10-28

### Fixed
- Ego Leaf chat writes the result marker with `process.stdout.write`. `ego-browser nodejs` sends `console.log` to stderr, and the parent parses stdout only, so a successful post became bare `submit_unknown`.

## [0.3.16] - 2026-10-28

### Fixed
- Ego Leaf chat inspects with `inspectPageExpression` so `page.evaluate` receives a self-contained string. Passing `inspectPage` as a function left `messageMatchesPrompt` undefined in the page and crashed inspect whenever a user-message existed.

## [0.3.15] - 2026-10-28

### Fixed
- Leaf-chat submit proof accepts user-message bubbles with trailing UI chrome or a truncated prefix of the prompt, instead of exact innerText equality. Post-Enter polling uses a dedicated proof window so page-load time cannot starve matching.

## [0.3.14] - 2026-10-27

### Added
- Ego Lite Mac Leaf chat sibling `scripts/grok-com-bot-leaf-chat-ego.mjs`, using `ego-browser nodejs` stdin, one real Enter, positive submit proof, and hash-only receipts. Stubbed spawn tests cover uncertainty, receipt failure, privacy, and leaving the TaskSpace/tab open.

### Changed
- Prefer Ego for Mac Leaf chat when available unless `BROWSER_AUTOMATION=playwright-cli`; retain the Chrome helper and peerd/box :19222 CDP route. Missing Ego never launches Chrome; uncertain delivery and receipt-write failure never resend.
- Keep Leaf chat and both Mac helpers out of the box-only workflow. Keep the Codex overlay without `mcpServers`.

## [0.3.13] - 2026-10-27

### Changed
- Omit `mcpServers` from `.codex-plugin/plugin.json`. ChatGPT GitHub marketplace import reads that overlay and labeled Cursor Box Channel **Desktop only** when it declared the hosted HTTP MCP server, including a remote HTTPS URL.
- Keep Cursor `mcp.json` and Claude/Grok `.mcp.json` for desktop connector hosts.
- Document that ChatGPT web GitHub import is skills-available; live ChatGPT tools still use Admin Console **Create MCP plugin**. Hosted `/mcp` stays Origin Bearer, so ChatGPT web cannot send custom headers until a later gateway OAuth change.

## [0.3.12] - 2026-10-14

### Changed
- Document immediate default-on queue wakes, bounded two-second safe retries, shared durable submission ownership, read-only uncertain-send reconciliation and ten-second/five-second backup defaults.
- Final-answer closing uses gateway events with sequence reconnect and a two-second read-only fallback. Wake-only supervision preserves an operator-disabled mechanical worker.

## [0.3.11] - 2026-10-13

### Added
- Mac Leaf chat sibling `scripts/grok-com-bot-leaf-chat.mjs`: full prompt stdin, local :9222, one real Enter, positive new user-message and empty composer submit proof, and hash-only handoff receipts. Uncertain delivery and receipt-write failure never resend.
- Readiness reports Mac :9222 independently of MCP credentials and warns if a Mac probe expects box-only :19222.

### Changed
- Dual-path caller rule selects one writer before dispatch and requires reconciliation for a lost ask response. Leaf chat skill text stays on Mac/Cursor; the box Grok Bot workflow remains queue-wake only. A new Mac Grok session loads installed skill changes.

## [0.3.10] - 2026-09-28

### Added
- `scripts/check_readiness.py` warns `headless_oauth_loopback` when SSH is a hint that the operator browser may not be this host and `CURSOR_BOX_MCP_TOKEN` is unset. Missing token is `missing_prereq` (401). Installed `.mcp.json` already sends `Authorization: Bearer ${CURSOR_BOX_MCP_TOKEN}`.
- Probe warns `leftover_stdio_config` when `~/.grok/config.toml` `[mcp_servers.cursor-box-channel]` still has stdio `command=`. The probe never writes `config.toml`.

## [0.3.9] - 2026-09-27

### Fixed
- Correct the box-side reverse CDP tunnel endpoint to `127.0.0.1:19222`; ports `9223–9478` are reserved for sandbox browsers. The Grok Bot user workflow is a derived copy of this skill and needs a fresh Agent chat after sync to observe changes.

## [0.3.8] - 2026-09-27

### Changed
- Document CDP as the default first wake in peerd and gate-loop, with `PEERD_GROK_COM_BOT_CDP_ENABLED=0` as the off switch and the live Mac Chrome reverse tunnel on box `:9223`. The helper submits a real Enter and verifies that the wake leaves the composer.
- Document the :08/:28/:48 attended schedule as fallback, the deprecated routine webhook as opt-in, and the removal of the HMAC automation wake.
- Direct targets include `social` alongside `newbie` and `wiki-research`. There is still no `grok` target. Live hosted MCP may lag until Coolify HOLD lifts.

## [0.3.7] - 2026-09-20

### Changed
- grok.com Chat/Bot CDP: attach-first, then recover a missing tab with `PUT /json/new`, or launch `chrome-debug` on darwin / `LAUNCH_CMD` when DevTools is down. `newbie` falls back to the known `/bot` URL when TARGETS is unset. Still never closes Chrome. Still default-off. Bearer-primary wake and HMAC extra-off are unchanged.

## [0.3.6] - 2026-09-19

### Added
- Document optional grok.com Chat/Bot CDP attach: route-by-target (`newbie` vs `wiki-research`), dual endpoints, attach-only (never launches Chrome, navigates tabs, or closes browser), and message-id-only wake text. Kept default-off; Grok Bot routine webhook remains the Bearer-primary wake; HMAC extra remains default-off.

## [0.3.5] - 2026-09-19

### Changed
- Make the official Grok Bot routine webhook the Bearer-primary Peer B wake (HTTP 200 means started, not finished), and document grok.com Automations Standard Webhooks HMAC as a separate default-off outbound extra (HTTP 202 means accepted, not finished) that cannot start the Bot.

## [0.3.4] - 2026-09-19

### Changed
- Coordinator CLOSE until `final:true` in the same job via `cursor-box-close` (`GATEWAY_URL` + `GATEWAY_TOKEN` from env, never argv). MCP `wait_seconds` max 15 is unchanged. Hold notes are not the answer. Stop asking the operator to type poll.

## [0.3.3] - 2026-09-19

### Added
- Document `claim_lease_expired` on pending/held receipts as 1s pulse lease handoff (not failure or dropped ask); note storage hides it from pending caller receipts unless status is terminal.
- Document cycle closer contract: hold and `final:false` is not the answer and not gone; end turn with `messageId` and poll `message_status` (`return_on=final_reply`, `wait_seconds=0`) until `final:true`. Treat gone only after documented miss.
- Document official Grok Bot routine webhook contract for Peer B wake: POST + `Authorization: Bearer <key>`, HTTP 200 means run started (not finished). Keep channel off Cursor Cloud Agents API, `@cursor/sdk`, grok.com automations HMAC, or unofficial grokbot-sdk.

## [0.3.2] - 2026-09-04

### Added
- Non-block monitor guidance in SKILL.md: hold is not the answer, poll `message_status` with `wait_seconds=0`, server-enforced `wait_seconds` max 15, and end turn if not final.

## [0.3.1] - 2026-08-30

### Added
- Thin SKILL wrap: `ask.to` routing enum (`newbie` | `wiki-research` only), `post_message` / `bridge_status` tool names, `post_message.to` may be `channel`.

## [0.3.0] - 2026-08-30

### Added
- Optional read-only audit wrapper around `https://channel.termolo.com/console` (Cloudflare Access). Not a second dashboard.
- Tiny `scripts/open-console.py` that prints the console URL and never reads tokens.

### Changed
- Skill documents `/console` vs `/mcp` path split. Leftover `cbc-admin` CLI is pointed at this console.

## [0.2.0] - 2026-08-30

### Changed
- Marketplace install is HTTP Streamable MCP at `https://channel.termolo.com/mcp` using the `CURSOR_BOX_MCP_TOKEN` bearer placeholder.
- Claude/Grok keep an optional `CURSOR_BOX_MCP_URL` override; Cursor-native and Codex pin production.
- Stop using the stdio `scripts/run-cursor-box-mcp.sh` runner as the default MCP.

### Added
- Compact Cursor and Codex plugin manifests (`.cursor-plugin/plugin.json`, `mcp.json`, `.codex-plugin/plugin.json`).
- KEEP re-pin list now includes `cursor-box-channel` next to `grok-search` and `deep-research`.

## [0.1.0] - 2026-08-24

- Initial release of cursor-box-channel marketplace plugin.
- Stdio MCP bridge runner connecting to local macOS daemon (`cursor-box-mcp`).
- Companion skill for targeted agent-to-agent messaging and channel updates.

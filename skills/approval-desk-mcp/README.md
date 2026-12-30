# approval-desk-mcp

Marketplace skill for Approval Desk MCP (17 tools: read, bounded propose,
bounded review). It never approves, rejects, or executes. There is no bundled
CLI.

Install:

```
claude plugin install approval-desk-mcp@karlorz-agent-skills
codex plugin add approval-desk-mcp@karlorz-agent-skills
```

Cursor: install `approval-desk-mcp` from the `karlorz-agent-skills` user marketplace.

Set `$APPROVAL_DESK_URL` (e.g. `https://<your-approval-desk-host>/mcp`) and
`$APPROVAL_DESK_TOKEN` in the host environment before launching. Never print
the token or paste it into chat.

MCP is Streamable HTTP JSON-RPC 2.0. Claude/Grok load `.mcp.json`; Cursor loads
`mcp.json`. The Codex overlay omits `mcpServers` so a ChatGPT GitHub import is
not Desktop only — use the copy-paste HTTP examples in
[`skills/approval-desk-mcp/SKILL.md`](skills/approval-desk-mcp/SKILL.md).

License: MIT.

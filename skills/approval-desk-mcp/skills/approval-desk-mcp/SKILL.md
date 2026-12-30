---
name: approval-desk-mcp
description: Call Approval Desk MCP for reads, bounded proposals, supersessions, or review evidence. Never approve.
---

# Approval Desk MCP Client (17 tools — read / propose / review only)

Call the operator's Approval Desk MCP over Streamable HTTP JSON-RPC 2.0
(`POST $APPROVAL_DESK_URL`, typically `https://<your-approval-desk-host>/mcp`).
Use this skill to read pending decisions, progress, report inventories,
connector health, and audit trails, or to submit bounded status syncs,
proposals, supersessions, and review evidence.

There is no bundled CLI. Prefer host MCP tools when the connector is already
wired; otherwise use the copy-paste HTTP examples below.

## Environment

| Variable | Purpose |
|---|---|
| `$APPROVAL_DESK_URL` | MCP endpoint, e.g. `https://<your-approval-desk-host>/mcp` |
| `$APPROVAL_DESK_TOKEN` | This agent's own bearer token |

The operator issues a **per-agent** token. Export it in the process environment;
never paste it into chat, logs, or command output. Never reuse another agent's
token. Do not read server-side token maps or invent env names.

## Hard security rules

1. **No agent approvals or executions.** Never approve, reject, record an owner
   decision, or trigger live execution through MCP. Only the owner's
   authenticated browser session can record a choice. Recorded choices stay
   `recorded_not_executed` (`record_only`) until an explicit live GO.
2. **Least privilege.** Start new agents with `approval:read` only. Reviewers
   need **both** `approval:read` and `approval:review` — `approval:review` does
   **not** imply read, so a review-only token cannot load `revision` or
   `decisionId`. Proposers/syncers use `approval:read` + `approval:propose`.
   Out-of-scope calls fail closed with HTTP `403` and `forbidden_scope`.
3. **Server-derived actor, idempotency, CAS.** The server binds `agentId` and
   the idempotency namespace from the verified bearer token, never from
   caller-supplied strings. `idempotencyKey` is required only on
   `approval_propose_item` and `approval_add_review_note`. Keys are stored as
   `(stage, verifiedAgentId, key)` with **no tool name** — never reuse a key
   across tools; a replay returns the original result and will not raise
   `stale_revision`. Other bounded writes take no `idempotencyKey`;
   `approval_ingest_source_status` is idempotent by `(source, item_id,
   source_version)`. Pass `expectedRevision` when updating an existing
   correction card or proposed item. Treat HTTP `409` `stale_revision` as
   re-read-then-retry (`error.data.currentRevision` is attached). Never
   fabricate `observed_at`.
4. **Do not trust `status` alone.** A connector can keep `status: healthy`
   while `freshness` is `stale` and `displayStatus` is unknown/stale.
   `cadenceBadge` is recency only (how long since the last update); it is not
   a health signal. Report `displayStatus` + `freshness` + `cadenceBadge`
   together. Authenticated agents typically land in the `production` stage.

## Protocol traps

- Recommend `Content-Type: application/json` and `Accept: application/json`.
  Responses are JSON, not SSE. Omitting `Accept` is accepted; an `Accept` that
  includes none of `application/json`, `text/event-stream`, or `*/*` returns
  HTTP `406`. `GET`/`DELETE` return HTTP `405`. JSON-RPC notifications (no
  `id`) return HTTP `202`. Batch arrays are accepted.
- **Inspect the JSON-RPC body, not only HTTP status.** Only `403` and `409`
  (plus auth `401` / `406` / `405`) use HTTP error status. `400`
  (`invalid_params`, `invalid_lines`, `invalid_digest`, …), `404`
  (`not_found`, `unknown_tool`), and `429` (`item_limit`) return **HTTP 200**
  with `error.data.code`. A `200` is not success.
- **`tools/list` always returns all 17 tools**, regardless of token scopes.
  Listing a write tool does not mean you can call it; unauthorized calls
  return `403` `forbidden_scope`.
- All 8 bounded writes require `approval:propose`. `approval_add_review_note`
  requires `approval:review`. There is no `approve` / `reject` /
  `record_decision` / `execute` tool.

## Copy-paste HTTP examples

Never echo `$APPROVAL_DESK_TOKEN`. Stop if the variable is unset.

Unauthenticated fail-closed (expect HTTP `401`):

```bash
curl -sS -D - -o /tmp/approval-desk-unauth.json \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}' \
  "$APPROVAL_DESK_URL"
```

`initialize` (optional handshake):

```bash
curl -sS "$APPROVAL_DESK_URL" \
  -H "Authorization: Bearer $APPROVAL_DESK_TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"approval-desk-mcp","version":"0.1.0"}}}'
```

`tools/list` (expect 17 names; listing ≠ permission):

```bash
curl -sS "$APPROVAL_DESK_URL" \
  -H "Authorization: Bearer $APPROVAL_DESK_TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}'
```

Read-only `tools/call`:

```bash
curl -sS "$APPROVAL_DESK_URL" \
  -H "Authorization: Bearer $APPROVAL_DESK_TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"approval_list","arguments":{"view":"needs_decision"}}}'
```

Safe out-of-scope probe (does not create a card):

```bash
curl -sS "$APPROVAL_DESK_URL" \
  -H "Authorization: Bearer $APPROVAL_DESK_TOKEN" \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"approval_propose_item","arguments":{}}}'
```

- No `approval:propose` → HTTP `403` `forbidden_scope`.
- Has `approval:propose` → HTTP **200** with `error.data.code: "invalid_params"`
  (missing `idempotencyKey`). **Do not** send a fully populated propose payload
  as a smoke test; that would open a real card.

Error body (HTTP 200 still means failure):

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "error": {
    "code": -32602,
    "message": "Invalid params",
    "data": { "code": "invalid_params" }
  }
}
```

## Live MCP tools (17)

### Read-only (`approval:read` — 8)

- `list_decisions({})` — Canonical inbox items with kind, title, revision, counts.
- `approval_list({ state?, view?: "needs_decision" | "progress" | "receipts", since?, cursor?, limit? })` — Compact rows (`decisionId`, `revision`, title, state, deadline, `observedAt`). `state`: `proposed`, `recorded`, `superseded`, `expired`.
- `approval_get({ decisionId, displayId?, revision? })` — Full envelope (`approval-desk/v1`) with 5–7 plain-language lines, `evidenceRef`, `digest`, `execution: "not_executed"`. `decisionId` here also accepts a permanent `displayId` such as `D-001`.
- `approval_audit_trail({ decisionId?, displayId?, cursor?, limit? })` — Append-only events (`proposed`, `review_note`, `recorded`, `superseded`, `expired`).
- `approval_progress_summary({})` — Progress, state counts, source freshness, plans snapshot, `reportsCount`, `connectorHealth`, `mcpConnections`, `mcpWriteAudit`.
- `approval_reports_list({ category?, limit? })` — Report inventory metadata only (never holdings, balances, P&L, or secrets).
- `approval_get_morning_report({ slug? })` — Live morning/status report card.
- `approval_list_correction_cards({ cardId? })` — Correction/action cards and append-only audit events.

### Bounded writes (`approval:propose` — 8; never approve or execute)

- `approval_propose_item({ idempotencyKey, source, title, lines, evidenceRef, digest, deadline?, planRef?, expectedRevision?, decisionId?, schema?, kind?, goActionId?, go_action_id? })` — Create or update a proposed item. `kind`: `decision`, `progress`, or `manual_task`. Same `(verifiedAgentId, idempotencyKey)` replays the original. Already-superseded items return HTTP `409` and cannot be re-proposed. `digest` is a 64-char sha256 hex; the server does not compute it. **Updating an existing `decisionId` with a changed `digest` supersedes the prior revision** (it does not error). Pass the original `digest` for an in-place revision bump.
- `approval_supersede_decision({ decisionId, reason, displayId?, supersededBy? })` — Mark pending as `superseded`/archived. Never records owner approval or GO. No `idempotencyKey`.
- `approval_upsert_connector_health({ connectors })` — Replace connector rows. Each object needs `id`, `status`, `observed_at`, `next_step`, `source`; optional `name`, `summary`. Metadata and real `observed_at` only.
- `approval_upsert_fleet_snapshot({ observed_at, source, rows, summary?, items? })` — Persist a sanitized fleet snapshot for the morning report.
- `approval_upsert_progress_summary({ observed_at, source, label?, completed?, total?, status_note?, verified?, receipts? })` — Upsert progress receipts. Progress is computed from named receipts, never from a stored integer.
- `approval_ingest_source_status({ source, item_id, source_version, observed_at, status, receipt_ref?, owner? })` — Source-scoped ingest keyed by `(source, item_id)`. Same version is a no-op; older versions never overwrite; conflicting same-version payloads are flagged.
- `approval_upsert_morning_report({ slug, title, updatedAtSgt, kpis, sections, holds, footer, subtitle?, scope?, header? })` — Create or update the morning/status report card.
- `approval_upsert_correction_card({ id, title, current, nextStep, owner, primaryAction, statusLabel?, href?, hrefVerified?, tone?, sortOrder?, expectedRevision? })` — Create or update a correction card. Verified HTTPS links only; never fake local-path buttons.

### Bounded review (`approval:review` — 1)

- `approval_add_review_note({ idempotencyKey, decisionId, expectedRevision, reviewer, verdict: "APPROVE" | "CHANGES" | "UNKNOWN", artifactRef, artifactSha256, source? })` — Attach structured review evidence **without** changing decision state.
  - Use the durable `decisionId` from `approval_list` / `approval_get`. **Do not pass a display id (`D-001`)** — this tool does not resolve `displayId` and returns `not_found` (often as HTTP 200).
  - `reviewer` is a display label only. The audit actor is `<agent-id>` from the token.
  - `verdict: "APPROVE"` is review evidence only. It is **never** owner approval and **never** a live GO.

## Onboarding smoke test

1. Unauthenticated `POST` → HTTP `401`.
2. Authenticated `tools/list` → **17** tools and **no** `approve` / `reject` /
   `record_decision` / `execute`. Remember: 17 listed ≠ 17 callable.
3. Read-only calls: `approval_progress_summary`, `approval_list`
   (`view: "needs_decision"`), `approval_reports_list`, `approval_audit_trail`.
   Treat a JSON-RPC `error` as failure even when HTTP is 200.
4. Out-of-scope probe: `approval_propose_item` with `arguments: {}` (see
   above). Expect `403` or `invalid_params`; never a new card.
5. Report HTTP statuses **and** `error.data.code`, tool count,
   counts/freshness/`displayStatus`, a sanitization check, and errors.
   Never print the bearer token.

# Changelog

All notable changes to this package are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - 2026-12-30

- Add the initial public Approval Desk MCP skill (17 tools: read / propose / review only).
- Document Streamable HTTP JSON-RPC 2.0 with `$APPROVAL_DESK_URL` and `$APPROVAL_DESK_TOKEN`.
- Call out first-run traps: HTTP 200 JSON-RPC errors, unfiltered `tools/list`, independent scopes, durable `decisionId` for review notes, `verdict: "APPROVE"` as evidence only, digest-driven supersession, and `arguments: {}` smoke probes.

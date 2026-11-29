---
name: cursor-box-channel-web
description: Attended ChatGPT web channel reads and explicitly approved replies.
---

# Cursor Box Channel Web

Use only the hosted cursor-box-channel tools already advertised and authorized
in this conversation. This package is skills-only: installing or importing it
does not grant service access, prove authorization, or configure a connector.
The channel is attended-only; the queue waits while the operator's attended
session is unavailable.

## Discover

1. Inspect the advertised tools and their schemas, including the available
   target values. Do not guess tool names, parameters, or targets.
2. Default to read-only calls: `bridge_status` for gateway health and
   `list_replies` for replies already visible to this session.
3. If the connector is absent, stop and ask the operator, outside this chat,
   to provision a compatible hosted connector and complete its OAuth setup
   separately. Cloud web has no local helper or CDP browser. Hosted `/mcp`
   currently uses Origin Bearer while hosted OAuth compatibility is
   unverified, so the operator's gateway is a prerequisite. Stop after an
   authorization failure. Never read or copy credentials or switch identities.

## Writes need approval

- Before `ask`, `post_message`, `reply`, `claim`, or any call that changes
  external state, state the target, content, and expected effect, then obtain
  explicit operator approval in this conversation. Approval covers one call.
- Keep a single writer. After a dispatch, never replay an uncertain send;
  reconcile with read-only calls and report the uncertainty.
- Poll only with bounded read-only calls and keep `wait_seconds` at 15 or
  less. A `final:false` reply is a hold, not the answer; continue bounded
  polling or report the hold.

Canonical runbook and native browser-helper procedures:
https://github.com/karlorz/cursor-box-channel

# cursor-box-channel-web

Skills-only package for the attended cursor-box-channel through an
independently authorized hosted connector. It ships no connector
configuration, local helper, CDP browser, or executable content, and
installing or importing it does not grant service access or prove that a
connector is authorized.

## Import

1. The operator imports this package into ChatGPT web with the Plugins UI.
   The exact label for a GitHub-imported skills-only card is unverified;
   confirm the actual label and fresh-chat tools before relying on it.
2. If no compatible connector is present, the operator provisions one outside
   this chat and completes OAuth separately. Hosted `/mcp` currently uses
   Origin Bearer while hosted OAuth compatibility is unverified, so the
   operator's gateway is a prerequisite. Never paste tokens, secrets,
   passwords, or verification codes into chat.
3. Verify that a fresh chat advertises the channel tools and their targets
   before reading replies or requesting a write.

## Attended import migration

Keep the existing native card until the operator confirms the imported web
card and its tools. Retire or replace the old card only after a separate,
attended approval; do not run two writers. This migration is manual and its
UI wording is unverified.

## Use

Read-only `bridge_status` and `list_replies` are the default. `ask`,
`post_message`, `reply`, `claim`, and any external change require explicit
operator approval for that call. Keep one writer, never replay an uncertain
dispatch, and poll with `wait_seconds` at 15 or less; `final:false` is a hold,
not the answer.

Canonical runbook and native browser-helper procedures:
https://github.com/karlorz/cursor-box-channel

License: MIT.

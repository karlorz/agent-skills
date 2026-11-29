# grok-search-web

Skills-only package for ChatGPT web research through an independently
authorized hosted Grok Search connector. It ships no connector configuration
or executable content, and installing or importing it does not grant
service access or prove that a connector is authorized.

## Import

1. The operator imports this package into ChatGPT web with the Plugins UI.
   The exact label for a GitHub-imported skills-only card is unverified;
   confirm the actual label and fresh-chat tools before relying on it.
2. If no compatible connector is present, the operator provisions one outside
   this chat for `https://search.karldigi.dev/mcp` and completes OAuth
   separately. Never paste tokens, secrets, passwords, or verification codes
   into chat.
3. Verify that a fresh chat advertises `web_search` and `get_sources` before
   asking for research.

## Attended import migration

Keep the existing native connector until the operator confirms the imported
web card and its tools. Retire or replace the old card only after a separate,
attended approval; do not run two connectors as competing sources. This
migration is manual and its UI wording is unverified.

## Use

The skill uses only tools already advertised and authorized in the
conversation, cites sources from `get_sources`, and reports empty or
`upstream_error:` results as failures rather than "no results".

Production URL: `https://search.karldigi.dev/mcp`.

License: MIT.

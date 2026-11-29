---
name: grok-search-web
description: ChatGPT web research via authorized hosted Grok Search with sources.
---

# Grok Search Web

Use only the hosted Grok Search tools already advertised and authorized in this
conversation. This package is skills-only: installing or importing it does not
grant service access, prove authorization, or configure a connector.

## Availability

1. Inspect the tools advertised in this chat. Continue only when `web_search`
   is available; `get_sources` is required for citations.
2. `plan_intent`, `plan_complexity`, `plan_sub_query`, `plan_search_term`,
   `plan_tool_mapping`, and `plan_execution` are optional. Use only the plan
   tools the host advertises, in their documented order, before searching.
3. If compatible tools are absent, stop and ask the operator, outside this
   chat, to provision a compatible hosted connector for
   `https://search.karldigi.dev/mcp` and complete its OAuth setup separately.
   Stop after an authorization failure. Never read or copy credentials or
   switch identities. Do not create connector configuration.

## Search and cite

1. Run the advertised planning sequence when the host requires it.
2. Call `web_search` with the user's query.
3. Treat empty content, `upstream_error:`, or `upstream_empty:` as a failed
   search. A confirmed failure response permits one retry; never describe it
   as no results. An ambiguous transport failure stops for reconciliation
   without replaying the search.
4. When `web_search` returns a session id and non-empty content, call
   `get_sources` and cite each source by title and URL.
5. If the retry also fails, report the safe error and stop. Never invent
   sources or silently switch connectors.

Never ask for a token, secret, password, or verification code.

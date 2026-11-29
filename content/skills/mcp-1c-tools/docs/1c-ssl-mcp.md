# 1c-ssl-mcp — tool catalog

Search over the 1C Standard Subsystems Library (БСП/SSL) documentation and runtime observability.

> Load this file only if `1c-ssl-mcp` is actually exposed in the current session. The expanded surface below is published in the current images (since 27.09.2026); older images retain the `ssl_search(query)` contract. `tools/list` is authoritative.

## Search

`ssl_search` arguments, paging, cursors and `not_found` are in its tool description.

### Retrieval rules

1. Start with `detail="compact"`. A compact hit stays resolvable through its `doc_id`: `ssl_search(query=<same query>, doc_id=<id>, detail="full")` only when compact evidence is insufficient.
2. `ambiguous_name` returns candidates rather than choosing an overload. Refine by signature or fetch the desired `doc_id`.
3. A search that did not complete is an MCP tool error (`isError: true`) carrying the text it always carried — a failed lane, not an empty answer.

## Observability and plugins

`plugin_reload` mutates the live server behavior and invalidates generation-bound cursors. Call it only on an explicit operator request, never as part of routine search or troubleshooting. If derived-state hooks changed, a new index generation may be required before results are current. Degraded retrieval → `embedding_state` / `vector_store_state`; `session_state` only for transport/session diagnosis.

## Recommended workflow

1. `ssl_search(query=<exact symbol or Russian description>, detail="compact")`; follow `cursor` only when the task requires exhaustive results.
2. When `1c-ssl-mcp` is absent, fall back to code search (`1c-code-metadata-mcp`) and then repository search. Never invent a BSP API from memory.

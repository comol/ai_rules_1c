---
description: "1C Event Log (ЖР) and Tech Log (ТЖ, rphost_*.log) diagnostics — timeline & lock-wait correlation for exceptions, locks, deadlocks, slow SQL and logcfg.xml."
alwaysApply: false
category: quality
---

# Event Log (ЖР) and Tech Log (ТЖ) Analysis

Load when diagnosing production or test incidents from Event Log (`ЖурналРегистрации`), Tech Log (`ТехнологическийЖурнал`: `EXCP`, `TLOCK`, `TDEADLOCK`, `TTIMEOUT`, `DBMSSQL`, `CALL`, `SCALL`, `SDBL`), lock/deadlock traces, long server calls, background job failures, or HTTP service errors. For *writing* log entries, see `standards(name="logging-strategy")`.

## Investigation Workflow

1. **Classify the artifact:** identify whether the input is ЖР export, ТЖ fragment, DBMS/SQL trace, platform exception text, HTTP/web-client error, or a live `1c-data-mcp` log slice. Preserve exact timestamps, timezones, process IDs (`p:processName`), session IDs (`SessionID` / `t:connectID`), user, infobase, event kind, transaction ID, and correlation IDs.
2. **Build one ordered timeline:** align clocks/timezones across files before drawing causal conclusions.
3. **Separate root cause from cascade:** the **first** exception, lock wait, or timeout in a transaction usually triggers subsequent rollback / "Транзакция не активна" / retry noise. Trace backward to the first failure, not the last visible error.
4. **Extract code anchors:** pull module name, procedure name, line number, metadata object, HTTP path, or query text from the event (`Context=` in ТЖ, metadata/comment in ЖР).
5. **Map back to source via MCP:** locate the exact routine and metadata via `search_code`, `get_module_structure`, `get_object_dossier`, or `trace_call_chain`. Never diagnose from an event message alone without reading the corresponding code.
6. **Verify platform message semantics:** if the exact meaning of a platform error or lock event matters, confirm via `1C-docs-mcp` (`docsearch` / `its_help` → `fetch_its`).

## Event-Specific Evidence Checklist

- **Managed locks / deadlocks (`TLOCK`, `TDEADLOCK`, `TTIMEOUT`):** capture *both* waiter and holder (`WaitConnections`, lock space `Regions`, locked values, mode `Shared`/`Exclusive`, `Context` call stack, and elapsed wait time). Cross-check lock acquisition order against `standards(name="locks-and-transactions")`.
- **Slow queries (`DBMSSQL`, `DBPOSTGRS`, `SDBL`):** keep `Duration`, `Rows` / `RowsAffected`, normalized SQL/SDBL text, and `Context` together. Check missing indexes, virtual-table filters outside parameters, and unindexed temp tables (`query-design.md`).
- **Background jobs / HTTP services:** trace start → execution → exception → retry; check session user, separator context (`data-separation.md`), and `rphost` signature cache if the error is "Метод задания не найден" after refactoring.

## Recipe: Analyzing Tech Log (`rphost_*.log`)

When given a Tech Log directory or `rphost_*.log` / `<YYMMDDHH>.log` files from `rphost_<pid>/`, follow this streaming triage recipe instead of reading raw gigabytes into context:

1. **Bounded streaming and multiline framing:**
   - Walk newest `.log` files first with a hard read cap (e.g. up to 50 newest files / bounded byte budget) and strip leading UTF-8 BOM (`\uFEFF`) on line 1.
   - Start a new event only on `^\d{2}:\d{2}\.\d{4,6}-\d+,\w+,\d+` (`MM:SS.microsec-duration_microsec,EVENT,level,...`); append every subsequent non-matching line to the active event (`Context=`, `Sql=`, `planSQLText=` are multiline).
   - Parse comma-separated `Key=Value` properties respecting doubled quotes inside `'...'` or `"..."`.
   - **Duration unit trap:** event headers report duration in **microseconds** on 8.3 (`MM:SS.xxxxxx-duration`, `duration / 1e6` s; legacy 8.2 used 4 fractional digits in `0.1 ms`), while in `logcfg.xml` `<ge property="duration" value="..."/>` uses **0.1 ms (`1/10000` s)** (`1000 ms` = `10000`) and `<ge property="Durationus" value="..."/>` (exact casing, 8.3) uses **microseconds** (`1000 ms` = `1000000`).
   - **Priority retention:** keep high-severity zero-duration events (`TDEADLOCK`, `TTIMEOUT`, `EXCP`) ahead of slow `TLOCK` / SQL so long queries never evict 0-ms deadlocks or exceptions.
2. **Correlate Lock Wait Graph (`WaitConnections` → `t:connectID`):**
   - For each `TLOCK` / `TTIMEOUT`, record directed edges `waiter (t:connectID) -> blocker (each numeric ID in WaitConnections)`; for `TDEADLOCK`, extract cycle participants from `DeadlockConnectionList` / `DeadlockConnectionIntersections`.
   - Identify **root blockers** (connections blocking others without waiting themselves, ranked by victim count and total blocked seconds) and wait chains/cycles. Cross-reference each root blocker's `t:connectID` against concurrent `SDBL` / `DBMSSQL` / `DBPOSTGRS` / `TLOCK` events to recover its `Context` (`Module:line`) and SQL.
3. **Aggregate Top-N offenders (Contexts and SQL fingerprints):**
   - Scan `Context=` stack frames **bottom-up** to pick the innermost `Module : line` frame.
   - Normalize `Sql=` into a fingerprint before grouping: replace string literals with `'?'`, numeric literals with `?`, temp-table suffixes (`#tt12`, `pg_temp.tt12`) with `#ttN` / `pg_temp.ttN`, and collapse whitespace. Rank Top-N contexts and Top-N SQL fingerprints by cumulative duration (`count`, `totalSec`, `maxSec`).
4. **Extract DBMS tables and check `planSQLText` anti-patterns:**
   - Pull physical 1C table tokens (`_Document<N>`, `_Reference<N>`, `_AccumRg*<N>`, `_InfoRg*<N>`, `_AccRg*<N>`, `_CRg*<N>`, `_VT<N>`, `#tt<N>`, `pg_temp.tt<N>`) from `Sql=`, `Regions=`, and `planSQLText=` to map back to metadata objects.
   - Flag red patterns in `planSQLText=` / `pplan=`: `Seq Scan` / `Table Scan` (missing index or non-sargable predicate), full `Clustered Index Scan`, `Key Lookup` / `RID Lookup` (extra selected columns or missing covering index), `Nested Loop` combined with a scan (`O(N*M)` risk — isolate into a temp table with `ИНДЕКСИРОВАТЬ ПО`), and `Sort` / `External Sort` spilling to `disk`.
5. **Targeted `logcfg.xml` capture (when current logs lack evidence):**
   - Recommend a minimal, time-bounded `logcfg.xml` matching the suspected symptom and remind to remove it after reproduction so Tech Log does not fill disk:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<config xmlns="http://v8.1c.ru/v8/tech-log">
  <!-- Include <plansql/> only for slow SQL capture -->
  <plansql/>
  <log location="/var/log/1c/techlog" history="24">
    <!-- Locks preset: TLOCK, TTIMEOUT, TDEADLOCK -->
    <event><eq property="name" value="TLOCK"/></event>
    <event><eq property="name" value="TTIMEOUT"/></event>
    <event><eq property="name" value="TDEADLOCK"/></event>
    <!-- Slow SQL preset: duration in 0.1 ms units (10000 = 1 s) -->
    <event><eq property="name" value="DBMSSQL"/><ge property="duration" value="10000"/></event>
    <event><eq property="name" value="DBPOSTGRS"/><ge property="duration" value="10000"/></event>
    <event><eq property="name" value="SDBL"/><ge property="duration" value="10000"/></event>
    <!-- Exceptions preset -->
    <event><eq property="name" value="EXCP"/></event>
    <property name="all"/>
  </log>
</config>
```

## Output Shape

Report concisely:
1. **Timeline** of key causal events (with timestamps and session/process IDs).
2. **Root-cause hypothesis** backed by verbatim log lines and matched source paths (`Module.bsl:line`).
3. **Recommended fix or next targeted measurement** (e.g. exact `logcfg.xml` event filter if current logs lack `Context` or `TLOCK`).
4. **Missing evidence** — state explicitly when the provided log slice cannot prove the root cause. When the symptom is a wrong register balance, cost, or payroll figure rather than a pure log exception, follow `content/skills/1c-impact/docs/movement-diagnostics.md` (five-link trace, fact vs hypothesis, alternative-cause check).

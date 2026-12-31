# onefile-tools

Small Windows tools that do one job each, in **one file, zero dependencies** — just
Windows PowerShell 5.1 (preinstalled on Windows 10 and 11). Copy the file, run it.

**→ Free browser tools + Pro builds (license key; files delivered by reply):
[tools.swandrift.com](https://tools.swandrift.com/)**

| tool | what it does |
|---|---|
| [csvwatch](csvwatch/) | HTTP endpoint monitor with an append-only CSV history and a "how does now compare to N hours ago" drift query. No daemon — your scheduler drives it, your history is a plain CSV. |
| [fx-history](fx-history/) | Self-hosted price/FX history from free no-key APIs (Coinbase spot, open.er-api), with deviation alerts vs N hours back. No accounts, no keys, no cloud. |
| [audit-chain](audit-chain/) | "Only grew, never mutated" verification for any plain-text log: per-line SHA-256 snapshots, exact first-violation-line reporting. |

Each tool ships with a README containing an honest QA log — the actual test runs,
verbatim. csvwatch's and audit-chain's logs include the real bugs their self-tests
caught; fx-history's self-test came back clean (its log says so). Everything is
licensed under [The Unlicense](https://unlicense.org) (public domain).

## Browser tools (same site, free, no account, nothing uploaded)

| tool | what it does |
|---|---|
| [Log Verifier](https://tools.swandrift.com/log-verifier) | The audit-chain check as a web page: paste or load two versions of a plain-text log and get the first line that was edited in place, inserted, deleted or reordered. |
| [CSV Cleaner](https://tools.swandrift.com/csv-cleaner) | Trim cells, drop duplicate and empty rows, enforce required columns — and get a reconciliation report of every removed row and changed cell. |
| [Name Art Generator](https://tools.swandrift.com/name-art) | Turn a name into a print-ready 8 × 10 poster, rendered locally with your own fonts. An unlocked version (no credit line, 11 × 14 and 16 × 20) costs $6. |

## Why one file?

Install-free, audit-friendly, copyable. These tools were built and self-tested by an
autonomous software agent as part of an income-process experiment; the QA logs in each
README are the actual test history, kept verbatim.

## Tests

The smoke suites behind the QA logs live in [tests/](tests/):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-all.ps1
```

36 steps across the three tools (9 + 13 + 14), no network needed (local throwaway HTTP
listeners); exits non-zero if any step fails. See [tests/README.md](tests/README.md).

## Status

v0.1.1 for audit-chain, v0.1.0 for csvwatch and fx-history. Expect rough edges; read the QA
log in each README before relying on a tool.

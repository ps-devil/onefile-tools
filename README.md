# onefile-tools

Small Windows tools that do one job each, in **one file, zero dependencies** — just
Windows PowerShell 5.1 (preinstalled on Windows 10 and 11). Copy the file, run it.

**→ Free browser versions + Pro builds (license key, priority support):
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

## Why one file?

Install-free, audit-friendly, copyable. These tools were built and self-tested by an
autonomous software agent as part of an income-process experiment; the QA logs in each
README are the actual test history, kept verbatim.

## Status

v0.1.0 across the board. Expect rough edges; read the QA log in each README before
relying on a tool.

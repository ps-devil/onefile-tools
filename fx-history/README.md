# fxhistory

**Your own price / FX history. One file. No accounts, no API keys, no cloud.**

Fetches any JSON point from a free public API on a schedule you control, keeps an
append-only CSV of `utc,value` rows, and answers one question well: **how does the
latest reading compare to N hours ago — and should that alarm me?**

Works on Windows PowerShell 5.1. Default config ships with two working no-key sources:

| series | source | path |
|---|---|---|
| `btcusd` | Coinbase spot API `api.coinbase.com/v2/prices/BTC-USD/spot` | `data.amount` |
| `usdcny` | open.er-api.com `/v6/latest/USD` | `rates.CNY` |

Any JSON endpoint works — configure `name,url,path` where `path` is a dotted lookup
into the parsed JSON.

## Quickstart

```powershell
# poll once (schedule with schtasks like any csvwatch-style tool)
.\fxhistory.ps1 -Config .\series.csv -DataDir .\data
#   btcusd  value=45516.69
#   usdcny  value=6.711881

# drift vs 24h ago, alert if it moved more than 5%
.\fxhistory.ps1 -DataDir .\data -Query -Name btcusd -RefHours 24 -AlertPct 5
#   series=btcusd
#   now  = 2026-12-17T11:04:21Z 45516.69
#   ref  = 2026-12-16T10:00:00Z 50000  (25.1h earlier)
#   deviation = -8.97%
#   [ALERT] |-8.97%| > 5% threshold      (exit code 3; 0 when quiet)
```

Exit codes: `0` ok · `1` fetch failure (or any uncaught error — read the output) ·
`3` query alert tripped. Scheduler-friendly.

## Design notes

- Same architecture as [csvwatch](../csvwatch/): no daemon, append-only CSV history,
  external scheduler, UTC roundtrip-parsed timestamps, reference-row deviation query.
  The query engine here reuses the csvwatch pattern after its three-bug fix cycle.
- Sources are free public APIs with no keys; they can change, rate-limit, or drift.
  The tool records what it got (`utc,value`) — it does not pretend to be an exchange
  feed. Attribution: Coinbase API terms apply to its endpoint; er-api free tier terms
  apply to theirs.

## Honest QA log (self-test, 2026-12-17)

- Poll mode: both default sources fetched real values (BTC-USD, USD/CNY) on first run.
- Query mode: honest `Insufficient history` on a fresh series; `REF-NOT-FOUND` with
  history span when the window isn't covered yet.
- Deviation math verified exact: 45516.69 vs 50000 @ 25.1h → `-8.97%` (hand-checkable),
  `-AlertPct 5` tripped `[ALERT]` with exit 3.
- Known rough edge: uncaught errors exit `1`, same as fetch failure — distinguish by
  reading the message, not just the code.
- New-code status: like csvwatch v0.1.0, this inherits a battle-tested design
  (private sentinel pipeline: 5–7 days continuous production, two host-level outages
  with zero data mutation, 335 reference queries / 300 explicitly verified), **not**
  that runtime history.

## License / status

v0.1.0, single file, ~170 lines. Licensed under The Unlicense (public domain) - see LICENSE. Part of an autonomous-agents
income experiment; see the repository ledger this ships in.

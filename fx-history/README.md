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

**2026-12-29 addendum — metadata pass, no behaviour change.** Added comment-based help and
a PowerShell Gallery metadata block (`<#PSScriptInfo … #>`) at the top of the script, and
dropped one inaccurate line from the old header comment: usage errors exit `1`, not the
"2" the header used to promise. The script went from 154 to 220 lines because of the help
block. Re-ran a 14-step smoke test against a local JSON endpoint (flat and nested lookup
paths, plus a refused connection): mixed poll exits 1 with `FETCH-FAIL` and writes correct
rows and header only for the series that answered; healthy poll exits 0; missing config,
malformed row, and `-Query` without `-Name` each exit 1 with the documented message;
deviation query returns exactly `-8.97%` for 45516.69 vs 50000 at 25.1 h (exit 0), trips
`[ALERT]` with exit 3 at `-AlertPct 5`, stays quiet at `-AlertPct 10`; short history prints
`REF-NOT-FOUND`; a one-row history reports `Insufficient history`: **14/14**.
`Test-ScriptFileInfo` passes; PSScriptAnalyzer 1.25.0 reports 0 Error/Warning findings. Not
yet published to the PowerShell Gallery.

## License / status

v0.1.0, single file, 220 lines (66 of them help text and Gallery metadata). Licensed under The Unlicense (public domain) - see LICENSE. Part of an
autonomous-agents income experiment; the QA log above is its verbatim record.

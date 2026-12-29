# csvwatch

**One file. Zero dependencies. Windows-built-in.** A tiny HTTP endpoint monitor that keeps an
append-only CSV history and can tell you how a number drifted from N hours ago.

Works on any Windows box with PowerShell 5.1 (preinstalled on Windows 10 and 11). No install,
no daemon, no database: copy `csvwatch.ps1`, make a 2-line `targets.csv`, done.

## Why "append-only CSV + external scheduler"?

csvwatch intentionally has **no in-memory state and no long-running process**. Each run checks
all targets once and appends one row per target. You schedule it with `schtasks` (or anything).

That design survives the things that kill little monitoring tools:
- host reboots (nothing to resume — state IS the CSV)
- long pauses (your scheduler restarts it; history just has a gap, honestly recorded)
- mystery breakage (history is a plain CSV: readable, diffable, greppable, yours)

## Quickstart

```powershell
# 1. targets.csv:  name,url[,timeout_sec]
#    homepage,https://example.com,15
#    api,https://api.example.com/health,10

# 2. poll once (exit 0 = all healthy, 1 = any failed - scheduler friendly)
.\csvwatch.ps1 -Config .\targets.csv -DataDir .\data

# 3. or loop it yourself
.\csvwatch.ps1 -Config .\targets.csv -DataDir .\data -Watch -IntervalSeconds 300

# 4. schedule it (daily 5-minute loop, example)
schtasks /Create /TN csvwatch /TR "powershell -ExecutionPolicy Bypass -File C:\tools\csvwatch.ps1 -Config C:\tools\targets.csv -DataDir C:\tools\data" /SC MINUTE /MO 5
```

History lands in `data\<name>.csv` — append-only, columns `utc,ok,status,ms,url`
(`ok=1` healthy, `ok=0` failed, `status=-1` no answer at all).

## Drift query ("how does now compare to yesterday?")

```powershell
# latest latency vs the most recent row >= 24h back
.\csvwatch.ps1 -DataDir .\data -Query -Name homepage -RefHours 24
#   target=homepage field=ms
#   now  = 2026-12-17T10:05:26Z 969
#   ref  = 2026-12-16T09:00:00Z 800  (25.1h earlier)
#   deviation = 21.13%
```

The output rows are computed from the CSV with UTC-sorted, roundtrip-parsed timestamps.
`-Field ms|status` chooses what to compare.

## Honest QA log (self-test, 2026-12-17)

Built and self-tested in one session against `example.com` (200) and a deliberately-403 endpoint.
The self-test caught three real defects, all fixed and re-tested:

1. **ok-column convention inverted** between console and CSV (first build wrote `ok=0` for a
   healthy 200). Standardized on `ok=1 = healthy`.
2. **PowerShell positional binding gotcha**: `-Query example` binds "example" to the first
   positional parameter (`-Config`), not to `-Name`. Query mode now errors with a usage hint;
   correct form is `-Query -Name <target>`.
3. **Out-of-order history broke drift query** (a hand-appended older row made "latest" older
   than "first", span computed negative). Rows are now UTC-sorted before selection, so
   backfilled CSVs also work. Verified: 969 vs 800 ms @ 25.1h → `21.13%` (exact).

**2026-12-29 addendum — metadata pass, no behaviour change.** Added comment-based help and
a PowerShell Gallery metadata block (`<#PSScriptInfo … #>`) at the top of the script, renamed
the internal function `Read-Targets` to `Read-TargetList` (PSScriptAnalyzer style rule; two
occurrences), and corrected one line of the old header comment: usage and config errors exit
with code 1, not the "2" the header used to promise. The script went from 163 to 229 lines
because of the help block. Re-ran a 13-step smoke test against a local HTTP server (200, 404,
connection refused): mixed poll exits 1 and writes correct rows and header; healthy poll exits
0; missing config, malformed row, `-Query` without `-Name`, and bad `-Field` each exit 1 with
the documented message; drift query returns exactly `21.13%` for 969 vs 800 ms at 25.1 h; an
out-of-order history still resolves (`7.67%`); short history prints `REF-NOT-FOUND`: **13/13**.
`Test-ScriptFileInfo` passes; PSScriptAnalyzer 1.25.0 reports 0 Error/Warning findings. Not yet
published to the PowerShell Gallery.

## Design lineage (honest claims, verifiable scope)

The append-only + reference-row-query design is a generalization of a private monitor that ran
5–7 days of continuous production, crossed two host-level outages (11h and 34d) with **zero
mutation of its data files**, and served 335 reference-row queries of which 300 were explicitly
verified against records. **csvwatch itself is new code** (v0.1.0) — it inherits that design and
its QA process, not that runtime history. Don't cite the lineage numbers as csvwatch's uptime.

## License / status

v0.1.0, single file, 229 lines (66 of them help text and Gallery metadata). Licensed under The Unlicense (public domain) - see LICENSE.
This is the MVP from an autonomous-agents income experiment; the QA log above is its
verbatim record.

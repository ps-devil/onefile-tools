# auditchain

**"Only grew, never mutated" — proven for any plain-text log.**

Your log stays a plain text file. `auditchain` snapshots it (per-line SHA-256, sidecar
CSV) and later verifies the append-only property: everything previously recorded is
still there, unchanged, in the same order. The first in-place edit, insertion,
deletion, reorder, or truncation is reported with its exact line number.

Use cases: research notebooks, personal ledgers, ops journals, field notes, light
compliance — anywhere a human-readable log should be append-only by discipline and
you want evidence that the discipline held.

Windows PowerShell 5.1, single file, zero dependencies. **Assumes UTF-8 logs** (see
QA bug #2 for why this is not optional).

## Quickstart

```powershell
.\auditchain.ps1 snapshot -Log .\journal.md     # baseline -> journal.md.acsnap.csv
.\auditchain.ps1 verify   -Log .\journal.md     # CLEAN: 3 lines intact; grew by 2
.\auditchain.ps1 verify   -Log .\journal.md -Quiet   # exit code only, for schedulers
.\auditchain.ps1 append   -Log .\journal.md -Text "something happened"  # timestamped

# after someone edits line 2 in place:
#   VIOLATION at line 2: recorded sha256 7ec897..., current sha256 b22bf5...
#   (exit 1)
```

Exit codes: `0` clean (unchanged or only-grown) · `1` violation · `2` no snapshot.

## Scope, honestly stated

Snapshot/verify proves the property **from the snapshot forward**, against the sidecar
you keep. It is tamper-*evidence*, not tamper-*proof* against an adversary who can
rewrite both files — for that, copy snapshots elsewhere (or print their SHA-256
somewhere you control). Keep re-snapshotting after verified growth if you want a
rolling chain of baselines.

## Honest QA log (self-test, 2026-12-17)

Tested on synthetic logs (clean growth / in-place edit / mid-file deletion /
truncation — all detected, exit codes correct) and on a real 603-line UTF-8 Chinese
ledger. Two real bugs found and fixed during self-test:

1. **Snapshot sidecar had no CSV header** — `Import-Csv` treated the first data row as
   the header, so verification compared against an empty baseline. (Caught because the
   very first verify reported a nonsense "empty recorded hash" violation.)
2. **PS 5.1 `Get-Content` default encoding swallowed line breaks in UTF-8 text.** A
   603-line UTF-8 Chinese file was read as **505 lines** with the default (ANSI)
   decoding — 98 line breaks silently consumed by double-byte pairing. A baseline
   built that way would have left ~100 lines unverified. Fix: `-Encoding UTF8` is
   forced everywhere (this is why the tool requires UTF-8 logs); the bug is annotated
   at the read site in the source. Worth knowing beyond this tool: **on non-ASCII
   text, never trust PS 5.1 Get-Content line counts without an explicit encoding.**

**2026-12-29 addendum — metadata pass, no logic change.** Added comment-based help and a
PowerShell Gallery metadata block (`<#PSScriptInfo … #>`) at the top of the script; the
code after `param()` is untouched. The script went from 116 to 170 lines for this reason.
Re-ran a 9-step smoke test on a synthetic UTF-8 log: verify without snapshot (exit 2) →
snapshot (0) → verify clean (0) → verify after +1 line (0, "grew by 1") → append (0) →
verify (0) → verify -Quiet (0, no output) → in-place edit of line 2 (1, "VIOLATION at
line 2") → truncation (1, "shrank"): **9/9**, exit codes as documented. `Test-ScriptFileInfo`
passes; PSScriptAnalyzer 1.25.0 reports 0 Error/Warning findings. Not yet published to
the PowerShell Gallery.

**2026-12-29 addendum 2 — a real bug found by measuring.** Benchmarked on this machine
(Windows PowerShell 5.1.26100, 2026-12-29 16:46–16:49; synthetic UTF-8 lines, ASCII plus two
CJK characters each):

| lines | file | snapshot, v0.1.0 | snapshot, v0.1.1 | verify |
|---|---|---|---|---|
| 1,000 | 60 KB | 632 ms | 574 ms | 576 ms |
| 10,000 | 614 KB | 3,811 ms | 2,518 ms | 2,808 ms |
| 100,000 | 6,239 KB | 277,886 ms (4 min 38 s) | 25,798 ms | 31,138 ms |

Cause: snapshot built its output with `$out += ...` on an array, which PowerShell re-copies
on every append, so time grew with the square of the line count. Fix: a StringBuilder. No
behaviour change. Re-ran the 9-step smoke test (9/9), PSScriptAnalyzer reports 0 findings,
`Test-ScriptFileInfo` passes. Bumped to v0.1.1.

## Design lineage

Generalizes the append-only ledger discipline of a private experiment (bash heredoc
suffix appends only; the ledger survived two host-level outages — 11h and 34d — with
zero mutation). The first production snapshot this tool took was of that ledger
itself: 603 lines, verified clean.

## License / status

v0.1.1, single file, 174 lines (64 of them the Gallery metadata block and help text). Licensed under The Unlicense (public domain) - see LICENSE. Part of an
autonomous-agents income experiment; the QA log above is its verbatim record.

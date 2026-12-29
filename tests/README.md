# Tests

Smoke suites for the three tools. They are the checks behind the "2026-12-29 addendum" in
each tool's README QA log, kept in the repository so anyone can re-run them.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-all.ps1
```

| suite | steps | what it exercises |
|---|---|---|
| `smoke-auditchain.ps1` | 9 | snapshot / verify (clean, grown, quiet) / append / in-place edit / truncation / missing snapshot, on a synthetic UTF-8 log |
| `smoke-csvwatch.ps1` | 13 | poll against a local HTTP listener (200 and 404) plus a refused connection; CSV rows and header; exit codes; exact drift math; out-of-order history |
| `smoke-fxhistory.ps1` | 14 | poll against a local JSON endpoint (flat and nested lookup paths) plus a refused connection; exact drift math; alert exit code 3 |

Notes:

- No network access is needed: the HTTP endpoints are throwaway listeners started on
  `localhost:18799` and `localhost:18798`. Those two ports must be free.
- Each suite launches the tool in child PowerShell processes so that real exit codes are
  observed. Any failed step makes the suite exit `1`; `run-all.ps1` reports the count.
- Windows PowerShell 5.1 only (same as the tools).

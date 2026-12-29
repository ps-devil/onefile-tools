# Runs the three smoke test suites behind the QA logs in each tool's README.
# Exit code is 0 only when every step of every suite passes.
$ErrorActionPreference = 'Continue'
$failed = 0
foreach ($t in 'smoke-auditchain.ps1', 'smoke-csvwatch.ps1', 'smoke-fxhistory.ps1') {
    "=== $t ==="
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $t)
    if ($LASTEXITCODE -ne 0) { $failed++ }
}
if ($failed -gt 0) { "$failed suite(s) FAILED"; exit 1 }
'ALL SUITES PASSED'
exit 0

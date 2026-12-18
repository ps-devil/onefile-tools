# csvwatch 0.1.0 - zero-dependency Windows monitor in one file
# Poll mode: each run checks all targets once and APPENDS one row per target to an append-only CSV.
# Designed to be driven by an external scheduler (schtasks / cron-like), not a daemon:
#   - survives host restarts, has no in-memory state to lose
#   - history is a plain CSV you can read, diff, and back up
# Query mode: compare the latest reading against a reference row N hours back (drift detection).
#
# Works on Windows PowerShell 5.1 (built into Windows 7+/Server 2008R2+). No modules, no install.
#
# Usage:
#   .\csvwatch.ps1 -Config .\targets.csv -DataDir .\data            # poll once, append
#   .\csvwatch.ps1 -Config .\targets.csv -DataDir .\data -Watch -IntervalSeconds 300
#   .\csvwatch.ps1 -DataDir .\data -Query -Name MySite -RefHours 24  # drift vs 24h ago
#
# targets.csv format (header required): name,url[,timeout_sec]
#   homepage,https://example.com,15
#   api,https://api.example.com/health,10
#
# Output CSV (append-only): data\<name>.csv with columns
#   utc,ok,status,ms,url   (ok=1 healthy, ok=0 failed; status=-1 no answer)
#
# Exit code: 0 all ok, 1 at least one target failed, 2 usage error. Scheduler-friendly.

[CmdletBinding()]
param(
    [string]$Config,
    [string]$DataDir = ".",
    [switch]$Watch,
    [int]$IntervalSeconds = 300,
    [switch]$Query,
    [string]$Name,
    [double]$RefHours = 24,
    [string]$Field = "ms"
)

$ErrorActionPreference = "Stop"

function Write-ResultRow {
    param([string]$Path, [string[]]$Row)
    $line = ($Row | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' }) -join ","
    Add-Content -Path $Path -Value $line -Encoding UTF8
}

function Read-Targets {
    param([string]$Path)
    if (-not (Test-Path $Path)) { throw "Config file not found: $Path" }
    $rows = Import-Csv -Path $Path
    $out = @()
    foreach ($r in $rows) {
        if (-not $r.name -or -not $r.url) { throw "targets.csv row needs name,url: $($_ | Out-String)" }
        $t = 15
        if ($r.timeout_sec) { $t = [int]$r.timeout_sec }
        $out += [pscustomobject]@{ name = $r.name; url = $r.url; timeout = $t }
    }
    if ($out.Count -eq 0) { throw "targets.csv has no rows" }
    $out
}

function Test-Target {
    param([string]$Url, [int]$Timeout)
    # Invoke-WebRequest on PS 5.1 throws on 4xx/5xx; capture status code from the exception response.
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $status = 0
    $ok = $false
    try {
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec $Timeout -UseBasicParsing -MaximumRedirection 5
        $status = [int]$resp.StatusCode
        $ok = ($status -ge 200 -and $status -lt 400)
    } catch {
        $sw.Stop()
        $exResp = $null
        if ($_.Exception -and $_.Exception.Response) { $exResp = $_.Exception.Response }
        elseif ($_.Exception -and $_.Exception.InnerException -and $_.Exception.InnerException.Response) {
            $exResp = $_.Exception.InnerException.Response
        }
        if ($exResp) {
            try { $status = [int]$exResp.StatusCode } catch { $status = -1 }
            # 4xx/5xx: server answered - the endpoint is reachable, but not healthy
            $ok = $false
            $ms = [int]$sw.Elapsed.TotalMilliseconds
            return [pscustomobject]@{ ok = $ok; status = $status; ms = $ms }
        }
        $ms = [int]$sw.Elapsed.TotalMilliseconds
        return [pscustomobject]@{ ok = $ok; status = -1; ms = $ms }   # -1: no answer (timeout/DNS/conn refused)
    }
    $sw.Stop()
    [pscustomobject]@{ ok = $ok; status = $status; ms = [int]$sw.Elapsed.TotalMilliseconds }
}

function Get-TargetCsvPath {
    param([string]$Dir, [string]$TargetName)
    $safe = $TargetName -replace '[^A-Za-z0-9_-]', '_'
    Join-Path $Dir ("$safe.csv")
}

function Invoke-PollOnce {
    param([string]$ConfigPath, [string]$OutDir)
    if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $targets = Read-Targets -Path $ConfigPath
    $allOk = $true
    foreach ($t in $targets) {
        $res = Test-Target -Url $t.url -Timeout $t.timeout
        $path = Get-TargetCsvPath -Dir $OutDir -TargetName $t.name
        if (-not (Test-Path $path)) {
            Set-Content -Path $path -Value '"utc","ok","status","ms","url"' -Encoding UTF8
        }
        Write-ResultRow -Path $path -Row @(
            [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"),
            [int]$res.ok,
            $res.status,
            $res.ms,
            $t.url
        )
        if (-not $res.ok) { $allOk = $false }
        "{0}  ok={1}  status={2}  ms={3}  {4}" -f $t.name, [int]$res.ok, $res.status, $res.ms, $t.url
    }
    if (-not $allOk) { exit 1 }
}

function Invoke-RefQuery {
    param([string]$OutDir, [string]$TargetName, [double]$Hours, [string]$Field)
    $path = Get-TargetCsvPath -Dir $OutDir -TargetName $TargetName
    if (-not (Test-Path $path)) { throw "No history for '$TargetName': $path not found" }
    $rows = Import-Csv -Path $path |
        Sort-Object { [DateTime]::Parse($_.utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind) }
    if ($rows.Count -lt 2) { throw "Insufficient history for '$TargetName' (need >=2 rows)" }
    $latest = $rows[-1]
    $latestTime = [DateTime]::Parse($latest.utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
    $refRow = $null
    for ($i = $rows.Count - 1; $i -ge 0; $i--) {
        $t = [DateTime]::Parse($rows[$i].utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
        if (($latestTime - $t).TotalHours -ge $Hours) { $refRow = $rows[$i]; break }
    }
    if (-not $refRow) {
        "REF-NOT-FOUND: no row >= {0}h before {1} (history span {2:N1}h)" -f $Hours, $latest.utc, (($latestTime - ([DateTime]::Parse($rows[0].utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind))).TotalHours)
        exit 0
    }
    $cur = [double]$latest.$Field
    $ref = [double]$refRow.$Field
    if ($ref -eq 0) { throw "Reference $Field is zero; deviation undefined" }
    $dev = ($cur - $ref) / [Math]::Abs($ref) * 100.0
    "target={0} field={1}" -f $TargetName, $Field
    "now  = {0} {1}" -f $latest.utc, $cur
    "ref  = {0} {1}  ({2:N1}h earlier)" -f $refRow.utc, $ref, (($latestTime - ([DateTime]::Parse($refRow.utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind))).TotalHours)
    "deviation = {0:N2}%" -f $dev
}

if ($Query) {
    if (-not $Name) { throw "Query mode needs -Name (usage: -Query -Name <target> -DataDir <dir>)" }
    if ($Field -notin @("ms", "status")) { throw "Field must be ms or status" }
    Invoke-RefQuery -OutDir $DataDir -TargetName $Name -Hours $RefHours -Field $Field
    exit 0
}

if (-not $Config) { throw "Poll mode needs -Config targets.csv" }
if ($Watch) {
    while ($true) {
        Invoke-PollOnce -ConfigPath $Config -OutDir $DataDir
        Start-Sleep -Seconds $IntervalSeconds
    }
} else {
    Invoke-PollOnce -ConfigPath $Config -OutDir $DataDir
}

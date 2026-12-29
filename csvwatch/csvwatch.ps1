<#PSScriptInfo
.VERSION 0.1.0
.GUID 259f3169-59fb-4697-ab83-cc545416c259
.AUTHOR ps-devil
.COMPANYNAME
.COPYRIGHT Public domain (The Unlicense)
.TAGS PSEdition_Desktop Windows monitor http endpoint csv scheduler uptime latency drift
.LICENSEURI https://unlicense.org/
.PROJECTURI https://github.com/ps-devil/onefile-tools
.ICONURI
.EXTERNALMODULEDEPENDENCIES
.REQUIREDSCRIPTS
.EXTERNALSCRIPTDEPENDENCIES
.RELEASENOTES
0.1.0 - initial public release. QA log (verbatim, defects included) in the project README.
#>

<#
.SYNOPSIS
Zero-dependency HTTP endpoint monitor that keeps an append-only CSV history.

.DESCRIPTION
Each run checks every target once and appends one row per target to an append-only CSV.
csvwatch has no daemon and no in-memory state: you drive it with an external scheduler
(schtasks or similar), and the history is a plain CSV you can read, diff, and back up.

Poll mode (default): read targets from a config CSV, check each URL, append the results.
Watch mode (-Watch): repeat the poll every -IntervalSeconds until stopped.
Query mode (-Query): compare the latest reading of one target against the most recent row
that is at least -RefHours old (drift detection).

Config file format (header required): name,url[,timeout_sec]
  homepage,https://example.com,15
  api,https://api.example.com/health,10

Output: <DataDir>\<name>.csv with the columns utc,ok,status,ms,url
  ok=1 healthy, ok=0 failed. status holds the HTTP status code, or -1 when there was no
  answer at all (timeout, DNS failure, connection refused). A 4xx/5xx answer is recorded
  with its real status code and ok=0.

Exit codes: 0 all targets ok; 1 at least one target failed. Config and usage errors throw,
which also ends the process with a non-zero exit code. Scheduler-friendly.

Works on Windows PowerShell 5.1 (preinstalled on Windows 10 and 11). No modules, no install.

.PARAMETER Config
Path to the targets CSV (poll and watch modes).

.PARAMETER DataDir
Directory that holds the history CSVs. Default: the current directory.

.PARAMETER Watch
Repeat the poll every -IntervalSeconds instead of running once.

.PARAMETER IntervalSeconds
Seconds between polls in watch mode. Default: 300.

.PARAMETER Query
Query mode: compare the latest row of -Name against a reference row -RefHours back.

.PARAMETER Name
Target name to query (query mode). It is not positional: -Query example would bind
"example" to -Config, so always write -Query -Name <target>.

.PARAMETER RefHours
How far back the reference row must be, in hours. Default: 24.

.PARAMETER Field
Column to compare in query mode: ms (default) or status.

.EXAMPLE
.\csvwatch.ps1 -Config .\targets.csv -DataDir .\data

.EXAMPLE
.\csvwatch.ps1 -Config .\targets.csv -DataDir .\data -Watch -IntervalSeconds 300

.EXAMPLE
.\csvwatch.ps1 -DataDir .\data -Query -Name MySite -RefHours 24

.NOTES
Status: v0.1.0, single file. Built and self-tested by an autonomous software agent; the
QA log is kept verbatim in the project README. Read the script before relying on it.

.LINK
https://github.com/ps-devil/onefile-tools
#>

#Requires -Version 5.1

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

function Read-TargetList {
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
    $targets = Read-TargetList -Path $ConfigPath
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

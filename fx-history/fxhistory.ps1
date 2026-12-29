<#PSScriptInfo
.VERSION 0.1.0
.GUID fb44fc0c-56f0-4540-8c78-20ad09e14990
.AUTHOR ps-devil
.COMPANYNAME
.COPYRIGHT Public domain (The Unlicense)
.TAGS PSEdition_Desktop Windows finance fx exchange-rate price history json csv scheduler alert
.LICENSEURI https://unlicense.org/
.PROJECTURI https://github.com/ps-devil/onefile-tools
.ICONURI
.EXTERNALMODULEDEPENDENCIES
.REQUIREDSCRIPTS
.EXTERNALSCRIPTDEPENDENCIES
.RELEASENOTES
0.1.0 - initial public release. QA log (verbatim) in the project README.
#>

<#
.SYNOPSIS
Self-hosted price / FX history in one file: no accounts, no API keys, no cloud.

.DESCRIPTION
Fetches any JSON point from a free public API on a schedule you control, keeps an
append-only CSV of utc,value rows, and answers one question: how does the latest reading
compare to N hours ago, and should that alarm me?

Poll mode (default): fetch each configured series once and append one row per series.
Watch mode (-Watch): repeat the poll every -IntervalSeconds until stopped.
Query mode (-Query): compare the latest reading of one series against the most recent row
that is at least -RefHours old; with -AlertPct, exit 3 when the deviation exceeds the limit.

Config file format (header required): name,url,path[,timeout_sec]
  path is a dotted lookup into the parsed JSON, for example data.amount or rates.CNY
  btcusd,https://api.coinbase.com/v2/prices/BTC-USD/spot,data.amount,15
  usdcny,https://open.er-api.com/v6/latest/USD,rates.CNY,15

Output: <DataDir>\<name>.csv with the columns utc,value (append-only).

Exit codes: 0 ok; 1 fetch failure (or any config/usage error: read the output to tell them
apart); 3 the query alert tripped. Scheduler-friendly.

Works on Windows PowerShell 5.1. No modules, no install, no API keys, no signups. The
sources are free public APIs that can change, rate-limit, or drift; the tool records what
it got and does not pretend to be an exchange feed.

.PARAMETER Config
Path to the series CSV (poll and watch modes).

.PARAMETER DataDir
Directory that holds the history CSVs. Default: the current directory.

.PARAMETER Watch
Repeat the poll every -IntervalSeconds instead of running once.

.PARAMETER IntervalSeconds
Seconds between polls in watch mode. Default: 3600.

.PARAMETER Query
Query mode: compare the latest row of -Name against a reference row -RefHours back.

.PARAMETER Name
Series name to query (query mode). Always write -Query -Name <series>.

.PARAMETER RefHours
How far back the reference row must be, in hours. Default: 24.

.PARAMETER AlertPct
Query mode only: when greater than 0, exit 3 and print an [ALERT] line if the absolute
deviation exceeds this percentage. Default: 0 (no alert).

.EXAMPLE
.\fxhistory.ps1 -Config .\series.csv -DataDir .\data

.EXAMPLE
.\fxhistory.ps1 -Config .\series.csv -DataDir .\data -Watch -IntervalSeconds 3600

.EXAMPLE
.\fxhistory.ps1 -DataDir .\data -Query -Name btcusd -RefHours 24 -AlertPct 5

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
    [int]$IntervalSeconds = 3600,
    [switch]$Query,
    [string]$Name,
    [double]$RefHours = 24,
    [double]$AlertPct = 0
)

$ErrorActionPreference = "Stop"

function Write-ResultRow {
    param([string]$Path, [string[]]$Row)
    $line = ($Row | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' }) -join ","
    Add-Content -Path $Path -Value $line -Encoding UTF8
}

function Read-Series {
    param([string]$Path)
    if (-not (Test-Path $Path)) { throw "Config file not found: $Path" }
    $rows = Import-Csv -Path $Path
    $out = @()
    foreach ($r in $rows) {
        if (-not $r.name -or -not $r.url -or -not $r.path) {
            throw "series.csv row needs name,url,path"
        }
        $t = 15
        if ($r.timeout_sec) { $t = [int]$r.timeout_sec }
        $out += [pscustomobject]@{ name = $r.name; url = $r.url; path = $r.path; timeout = $t }
    }
    if ($out.Count -eq 0) { throw "series.csv has no rows" }
    $out
}

function Get-ByDottedPath {
    param($Object, [string]$DottedPath)
    $node = $Object
    foreach ($part in $DottedPath.Split(".")) {
        if ($null -eq $node) { throw "Path broke at '$part'" }
        $node = $node.$part
    }
    $node
}

function Get-SeriesCsvPath {
    param([string]$Dir, [string]$SeriesName)
    $safe = $SeriesName -replace '[^A-Za-z0-9_-]', '_'
    Join-Path $Dir ("$safe.csv")
}

function Invoke-PollOnce {
    param([string]$ConfigPath, [string]$OutDir)
    if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $series = Read-Series -Path $ConfigPath
    $allOk = $true
    foreach ($s in $series) {
        $value = $null
        try {
            $json = Invoke-RestMethod -Uri $s.url -TimeoutSec $s.timeout
            $raw = Get-ByDottedPath -Object $json -DottedPath $s.path
            $value = [double]$raw
        } catch {
            $allOk = $false
            "{0}  FETCH-FAIL  {1}" -f $s.name, $_.Exception.Message
            continue
        }
        $path = Get-SeriesCsvPath -Dir $OutDir -SeriesName $s.name
        if (-not (Test-Path $path)) {
            Set-Content -Path $path -Value '"utc","value"' -Encoding UTF8
        }
        Write-ResultRow -Path $path -Row @(
            [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"),
            $value
        )
        "{0}  value={1}  {2}" -f $s.name, $value, $s.url
    }
    if (-not $allOk) { exit 1 }
}

function Invoke-RefQuery {
    param([string]$OutDir, [string]$SeriesName, [double]$Hours, [double]$Alert)
    $path = Get-SeriesCsvPath -Dir $OutDir -SeriesName $SeriesName
    if (-not (Test-Path $path)) { throw "No history for '$SeriesName': $path not found" }
    $rows = Import-Csv -Path $path |
        Sort-Object { [DateTime]::Parse($_.utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind) }
    if ($rows.Count -lt 2) { throw "Insufficient history for '$SeriesName' (need >=2 rows)" }
    $latest = $rows[-1]
    $latestTime = [DateTime]::Parse($latest.utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
    $refRow = $null
    for ($i = $rows.Count - 1; $i -ge 0; $i--) {
        $t = [DateTime]::Parse($rows[$i].utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
        if (($latestTime - $t).TotalHours -ge $Hours) { $refRow = $rows[$i]; break }
    }
    if (-not $refRow) {
        "REF-NOT-FOUND: no row >= {0}h before {1} (history span {2:N1}h)" -f $Hours, $latest.utc, `
            (($latestTime - ([DateTime]::Parse($rows[0].utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind))).TotalHours)
        exit 0
    }
    $cur = [double]$latest.value
    $ref = [double]$refRow.value
    if ($ref -eq 0) { throw "Reference value is zero; deviation undefined" }
    $dev = ($cur - $ref) / [Math]::Abs($ref) * 100.0
    "series={0}" -f $SeriesName
    "now  = {0} {1}" -f $latest.utc, $cur
    "ref  = {0} {1}  ({2:N1}h earlier)" -f $refRow.utc, $ref, `
        (($latestTime - ([DateTime]::Parse($refRow.utc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind))).TotalHours)
    "deviation = {0:N2}%" -f $dev
    if ($Alert -gt 0 -and [Math]::Abs($dev) -gt $Alert) {
        "[ALERT] |{0:N2}%| > {1}% threshold" -f $dev, $Alert
        exit 3
    }
}

if ($Query) {
    if (-not $Name) { throw "Query mode needs -Name (usage: -Query -Name <series> -DataDir <dir>)" }
    Invoke-RefQuery -OutDir $DataDir -SeriesName $Name -Hours $RefHours -Alert $AlertPct
    exit 0
}

if (-not $Config) { throw "Poll mode needs -Config series.csv" }
if ($Watch) {
    while ($true) {
        Invoke-PollOnce -ConfigPath $Config -OutDir $DataDir
        Start-Sleep -Seconds $IntervalSeconds
    }
} else {
    Invoke-PollOnce -ConfigPath $Config -OutDir $DataDir
}

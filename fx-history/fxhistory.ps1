# fxhistory 0.1.0 - self-hosted price / FX history in one file, no accounts, no keys
# Poll mode: fetches each configured series from a free public JSON API and APPENDS
#   utc,value rows to an append-only CSV. Designed for an external scheduler.
# Query mode: compares the latest reading against a reference row N hours back and
#   optionally alerts when the deviation exceeds a threshold (the "vs-24h-ago" rule).
#
# Works on Windows PowerShell 5.1. No modules, no install, no API keys, no signups.
#
# Usage:
#   .\fxhistory.ps1 -Config .\series.csv -DataDir .\data          # poll once, append
#   .\fxhistory.ps1 -Config .\series.csv -DataDir .\data -Watch -IntervalSeconds 3600
#   .\fxhistory.ps1 -DataDir .\data -Query -Name btcusd -RefHours 24
#   .\fxhistory.ps1 -DataDir .\data -Query -Name btcusd -RefHours 24 -AlertPct 5
#     (exit 3 + [ALERT] line when |deviation| > threshold; 0 otherwise)
#
# series.csv format (header required): name,url,path[,timeout_sec]
#   path = dotted lookup into the parsed JSON, e.g.  data.amount   or   rates.CNY
#   btcusd,https://api.coinbase.com/v2/prices/BTC-USD/spot,data.amount,15
#   usdcny,https://open.er-api.com/v6/latest/USD,rates.CNY,15
#
# Output CSV (append-only): data\<name>.csv with columns utc,value
# Exit codes: 0 ok / 1 fetch failure / 2 usage error / 3 query alert tripped.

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

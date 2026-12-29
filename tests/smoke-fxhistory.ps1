param([string]$Script = (Join-Path $PSScriptRoot '..\fx-history\fxhistory.ps1'))
$ErrorActionPreference = 'Continue'
$port = 18798
$job = Start-Job -ArgumentList $port -ScriptBlock {
    param($port)
    $l = New-Object System.Net.HttpListener
    $l.Prefixes.Add("http://localhost:$port/")
    $l.Start()
    while ($l.IsListening) {
        $c = $l.GetContext()
        $b = [Text.Encoding]::UTF8.GetBytes('{"data":{"currency":"USD","amount":"123.45"},"rates":{"CNY":"7.12"}}')
        $c.Response.ContentType = 'application/json'
        $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.Close()
    }
}
Start-Sleep -Seconds 2
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('fxsmoke-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$data = Join-Path $tmp 'data'
$utf8 = New-Object Text.UTF8Encoding($false)
function Run { param([string[]]$A) $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $Script @A 2>&1 | Out-String; return @{ code = $LASTEXITCODE; out = $out.Trim() } }
$results = @()
$cfgAll = Join-Path $tmp 'all.csv'
[IO.File]::WriteAllText($cfgAll, "name,url,path,timeout_sec`nspot,http://localhost:$port/quote,data.amount,10`ncny,http://localhost:$port/quote,rates.CNY,10`nrefused,http://127.0.0.1:9/,data.amount,3`n", $utf8)
$cfgOk = Join-Path $tmp 'ok.csv'
[IO.File]::WriteAllText($cfgOk, "name,url,path,timeout_sec`nspot,http://localhost:$port/quote,data.amount,10`n", $utf8)
$r = Run @('-Config',$cfgAll,'-DataDir',$data); $results += [pscustomobject]@{ step='poll-mixed(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'FETCH-FAIL') }
$spot = Join-Path $data 'spot.csv'; $cny = Join-Path $data 'cny.csv'
$s = @(Import-Csv $spot); $c = @(Import-Csv $cny)
$results += [pscustomobject]@{ step='csv spot row'; code=$s[0].value; expect=123.45; pass=($s.Count -eq 1 -and $s[0].value -eq '123.45' -and $s[0].utc -match 'Z$') }
$results += [pscustomobject]@{ step='csv cny row (nested)'; code=$c[0].value; expect=7.12; pass=($c[0].value -eq '7.12') }
$results += [pscustomobject]@{ step='refused series has no csv'; code=0; expect=0; pass=(-not (Test-Path (Join-Path $data 'refused.csv'))) }
$results += [pscustomobject]@{ step='csv header'; code=0; expect=0; pass=((Get-Content $spot -Encoding UTF8 -TotalCount 1) -eq '"utc","value"') }
$r = Run @('-Config',$cfgOk,'-DataDir',$data); $results += [pscustomobject]@{ step='poll-ok(exit 0)'; code=$r.code; expect=0; pass=($r.code -eq 0 -and @(Import-Csv $spot).Count -eq 2) }
$r = Run @('-Config',(Join-Path $tmp 'nope.csv'),'-DataDir',$data); $results += [pscustomobject]@{ step='config-missing(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'Config file not found') }
$cfgBad = Join-Path $tmp 'bad.csv'; [IO.File]::WriteAllText($cfgBad, "name,url,path`nbroken,http://x`n", $utf8)
$r = Run @('-Config',$cfgBad,'-DataDir',$data); $results += [pscustomobject]@{ step='config-bad-row(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'needs name,url,path') }
$r = Run @('-DataDir',$data,'-Query'); $results += [pscustomobject]@{ step='query-no-name(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'Query mode needs -Name') }
$now = [DateTime]::UtcNow
$driftDir = Join-Path $tmp 'drift'; New-Item -ItemType Directory -Path $driftDir | Out-Null
[IO.File]::WriteAllLines((Join-Path $driftDir 'btcusd.csv'), @('"utc","value"', ('"{0}","50000"' -f $now.AddHours(-25.1).ToString('yyyy-MM-ddTHH:mm:ssZ')), ('"{0}","45516.69"' -f $now.ToString('yyyy-MM-ddTHH:mm:ssZ'))), $utf8)
$r = Run @('-DataDir',$driftDir,'-Query','-Name','btcusd','-RefHours','24'); $results += [pscustomobject]@{ step='drift -8.97% (exit 0)'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'deviation = -8\.97%') }
$r = Run @('-DataDir',$driftDir,'-Query','-Name','btcusd','-RefHours','24','-AlertPct','5'); $results += [pscustomobject]@{ step='alert tripped (exit 3)'; code=$r.code; expect=3; pass=($r.code -eq 3 -and $r.out -match '\[ALERT\]') }
$r = Run @('-DataDir',$driftDir,'-Query','-Name','btcusd','-RefHours','24','-AlertPct','10'); $results += [pscustomobject]@{ step='alert quiet (exit 0)'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -notmatch 'ALERT') }
[IO.File]::WriteAllLines((Join-Path $driftDir 'short.csv'), @('"utc","value"', ('"{0}","1"' -f $now.AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ssZ')), ('"{0}","2"' -f $now.ToString('yyyy-MM-ddTHH:mm:ssZ'))), $utf8)
$r = Run @('-DataDir',$driftDir,'-Query','-Name','short','-RefHours','24'); $results += [pscustomobject]@{ step='ref-not-found(exit 0)'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'REF-NOT-FOUND') }
[IO.File]::WriteAllLines((Join-Path $driftDir 'one.csv'), @('"utc","value"', ('"{0}","2"' -f $now.ToString('yyyy-MM-ddTHH:mm:ssZ'))), $utf8)
$r = Run @('-DataDir',$driftDir,'-Query','-Name','one','-RefHours','24'); $results += [pscustomobject]@{ step='insufficient history (exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'Insufficient history') }
$results | Format-Table -AutoSize | Out-String -Width 160
'PASS=' + @($results | Where-Object pass).Count + '/' + $results.Count
if (@($results | Where-Object { -not $_.pass }).Count -gt 0) { exit 1 }
Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
exit 0

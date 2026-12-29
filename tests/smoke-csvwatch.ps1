param([string]$Script = (Join-Path $PSScriptRoot '..\csvwatch\csvwatch.ps1'))
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.Tls12]
$port = 18799
$job = Start-Job -ArgumentList $port -ScriptBlock {
    param($port)
    $l = New-Object System.Net.HttpListener
    $l.Prefixes.Add("http://localhost:$port/")
    $l.Start()
    while ($l.IsListening) {
        $c = $l.GetContext()
        $p = $c.Request.Url.AbsolutePath
        $code = if ($p -eq '/ok') { 200 } elseif ($p -eq '/missing') { 404 } else { 500 }
        $c.Response.StatusCode = $code
        $b = [Text.Encoding]::UTF8.GetBytes('x'); $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.Close()
    }
}
Start-Sleep -Seconds 2
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('cwsmoke-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$data = Join-Path $tmp 'data'
$utf8 = New-Object Text.UTF8Encoding($false)
function Run { param([string[]]$A) $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $Script @A 2>&1 | Out-String; return @{ code = $LASTEXITCODE; out = $out.Trim() } }
$results = @()
$cfgAll = Join-Path $tmp 'all.csv'
[IO.File]::WriteAllText($cfgAll, "name,url,timeout_sec`nweb,http://localhost:$port/ok,10`nmissing,http://localhost:$port/missing,10`nrefused,http://127.0.0.1:9/,3`n", $utf8)
$cfgOk = Join-Path $tmp 'ok.csv'
[IO.File]::WriteAllText($cfgOk, "name,url,timeout_sec`nweb,http://localhost:$port/ok,10`n", $utf8)
$r = Run @('-Config',$cfgAll,'-DataDir',$data); $results += [pscustomobject]@{ step='poll-mixed(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1) }
$web = Join-Path $data 'web.csv'; $miss = Join-Path $data 'missing.csv'; $ref = Join-Path $data 'refused.csv'
$webRows = @(Import-Csv $web); $missRows = @(Import-Csv $miss); $refRows = @(Import-Csv $ref)
$results += [pscustomobject]@{ step='csv web row'; code=$webRows[0].status; expect=200; pass=($webRows.Count -eq 1 -and $webRows[0].ok -eq '1' -and $webRows[0].status -eq '200' -and ($webRows[0].utc -match 'Z$')) }
$results += [pscustomobject]@{ step='csv missing row'; code=$missRows[0].status; expect=404; pass=($missRows[0].ok -eq '0' -and $missRows[0].status -eq '404') }
$results += [pscustomobject]@{ step='csv refused row'; code=$refRows[0].status; expect=-1; pass=($refRows[0].ok -eq '0' -and $refRows[0].status -eq '-1') }
$hdr = (Get-Content $web -Encoding UTF8 -TotalCount 1); $results += [pscustomobject]@{ step='csv header'; code=0; expect=0; pass=($hdr -eq '"utc","ok","status","ms","url"') }
$r = Run @('-Config',$cfgOk,'-DataDir',$data); $results += [pscustomobject]@{ step='poll-ok(exit 0)'; code=$r.code; expect=0; pass=($r.code -eq 0 -and @(Import-Csv $web).Count -eq 2) }
$r = Run @('-Config',(Join-Path $tmp 'nope.csv'),'-DataDir',$data); $results += [pscustomobject]@{ step='config-missing(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'Config file not found') }
$cfgBad = Join-Path $tmp 'bad.csv'; [IO.File]::WriteAllText($cfgBad, "name,url`nbroken`n", $utf8)
$r = Run @('-Config',$cfgBad,'-DataDir',$data); $results += [pscustomobject]@{ step='config-bad-row(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'needs name,url') }
$r = Run @('-DataDir',$data,'-Query'); $results += [pscustomobject]@{ step='query-no-name(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'Query mode needs -Name') }
# exact drift math: backfill 25.1h-old row with ms=800, then latest row ms=969
$now = [DateTime]::UtcNow
$lines = @('"utc","ok","status","ms","url"', ('"{0}","1","200","800","u"' -f $now.AddHours(-25.1).ToString('yyyy-MM-ddTHH:mm:ssZ')), ('"{0}","1","200","969","u"' -f $now.ToString('yyyy-MM-ddTHH:mm:ssZ')))
$driftDir = Join-Path $tmp 'drift'; New-Item -ItemType Directory -Path $driftDir | Out-Null
[IO.File]::WriteAllLines((Join-Path $driftDir 'homepage.csv'), $lines, $utf8)
$r = Run @('-DataDir',$driftDir,'-Query','-Name','homepage','-RefHours','24'); $results += [pscustomobject]@{ step='drift-exit 0'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'deviation = 21\.13%') }
# out-of-order rows must still resolve (older row appended last)
$oo = @('"utc","ok","status","ms","url"', ('"{0}","1","200","969","u"' -f $now.ToString('yyyy-MM-ddTHH:mm:ssZ')), ('"{0}","1","200","800","u"' -f $now.AddHours(-30).ToString('yyyy-MM-ddTHH:mm:ssZ')), ('"{0}","1","200","900","u"' -f $now.AddHours(-25).ToString('yyyy-MM-ddTHH:mm:ssZ')))
[IO.File]::WriteAllLines((Join-Path $driftDir 'oo.csv'), $oo, $utf8)
$r = Run @('-DataDir',$driftDir,'-Query','-Name','oo','-RefHours','24'); $results += [pscustomobject]@{ step='drift-out-of-order'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'deviation = 7\.67%') }
$r = Run @('-DataDir',$driftDir,'-Query','-Name','homepage','-RefHours','24','-Field','bogus'); $results += [pscustomobject]@{ step='query-bad-field(exit 1)'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'Field must be ms or status') }
$short = @('"utc","ok","status","ms","url"', ('"{0}","1","200","100","u"' -f $now.AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ssZ')), ('"{0}","1","200","101","u"' -f $now.ToString('yyyy-MM-ddTHH:mm:ssZ')))
[IO.File]::WriteAllLines((Join-Path $driftDir 'short.csv'), $short, $utf8)
$r = Run @('-DataDir',$driftDir,'-Query','-Name','short','-RefHours','24'); $results += [pscustomobject]@{ step='ref-not-found(exit 0)'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'REF-NOT-FOUND') }
$results | Format-Table -AutoSize | Out-String -Width 160
'PASS=' + @($results | Where-Object pass).Count + '/' + $results.Count
if (@($results | Where-Object { -not $_.pass }).Count -gt 0) { exit 1 }
Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
exit 0

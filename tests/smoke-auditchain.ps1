param([string]$Script = (Join-Path $PSScriptRoot '..\audit-chain\auditchain.ps1'))
$ErrorActionPreference = 'Continue'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('acsmoke-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$log = Join-Path $tmp 'journal.md'
$snap = "$log.acsnap.csv"
function Run { param([string[]]$A) $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $Script @A 2>&1 | Out-String; return @{ code = $LASTEXITCODE; out = $out.Trim() } }
$results = @()
Set-Content -Path $log -Value @('line one','line two','line three') -Encoding UTF8
$r = Run @('verify','-Log',$log);            $results += [pscustomobject]@{ step='verify-no-snapshot'; code=$r.code; expect=2; pass=($r.code -eq 2) }
$r = Run @('snapshot','-Log',$log);          $results += [pscustomobject]@{ step='snapshot'; code=$r.code; expect=0; pass=($r.code -eq 0 -and (Test-Path $snap)) }
$r = Run @('verify','-Log',$log);            $results += [pscustomobject]@{ step='verify-clean'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'CLEAN: 3 recorded lines intact and in order; grew by 0') }
Add-Content -Path $log -Value 'line four' -Encoding UTF8
$r = Run @('verify','-Log',$log);            $results += [pscustomobject]@{ step='verify-grew'; code=$r.code; expect=0; pass=($r.code -eq 0 -and $r.out -match 'CLEAN: 3 recorded lines.*grew by 1') }
$r = Run @('append','-Log',$log,'-Text','smoke event'); $results += [pscustomobject]@{ step='append'; code=$r.code; expect=0; pass=($r.code -eq 0) }
$r = Run @('verify','-Log',$log);            $results += [pscustomobject]@{ step='verify-after-append'; code=$r.code; expect=0; pass=($r.code -eq 0) }
$r = Run @('verify','-Log',$log,'-Quiet');   $results += [pscustomobject]@{ step='verify-quiet'; code=$r.code; expect=0; pass=($r.code -eq 0 -and [string]::IsNullOrEmpty($r.out)) }
$lines = [IO.File]::ReadAllLines($log); $lines[1] = 'line two EDITED'; [IO.File]::WriteAllLines($log, $lines, (New-Object Text.UTF8Encoding($false)))
$r = Run @('verify','-Log',$log);            $results += [pscustomobject]@{ step='verify-inplace-edit'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'VIOLATION at line 2') }
[IO.File]::WriteAllLines($log, @('line one'), (New-Object Text.UTF8Encoding($false)))
$r = Run @('verify','-Log',$log);            $results += [pscustomobject]@{ step='verify-truncated'; code=$r.code; expect=1; pass=($r.code -eq 1 -and $r.out -match 'shrank') }
$results | Format-Table -AutoSize | Out-String
'PASS=' + @($results | Where-Object pass).Count + '/' + $results.Count
if (@($results | Where-Object { -not $_.pass }).Count -gt 0) { exit 1 }
Remove-Item -Recurse -Force $tmp
exit 0

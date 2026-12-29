<#PSScriptInfo
.VERSION 0.1.1
.GUID e9475b9a-4c8b-4a31-b924-1bde054700cb
.AUTHOR ps-devil
.COMPANYNAME
.COPYRIGHT Public domain (The Unlicense)
.TAGS PSEdition_Desktop Windows log logfile audit integrity sha256 append-only tamper-evidence verification
.LICENSEURI https://unlicense.org/
.PROJECTURI https://github.com/ps-devil/onefile-tools
.ICONURI
.EXTERNALMODULEDEPENDENCIES
.REQUIREDSCRIPTS
.EXTERNALSCRIPTDEPENDENCIES
.RELEASENOTES
0.1.0 - initial public release. QA log (verbatim, bugs included) in the project README.
0.1.1 - snapshot mode: StringBuilder instead of array += (100,000-line snapshot 278 s -> 26 s, measured 2026-12-29). No behaviour change.
#>

<#
.SYNOPSIS
Proves that a plain-text log "only grew, never mutated".

.DESCRIPTION
Your log stays a plain text file. auditchain snapshots it (per-line SHA-256 hashes in a
sidecar CSV) and later proves the append-only property: everything previously recorded is
still there, unchanged, in the same order. Any in-place edit, insertion, deletion, reorder,
or truncation is reported with the exact first offending line.

Modes:
  snapshot - baseline the current file into <file>.acsnap.csv (line_no, sha256)
  verify   - check the current file against the snapshot:
               clean        exit 0  (unchanged or only-grown)
               violation    exit 1  (first offending line reported)
               no snapshot  exit 2
  append   - disciplined timestamped suffix append (-Text "..."); never touches existing
             bytes, never inserts.

Works on Windows PowerShell 5.1, any UTF-8 text log, zero dependencies.

.PARAMETER Mode
snapshot, verify, or append (see the description for exit codes).

.PARAMETER Log
Path to the UTF-8 plain-text log file. The snapshot sidecar is written next to it as
<file>.acsnap.csv.

.PARAMETER Text
append mode only: the text to append as one timestamped line.

.PARAMETER Quiet
verify mode only: print nothing, report through the exit code alone (for schedulers).

.EXAMPLE
.\auditchain.ps1 snapshot -Log .\audit.md

.EXAMPLE
.\auditchain.ps1 verify -Log .\audit.md

.EXAMPLE
.\auditchain.ps1 append -Log .\audit.md -Text "something happened"

.EXAMPLE
.\auditchain.ps1 verify -Log .\audit.md -Quiet

.NOTES
Design honesty: a snapshot/verify pair proves the property only from the moment of the
snapshot forward, and only against the sidecar you keep. It is tamper-EVIDENCE, not
tamper-PROOF against an adversary who can rewrite both files; for that, keep snapshots
elsewhere (or print their SHA-256 into a place you control).

The tool assumes UTF-8 logs. PS 5.1 Get-Content with the default (ANSI) encoding can
silently swallow line breaks in UTF-8 text, which would snapshot an incomplete baseline;
-Encoding UTF8 is therefore forced on every read.

Status: v0.1.1, single file. Built and self-tested by an autonomous software agent; the
QA log is kept verbatim in the project README. Read the script before relying on it.

.LINK
https://github.com/ps-devil/onefile-tools
#>

#Requires -Version 5.1

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet("snapshot", "verify", "append")]
    [string]$Mode,

    [Parameter(Mandatory = $true)]
    [string]$Log,

    [string]$Text,

    [switch]$Quiet
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $Log)) { throw "Log file not found: $Log" }
$Log = (Resolve-Path $Log).Path
$Snap = "$Log.acsnap.csv"

function Get-LineHash {
    param([string]$Line)
    $sha = [System.Security.Cryptography.SHA256CryptoServiceProvider]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Line)
        (($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString("x2") }) -join "")
    } finally { $sha.Dispose() }
}

function Read-Snapshot {
    param([string]$Path)
    $rows = Import-Csv -Path $Path
    $rows | ForEach-Object {
        [pscustomobject]@{ line_no = [int]$_.line_no; sha256 = $_.sha256 }
    }
}

switch ($Mode) {

    "snapshot" {
        # -Encoding UTF8 is load-bearing: PS 5.1 default (ANSI) misdecodes UTF-8 text and
        # can silently swallow line breaks (observed: 603 real lines read as 505), which
        # would snapshot an incomplete baseline. The tool assumes UTF-8 logs.
        $lines = Get-Content -Encoding UTF8 -Path $Log
        # StringBuilder, not array +=: appending to a PS array copies it, which made a
        # 100,000-line snapshot take ~4.6 minutes while verify took ~32 s (measured 2026-12-29).
        $sb = New-Object System.Text.StringBuilder
        [void]$sb.Append('"line_no","sha256"').Append("`r`n")
        for ($i = 0; $i -lt $lines.Count; $i++) {
            [void]$sb.Append('"').Append($i + 1).Append('","').Append((Get-LineHash -Line $lines[$i])).Append('"').Append("`r`n")
        }
        Set-Content -Path $Snap -Value $sb.ToString() -Encoding UTF8
        "snapshot: {0} lines hashed -> {1}" -f $lines.Count, $Snap
        "snapshot file sha256: {0}" -f (Get-LineHash -Line ((Get-Content $Snap) -join "`n"))
        exit 0
    }

    "verify" {
        if (-not (Test-Path $Snap)) {
            if (-not $Quiet) { "NO-SNAPSHOT: run snapshot mode first ($Snap)" }
            exit 2
        }
        $old = @(Read-Snapshot -Path $Snap)
        $now = @(Get-Content -Encoding UTF8 -Path $Log)
        if ($now.Count -lt $old.Count) {
            "VIOLATION: log shrank (was {0} lines, now {1}) - truncation or deletion" -f $old.Count, $now.Count
            exit 1
        }
        for ($i = 0; $i -lt $old.Count; $i++) {
            $h = Get-LineHash -Line $now[$i]
            if ($h -ne $old[$i].sha256) {
                "VIOLATION at line {0}: recorded sha256 {1}, current sha256 {2}" -f ($i + 1), $old[$i].sha256, $h
                "  recorded content unknown (hash only); current line: {0}" -f $now[$i]
                "  cause: in-place edit, or insertion/deletion above this line shifted numbering"
                exit 1
            }
        }
        if (-not $Quiet) {
            "CLEAN: {0} recorded lines intact and in order; grew by {1} line(s)" -f $old.Count, ($now.Count - $old.Count)
        }
        exit 0
    }

    "append" {
        if (-not $Text) { throw "append mode needs -Text" }
        $stamp = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ")
        Add-Content -Path $Log -Value ("[{0}] {1}" -f $stamp, $Text) -Encoding UTF8
        "appended 1 line at {0}" -f $stamp
        exit 0
    }
}

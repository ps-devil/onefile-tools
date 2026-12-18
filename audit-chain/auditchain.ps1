# auditchain 0.1.0 - "only grew, never mutated" verification for human-readable logs
# Your log stays a plain text file. This tool snapshots it (per-line hashes, sidecar file)
# and later PROVES the append-only property: everything previously recorded is still
# there, unchanged, in the same order. Any in-place edit, insertion, deletion, reorder,
# or truncation is reported with the exact first offending line.
#
# Modes:
#   snapshot  - baseline the current file into <file>.acsnap.csv (line_no,sha256)
#   verify    - check current file against the snapshot:
#                 clean        exit 0   (unchanged or only-grown)
#                 violation    exit 1   (first offending line reported)
#                 no snapshot  exit 2
#   append    - disciplined timestamped suffix append (-Text "..."); never touches
#               existing bytes, never inserts.
#
# Works on Windows PowerShell 5.1, any UTF-8/ANSI text log, zero dependencies.
#
# Usage:
#   .\auditchain.ps1 snapshot -Log .\audit.md
#   .\auditchain.ps1 verify   -Log .\audit.md
#   .\auditchain.ps1 append   -Log .\audit.md -Text "something happened"
#   .\auditchain.ps1 verify   -Log .\audit.md -Quiet     # exit code only (scheduler)
#
# Design honesty: a snapshot/verify pair proves the property only from the moment of the
# snapshot forward, and only against the sidecar you keep. It is tamper-EVIDENCE, not
# tamper-PROOF against an adversary who can rewrite both files; for that, keep snapshots
# elsewhere (or print their SHA-256 into a place you control).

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
        $out = @('"line_no","sha256"')
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $out += ('"{0}","{1}"' -f ($i + 1), (Get-LineHash -Line $lines[$i]))
        }
        Set-Content -Path $Snap -Value ($out -join "`r`n") -Encoding UTF8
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

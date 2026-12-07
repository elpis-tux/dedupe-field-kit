<#
.SYNOPSIS
  Delete byte-verified duplicates produced by Find-Duplicates.ps1,
  keeping exactly one copy per group.

.DESCRIPTION
  Safety rules, all enforced here rather than left to the operator:

  * A group is skipped entirely if its keeper no longer exists.
  * Files under protected paths are never deleted, even when they are
    listed as duplicates. By default this covers Steam libraries and
    app-internal multi-version folders (Quark, DingTalk): those files
    are managed by their apps, and deleting individual copies breaks
    updates. Clean those by uninstalling old versions, not file-by-file.
  * Every deleted path is written to an audit log.
  * Supports -WhatIf: run it first and read what *would* happen.

.PARAMETER ResultsFile
  results.json written by Find-Duplicates.ps1.

.PARAMETER AuditLog
  Where to record every deleted path.
  Defaults to deleted.log next to the results file.

.PARAMETER ProtectedPattern
  Regex for paths that must never be deleted.
  Override to match your own environment.

.EXAMPLE
  # Dry run first:
  .\Remove-Duplicates.ps1 -ResultsFile C:\Temp\dedupe-scan\results.json -WhatIf
  # Then for real:
  .\Remove-Duplicates.ps1 -ResultsFile C:\Temp\dedupe-scan\results.json
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
  [Parameter(Mandatory = $true)][string]$ResultsFile,
  [string]$AuditLog,
  [string]$ProtectedPattern = '\\(steam|steamapps|Quark|DingDing)\\'
)

[Console]::OutputEncoding = [Text.Encoding]::UTF8
if (-not $AuditLog) { $AuditLog = Join-Path (Split-Path $ResultsFile) 'deleted.log' }

$groups = Get-Content $ResultsFile -Raw -Encoding UTF8 | ConvertFrom-Json
$w = New-Object IO.StreamWriter($AuditLog, $true, [Text.Encoding]::UTF8)
$w.AutoFlush = $true

$del = 0; $gone = 0; $fail = 0; $skipProtected = 0; $skipGroup = 0; $bytes = 0L
$free0 = $null

foreach ($g in $groups) {
  if ($g.keeper -match $ProtectedPattern) { continue }
  if (-not (Test-Path $g.keeper)) { $skipGroup++; continue }
  foreach ($d in $g.dupes) {
    if ($d -match $ProtectedPattern) { $skipProtected++; continue }
    if (-not (Test-Path $d)) { $gone++; continue }
    if ($PSCmdlet.ShouldProcess($d, 'Delete duplicate')) {
      try {
        Remove-Item -LiteralPath $d -Force -ErrorAction Stop
        $del++; $bytes += $g.size; $w.WriteLine($d)
      } catch { $fail++ }
    }
  }
}
$w.Close()

Write-Output "deleted=$del gone=$gone fail=$fail skipProtected=$skipProtected skipGroup=$skipGroup freedGB=$([math]::Round($bytes / 1GB, 2))"
Write-Output "audit log: $AuditLog"

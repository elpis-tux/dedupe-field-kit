<#
.SYNOPSIS
  Preview duplicate cleanup, or delete verified duplicates with -Apply.
.DESCRIPTION
  Provide the same absolute filesystem roots used by the scan. The report
  supplies candidates only: both paths must still be in scope, neither may
  be a link or protected, and contents are compared again before deletion.
  Run on a directory that is not being actively modified by other programs.
.EXAMPLE
  .\Remove-Duplicates.ps1 -ResultsFile C:\Temp\results.json -Roots 'D:\Downloads'
.EXAMPLE
  .\Remove-Duplicates.ps1 -ResultsFile C:\Temp\results.json -Roots 'D:\Downloads' -Apply
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
  [Parameter(Mandatory = $true)][string]$ResultsFile,
  [Parameter(Mandatory = $true)][string[]]$Roots,
  [switch]$Apply,
  [string]$AuditLog,
  [string]$ProtectedPattern
)

$ErrorActionPreference = 'Stop'
$windows = [IO.Path]::DirectorySeparatorChar -eq '\'
$comparison = if ($windows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
$comparer = if ($windows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
$separator = [IO.Path]::DirectorySeparatorChar
$protected = [regex]::new('(?i)(^|[\\/])(steam|steamapps|Quark|DingDing|DingTalk|db_storage)([\\/]|$)|\.(db|db-wal|db-shm)$')
$extra = if ($ProtectedPattern) { [regex]::new($ProtectedPattern, 'IgnoreCase') }

function Get-NormalPath([string]$Path) {
  if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Missing filesystem path.' }
  if ($windows) {
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2).Contains(':')) {
      throw "Expected an absolute local drive path: $Path"
    }
    foreach ($part in ($Path.Substring(3) -split '[\\/]')) {
      if (($part -ne '.' -and $part -ne '..' -and $part -match '[ .]$') -or
          $part -match '~[0-9]|^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.|$)') {
        throw "Unsupported Windows path: $Path"
      }
    }
  } elseif (-not [IO.Path]::IsPathRooted($Path)) { throw "Expected an absolute path: $Path" }
  $full = [IO.Path]::GetFullPath($Path)
  if ($full -eq [IO.Path]::GetPathRoot($full)) { return $full }
  return $full.TrimEnd($separator)
}

function Assert-NoLink([string]$Path) {
  # Check every component, including ancestors above an explicitly named root.
  $current = $Path
  while ($current) {
    if ([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) {
      throw "Linked or redirected path: $current"
    }
    $current = [IO.Path]::GetDirectoryName($current)
  }
}

function Test-InScope([string]$Path) {
  foreach ($root in $scope) {
    if ($Path.StartsWith($root, $comparison)) { return $true }
  }
  return $false
}

function Test-Protected([string]$Path) {
  return ($protected.IsMatch($Path) -or ($null -ne $extra -and $extra.IsMatch($Path)))
}

$scope = @(foreach ($root in $Roots) {
  $path = Get-NormalPath $root
  if (-not [IO.Directory]::Exists($path)) { throw "Scan root does not exist: $path" }
  Assert-NoLink $path
  if ($path.EndsWith([string]$separator)) { $path } else { "$path$separator" }
})
$report = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultsFile)
$report = Get-NormalPath $report
if (-not $AuditLog) { $AuditLog = Join-Path (Split-Path -LiteralPath $report) 'deleted.log' }
$audit = Get-NormalPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($AuditLog))
if ($comparer.Equals($audit, $report)) { throw 'Audit log must not be the results file.' }
$raw = Get-Content -LiteralPath $report -Raw -Encoding UTF8
$groups = @()
if (-not [string]::IsNullOrWhiteSpace($raw)) {
  $groups = @((ConvertFrom-Json -InputObject $raw) | Where-Object { $null -ne $_ })
}
$keepers = [Collections.Generic.HashSet[string]]::new($comparer)
foreach ($g in $groups) {
  try { [void]$keepers.Add((Get-NormalPath $g.keeper)) } catch {}
}
if ($keepers.Contains($audit)) { throw 'Audit log must not be a keeper.' }
# Refuse an audit path that the input report also lists as a candidate.
foreach ($g in $groups) {
  foreach ($d in $g.dupes) {
    try { $path = Get-NormalPath $d } catch { continue }
    if ($comparer.Equals($audit, $path)) { throw 'Audit log must not be a deletion candidate.' }
  }
}

if (-not ('DedupeFieldKit.ByteCompare' -as [type])) {
  Add-Type -TypeDefinition @'
using System.IO;
namespace DedupeFieldKit {
  public static class ByteCompare {
    static void Fill(Stream stream, byte[] buffer, int count) {
      int offset = 0;
      while (offset < count) {
        int read = stream.Read(buffer, offset, count - offset);
        if (read == 0) throw new EndOfStreamException();
        offset += read;
      }
    }
    public static bool Equal(FileStream a, FileStream b) {
      long remaining = a.Length;
      if (remaining <= 0 || remaining != b.Length) return false;
      byte[] left = new byte[65536], right = new byte[65536];
      a.Position = 0;
      b.Position = 0;
      while (remaining > 0) {
        int count = (int)System.Math.Min(remaining, left.Length);
        Fill(a, left, count);
        Fill(b, right, count);
        for (int i = 0; i < count; i++) if (left[i] != right[i]) return false;
        remaining -= count;
      }
      return a.ReadByte() == -1 && b.ReadByte() == -1;
    }
  }
}
'@
}

$seen = [Collections.Generic.HashSet[string]]::new($comparer)
$deleted = 0; $preview = 0; $skipped = 0; $bytes = 0L; $writer = $null
try {
  foreach ($g in $groups) {
    try {
      $keeper = Get-NormalPath $g.keeper
      if (-not (Test-InScope $keeper) -or (Test-Protected $keeper)) { throw 'Keeper is out of scope or protected.' }
      Assert-NoLink $keeper
      $keepStream = [IO.File]::OpenRead($keeper)
    } catch {
      $skipped++
      Write-Warning ("Skipping group: " + $_.Exception.Message)
      continue
    }
    try {
      foreach ($d in $g.dupes) {
        try {
          $path = Get-NormalPath $d
          if (-not (Test-InScope $path) -or (Test-Protected $path) -or
              $keepers.Contains($path) -or $comparer.Equals($report, $path)) {
            throw "Protected, also a keeper, or outside the scan roots: $path"
          }
          if (-not $seen.Add($path)) { continue }
          Assert-NoLink $path
          if ($windows -and @(Get-Item -LiteralPath $path -Stream '*' | Where-Object Stream -ne ':$DATA').Count) {
            throw "Candidate has alternate data streams: $path"
          }
          # Ask before comparing when confirmation is requested, so waiting
          # at a prompt can't make the later comparison stale.
          $delete = $false
          if ($Apply -and -not $WhatIfPreference) { $delete = $PSCmdlet.ShouldProcess($path, 'Recheck and delete duplicate') }
          if ($delete) {
            if ($null -eq $writer) {
              Assert-NoLink (Split-Path -LiteralPath $audit)
              if ([IO.File]::Exists($audit)) { Assert-NoLink $audit }
              $writer = [IO.StreamWriter]::new($audit, $true, [Text.Encoding]::UTF8)
              $writer.AutoFlush = $true
            }
            Assert-NoLink $path
          }
          $copyStream = [IO.File]::OpenRead($path)
          try {
            if (-not [DedupeFieldKit.ByteCompare]::Equal($keepStream, $copyStream)) {
              throw "Contents no longer match: $path"
            }
            $length = $copyStream.Length
            $written = [IO.File]::GetLastWriteTimeUtc($path)
            $created = [IO.File]::GetCreationTimeUtc($path)
          } finally { $copyStream.Dispose() }

          if (-not $delete) {
            $preview++
            Write-Output "preview: $path (keep: $keeper)"
            continue
          }
          Assert-NoLink $path
          $current = [IO.FileInfo]::new($path)
          if ($current.Length -ne $length -or $current.LastWriteTimeUtc -ne $written -or
              $current.CreationTimeUtc -ne $created) { throw "Candidate changed during comparison: $path" }
          Remove-Item -LiteralPath $path -Force -Confirm:$false -ErrorAction Stop
          $deleted++; $bytes += $length
          $writer.WriteLine($path)
        } catch {
          $skipped++
          Write-Warning $_.Exception.Message
          if ($null -ne $writer) { $writer.Flush() }
        }
      }
    } finally { $keepStream.Dispose() }
  }
} finally { if ($null -ne $writer) { $writer.Dispose() } }

Write-Output "deleted=$deleted preview=$preview skipped=$skipped freedGB=$([math]::Round($bytes / 1GB, 2))"
if ($null -ne $writer) { Write-Output "audit log: $audit" }

<#
.SYNOPSIS
  Resumable, byte-verified duplicate file scanner for very large folder trees.

.DESCRIPTION
  Three phases, designed for scans that run for hours over hundreds of
  thousands of files:

    Phase 1  Enumerate all files and group by exact byte size.
             Files with a unique size can never have a duplicate and are
             never read.
    Phase 2  Compute SHA-256 exactly once per same-size candidate.
             Every hash is appended to a checkpoint CSV the moment it is
             computed, so a killed/crashed/rebooted scan resumes where it
             stopped instead of starting over.
    Phase 3  Group candidates by (size, hash), then confirm every duplicate
             byte-for-byte against the keeper before it is reported.
             A hash match alone never puts a file on the deletion list.

  The scanner is strictly read-only. Deletion lives in
  Remove-Duplicates.ps1 and is a separate, human-confirmed step.

.PARAMETER Roots
  One or more folders to scan, e.g. 'D:\Download','D:\Downloads'.

.PARAMETER WorkDir
  Folder for the log, checkpoint CSV and results JSON.
  Defaults to $env:TEMP\dedupe-scan.

.PARAMETER SeedCheckpoint
  Optional path to a checkpoint CSV from a previous scan. Paths already
  hashed there are not hashed again (useful when re-scanning overlapping
  trees). Note: a seeded entry is trusted as-is; if a file changed content
  at the same path since the seed scan, it will not be re-hashed.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Find-Duplicates.ps1 `
    -Roots 'D:\Download','D:\Downloads'
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][string[]]$Roots,
  [string]$WorkDir = "$env:TEMP\dedupe-scan",
  [string]$SeedCheckpoint
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

if (-not (Test-Path $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir | Out-Null }
$logFile  = Join-Path $WorkDir 'scan.log'
$csvFile  = Join-Path $WorkDir 'hashes.csv'
$resFile  = Join-Path $WorkDir 'results.json'

function Log([string]$m) {
  "{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $m | Out-File $logFile -Append -Encoding utf8
}

# --- Keep the machine awake while scanning (values must be UInt32;
#     the hex literal 0x80000001 is parsed as a signed negative and fails) ---
Add-Type -Namespace Win32 -Name Power -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);
'@
[Win32.Power]::SetThreadExecutionState([uint32]2147483649) | Out-Null  # ES_CONTINUOUS | ES_SYSTEM_REQUIRED

# --- Exclusions: files that must never be hashed or reported -------------
# Database files of chat apps change constantly and are referenced by the
# app; zero-byte files carry no reclaimable space.
function Test-Excluded([string]$path, [long]$size) {
  if ($size -le 0) { return $true }
  if ($path -match '\\db_storage\\') { return $true }
  if ($path -match '\.(db|db-wal|db-shm)$') { return $true }
  return $false
}

try {
  # ================= Phase 1: group by size =================
  Log 'phase1 start'
  $bySize = @{}
  $total = 0
  foreach ($root in $Roots) {
    Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue |
      ForEach-Object {
        $total++
        if (Test-Excluded $_.FullName $_.Length) { return }
        $k = [string]$_.Length
        if ($bySize.ContainsKey($k)) { $bySize[$k].Add($_.FullName) | Out-Null }
        else { $l = New-Object System.Collections.ArrayList; $l.Add($_.FullName) | Out-Null; $bySize[$k] = $l }
      }
  }
  $candidates = New-Object System.Collections.ArrayList
  foreach ($k in $bySize.Keys) {
    if ($bySize[$k].Count -gt 1) { foreach ($p in $bySize[$k]) { $candidates.Add($p) | Out-Null } }
  }
  Log "phase1 done total=$total candidates=$($candidates.Count)"

  # ================= Phase 2: hash once, checkpoint every file ============
  $done = @{}
  if ($SeedCheckpoint -and (Test-Path $SeedCheckpoint)) { Copy-Item $SeedCheckpoint $csvFile -Force }
  if (Test-Path $csvFile) {
    foreach ($line in [IO.File]::ReadLines($csvFile)) {
      # Format: "path",size,hash  -- path is quoted, may contain commas,
      # so parse size/hash from the right.
      $i = $line.LastIndexOf(',')
      if ($i -lt 0) { continue }
      $hash = $line.Substring($i + 1)
      $rest = $line.Substring(0, $i)
      $j = $rest.LastIndexOf(',')
      if ($j -lt 0) { continue }
      $path = $rest.Substring(0, $j).Trim('"')
      $done[$path] = $true
    }
  }
  Log "phase2 resume: $($done.Count) already hashed"

  $w = New-Object IO.StreamWriter($csvFile, $true, [Text.Encoding]::UTF8)
  $w.AutoFlush = $true
  $new = 0; $errs = 0
  foreach ($p in $candidates) {
    if ($done.ContainsKey($p)) { continue }
    try {
      $fi = Get-Item -LiteralPath $p -ErrorAction Stop
      $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash
      $w.WriteLine('"' + $p.Replace('"', '""') + '",' + $fi.Length + ',' + $h)
      $new++
      if ($new % 500 -eq 0) { Log "hashed +$new" }
    } catch { $errs++ }  # vanished or locked mid-scan: normal on a live disk
  }
  $w.Close()
  Log "phase2 done new=$new errors=$errs"

  # ================= Phase 3: byte-for-byte confirmation ==================
  $groups = @{}
  foreach ($line in [IO.File]::ReadLines($csvFile)) {
    $i = $line.LastIndexOf(',')
    if ($i -lt 0) { continue }
    $hash = $line.Substring($i + 1)
    $rest = $line.Substring(0, $i)
    $j = $rest.LastIndexOf(',')
    if ($j -lt 0) { continue }
    $size = [int64]$rest.Substring($j + 1)
    $path = $rest.Substring(0, $j).Trim('"')
    $inScope = $false
    foreach ($root in $Roots) { if ($path.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { $inScope = $true; break } }
    if (-not $inScope) { continue }
    $key = "$size|$hash"
    if ($groups.ContainsKey($key)) { $groups[$key].Add($path) | Out-Null }
    else { $l = New-Object System.Collections.ArrayList; $l.Add($path) | Out-Null; $groups[$key] = $l }
  }

  function Test-ByteEqual([string]$a, [string]$b) {
    $fa = [IO.File]::OpenRead($a); $fb = [IO.File]::OpenRead($b)
    try {
      if ($fa.Length -ne $fb.Length) { return $false }
      $ba = New-Object byte[] 1048576; $bb = New-Object byte[] 1048576
      while ($true) {
        $ra = $fa.Read($ba, 0, $ba.Length); $rb = $fb.Read($bb, 0, $bb.Length)
        if ($ra -ne $rb) { return $false }
        if ($ra -eq 0) { return $true }
        $sa = New-Object byte[] $ra; [Array]::Copy($ba, $sa, $ra)
        $sb = New-Object byte[] $rb; [Array]::Copy($bb, $sb, $rb)
        if (-not [System.Linq.Enumerable]::SequenceEqual($sa, $sb)) { return $false }
      }
    } finally { $fa.Close(); $fb.Close() }
  }

  $results = New-Object System.Collections.ArrayList
  $checked = 0
  foreach ($key in $groups.Keys) {
    $paths = $groups[$key]
    if ($paths.Count -lt 2) { continue }
    $checked++
    if ($checked % 500 -eq 0) { Log "phase3 checked $checked" }
    $size = [int64]($key -split '\|')[0]
    $keeper = $paths[0]
    $dupes = New-Object System.Collections.ArrayList
    for ($n = 1; $n -lt $paths.Count; $n++) {
      try { if (Test-ByteEqual $keeper $paths[$n]) { $dupes.Add($paths[$n]) | Out-Null } } catch {}
    }
    if ($dupes.Count -gt 0) {
      $results.Add([pscustomobject]@{ size = $size; keeper = $keeper; dupes = @($dupes) }) | Out-Null
    }
  }
  $reclaim = ($results | ForEach-Object { $_.size * $_.dupes.Count } | Measure-Object -Sum).Sum
  $json = $results | ConvertTo-Json -Depth 3
  [IO.File]::WriteAllText($resFile, $json, (New-Object Text.UTF8Encoding($false)))
  Log "phase3 confirmed groups=$($results.Count) reclaimGB=$([math]::Round($reclaim / 1GB, 2))"
  Log 'DONE'
} finally {
  [Win32.Power]::SetThreadExecutionState([uint32]2147483648) | Out-Null  # restore
}

# Standalone regression test: powershell -NoProfile -File tests\Remove-Duplicates.Tests.ps1
$ErrorActionPreference = 'Stop'
$script = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts/Remove-Duplicates.ps1'
$base = Join-Path ([IO.Path]::GetTempPath()) ('dedupe-test-' + [guid]::NewGuid())
$root = Join-Path $base 'scan'
$outside = Join-Path $base 'scan-sibling'
[void][IO.Directory]::CreateDirectory($root)
[void][IO.Directory]::CreateDirectory($outside)
function Assert-True($condition, [string]$message) { if (-not $condition) { throw $message } }
try {
  $keeper = Join-Path $root 'keep[1].txt'
  $same = Join-Path $root 'same.txt'
  $changed = Join-Path $root 'changed.txt'
  $previousKeeperCandidate = Join-Path $root 'other-keep.txt'
  $noKeeperCandidate = Join-Path $root 'no-keeper.txt'
  $out = Join-Path $outside 'out.txt'
  $protectedDir = Join-Path $root 'Steam'
  [void][IO.Directory]::CreateDirectory($protectedDir)
  $protected = Join-Path $protectedDir 'same.txt'
  foreach ($path in @($keeper, $same, $changed, $previousKeeperCandidate, $noKeeperCandidate, $out, $protected)) {
    [IO.File]::WriteAllText($path, ('a' * 65536) + 'b')
  }
  $report = Join-Path $base 'results.json'
  $groups = @(
    @{keeper=$keeper; dupes=@($same,$same,$changed,$out,$keeper,$protected,$previousKeeperCandidate); size=65537},
    @{keeper=$previousKeeperCandidate; dupes=@(); size=65537},
    @{keeper=(Join-Path $root 'missing'); dupes=@($noKeeperCandidate); size=65537}
  )
  [IO.File]::WriteAllText($report, (ConvertTo-Json -InputObject $groups -Depth 4))
  [IO.File]::WriteAllText($changed, ('a' * 65536) + 'c') # Same size, changed after scan.
  $audit = Join-Path $base 'deleted.log'
  $preview = & $script -Roots $root -ResultsFile $report
  Assert-True (($preview -join ' ') -match 'deleted=0 preview=1') 'Default must preview exactly one matching copy.'
  Assert-True ([IO.File]::Exists($same)) 'Default preview deleted a file.'
  Assert-True (-not [IO.File]::Exists($audit)) 'Preview wrote an audit log.'
  $whatIf = & $script -Roots $root -ResultsFile $report -Apply -WhatIf
  Assert-True ([IO.File]::Exists($same)) '-Apply -WhatIf deleted a file.'
  Assert-True (-not [IO.File]::Exists($audit)) '-Apply -WhatIf wrote an audit log.'
  $applied = & $script -Roots $root -ResultsFile $report -Apply
  Assert-True (($applied -join ' ') -match 'deleted=1 preview=0') 'Apply must delete exactly one matching copy.'
  Assert-True (-not [IO.File]::Exists($same)) 'Verified copy survived.'
  foreach ($path in @($keeper, $changed, $previousKeeperCandidate, $noKeeperCandidate, $out, $protected)) {
    Assert-True ([IO.File]::Exists($path)) "Removed an unsafe candidate: $path"
  }
  Assert-True (([IO.File]::ReadAllLines($audit) -join '') -eq $same) 'Audit log listed the wrong file.'
  'PASS: preview, WhatIf, changed same-size file, keeper protection, missing keeper, scope, protected path and audit.'
} finally { Remove-Item -LiteralPath $base -Recurse -Force }

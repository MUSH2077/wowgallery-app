<#
.SYNOPSIS
Installs the repository's versioned .githooks (pre-commit & pre-push leak guards)
into the current Git repository via core.hooksPath.
#>
[CmdletBinding()]
param(
  [string]$RepoRoot
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
  $RepoRoot = (git rev-parse --show-toplevel).Trim()
  if ($LASTEXITCODE -ne 0) { throw 'Not inside a Git repository.' }
}

$hooksDir = Join-Path $RepoRoot '.githooks'
if (-not (Test-Path -LiteralPath $hooksDir)) {
  throw "Hooks directory not found: $hooksDir"
}

git -C $RepoRoot config core.hooksPath .githooks
if ($LASTEXITCODE -ne 0) { throw 'Failed to configure core.hooksPath.' }

Write-Output "Configured core.hooksPath = .githooks for $RepoRoot"

$ErrorActionPreference='Stop'
. "$PSScriptRoot/signing_ledger.ps1"
$dir=Join-Path ([IO.Path]::GetTempPath()) ("host-ledger-"+[guid]::NewGuid())
function Assert-Rejected($Record){
  $held=$null
  try {$held=Start-HostSigning $dir 2 $Record}
  catch {return}
  finally {if ($held){$held.Dispose()}}
  throw 'Unexpected duplicate reservation'
}
$a=@{code=3;version='0.3.0-beta.1';digest='alpha'}
$b=@{code=4;version='0.3.0';digest='release'}
$first=Start-HostSigning $dir 2 $a
try {Assert-Rejected $b} finally {$first.Dispose()}
Assert-Rejected $a
Assert-Rejected @{code=3;version='0.4.0';digest='other'}
Assert-Rejected @{code=4;version='0.3.0-beta.1';digest='other'}
Assert-Rejected @{code=1;version='0.1.0';digest='old'}
$second=Start-HostSigning $dir 3 $b
$second.Dispose()
Assert-Rejected $b
Write-Output 'Exclusive ledger, interrupted claim, duplicate, downgrade and forward reservation passed'

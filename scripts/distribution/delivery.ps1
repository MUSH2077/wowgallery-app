# Use only from reviewed scripts. A plan has no side effects.
function Invoke-DeliveryGate {
  param(
    [Parameter(Mandatory)][string]$Action,
    [Parameter(Mandatory)][ValidateSet('plan','claim','check','finish')][string]$Phase,
    [Parameter(Mandatory)][string]$Review,
    [string]$Confirmation,
    [string[]]$Inputs
  )
  $params=@($Action,$Phase,'--review',$Review) + $Inputs
  if($Phase -ne 'plan') {
    if($Confirmation -cnotmatch '^[a-f0-9]{64}$'){throw 'Missing exact owner confirmation'}
    $params+=@('--confirm',$Confirmation)
  }
  $result=& python -I "$PSScriptRoot/delivery.py" @params
  if($LASTEXITCODE){throw "Release policy stopped $Action at $Phase"}
  if($Phase -ne 'finish'){
    $proposal=$result|ConvertFrom-Json
    if($proposal.request.operation -cne $Action -or $proposal.requestSha256 -cnotmatch '^[a-f0-9]{64}$'){
      throw 'Invalid release plan'
    }
    if($Phase -ne 'plan' -and $proposal.requestSha256 -cne $Confirmation){throw 'Changed plan'}
    return $proposal
  }
}

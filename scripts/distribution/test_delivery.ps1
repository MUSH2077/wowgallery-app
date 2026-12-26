# No key material, networking, live decision file or production receipt.
$ErrorActionPreference='Stop'
$hostRepo=Test-Path -LiteralPath 'client/pubspec.yaml'
$dir=[IO.Directory]::CreateTempSubdirectory('delivery-test-').FullName
try {
  foreach($file in Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1'){
    $tokens=$null
    $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if($errors.Count){throw "Bad PowerShell in $($file.Name)"}
  }
  . "$PSScriptRoot/delivery.ps1"
  $start=[datetime]::UtcNow.AddMinutes(-1)
  @{tier='L2';from=$start.ToString('yyyy-MM-ddTHH:mm:ssZ');until=$start.AddHours(1).ToString('yyyy-MM-ddTHH:mm:ssZ')} |
    ConvertTo-Json | Set-Content -LiteralPath "$dir/review.json"
  foreach($key in 'owner-request','scope','validation','recovery'){
    Set-Content -LiteralPath "$dir/$key.md" -Value 'synthetic evidence'
  }
  $signer=Get-Command "$PSScriptRoot/sign_catalog.ps1"
  $allowed=@(($signer.Parameters.Role.Attributes|Where-Object {$_ -is [Management.Automation.ValidateSetAttribute]}).ValidValues)
  $expected=if($hostRepo){'base'}else{'sites'}
  if($allowed.Count -ne 1 -or $allowed[0] -cne $expected){throw 'Wrong signing authority'}
  if($hostRepo){
    $result=& "$PSScriptRoot/sign_catalog.ps1" -Role base -Source plugins -Output plugins/bundled -Dart 'unused' -Review $dir
    $plan=$result|ConvertFrom-Json
    if($plan.authorized -ne $false -or $plan.request.operation -cne 'sign-base' -or
       $plan.request.inputs.signingSha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'Bad preview'}
  } else {
    # Stop the normal public checkout before requesting credentials.
    $failed=$false
    try {
      & "$PSScriptRoot/sign_catalog.ps1" -Role sites -Source plugins -Output $dir -Dart 'unused' -Review $dir -InitialRelease
    } catch {
      $failed=$_.Exception.Message -like '*signed history*'
    }
    if(!$failed){throw 'Unexpected bootstrap'}
  }
  'PowerShell entry points verified without signing.'
} finally {
  # Remove only the synthetic files from this invocation.
  foreach($file in 'owner-request.md','scope.md','validation.md','recovery.md','review.json'){
    $path=Join-Path $dir $file
    if(Test-Path -LiteralPath $path){[IO.File]::Delete($path)}
  }
  [IO.Directory]::Delete($dir)
}

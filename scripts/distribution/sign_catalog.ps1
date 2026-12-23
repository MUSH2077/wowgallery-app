# Sign reviewed, generated sources using a Windows account-bound key.
# Output must contain the previous signed distribution from this channel.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidateSet('base')][string]$Role,
  [Parameter(Mandatory)][string]$Source,
  [Parameter(Mandatory)][string]$Output,
  [Parameter(Mandatory)][string]$Dart,
  [string]$Packages='client/.dart_tool/package_config.json',
  [Parameter(Mandatory)][string]$Review,
  [string]$ConfirmRequest,
  [switch]$InitialRelease
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/delivery.ps1"
if ($InitialRelease) { throw 'This publisher already has a signed history' }
$pin = @{
  base='4ec3e8ef3975e0e1f14c54a9a5bcfd8e323f70d839d67202255561e2f4053e75'
}[$Role]
$catalog = @(Get-Content -Raw -LiteralPath "$Source/catalog.json" | ConvertFrom-Json)
$baseIds = @('device','webdav','smb')
if (Compare-Object $baseIds $catalog) {throw 'Unexpected base catalog'}
foreach ($id in $catalog) {
  if ($id -cnotmatch '^[a-z][a-z0-9_.-]{0,63}$') {throw 'Invalid plugin ID'}
  $manifest=Get-Content -LiteralPath "$Source/$id/manifest.json" -Raw | ConvertFrom-Json
  if ($manifest.publisher -cne "wowgallery.$Role" -or $manifest.id -cne $id) {throw "Wrong publisher or ID for $id"}
  if ((Get-Content -Raw -LiteralPath "$Source/$id/main.dart") -match "['""]client_secret['""]\s*:\s*['""][a-zA-Z0-9_-]{8,}") {throw "Embedded OAuth secret in $id"}
}
$options=@("--packages=$Packages","$PSScriptRoot/../release_source_plugins.dart",'--root',$Source,'--out',$Output,'--key-stdin','--publisher-sha256',$pin)
$action='sign-base'
$prior=$Output
$inputs=@('--source',$Source,'--previous',$prior)
$plan=Invoke-DeliveryGate $action plan $Review '' $inputs
$fingerprint=$plan.request.inputs.signingSha256
if($plan.request.inputs.keySha256 -cne $pin){throw 'Publisher drift'}
if(!$ConfirmRequest){
  $plan | ConvertTo-Json -Depth 10
  return
}
$options+=@('--expected-input-sha256',$fingerprint)
$null=Invoke-DeliveryGate $action claim $Review $ConfirmRequest $inputs
$protected=[IO.File]::ReadAllBytes("$env:LOCALAPPDATA/WowGallery/Signing/$Role.dpapi")
$seed=[Security.Cryptography.ProtectedData]::Unprotect($protected,$null,'CurrentUser')
try {
  $null=Invoke-DeliveryGate $action check $Review $ConfirmRequest $inputs
  [Convert]::ToBase64String($seed) | & $Dart @options
  if($LASTEXITCODE){throw 'Catalog signing failed'}
} finally {
  [Array]::Clear($seed,0,$seed.Length)
}
Invoke-DeliveryGate $action finish $Review $ConfirmRequest @('--output',"$Output/index.json")

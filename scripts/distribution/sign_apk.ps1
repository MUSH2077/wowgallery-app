# Offline only. Use a reviewed checkout and independently confirmed digests.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Apk,
  [Parameter(Mandatory)][string]$Output,
  [Parameter(Mandatory)][string]$Dart,
  [Parameter(Mandatory)][string]$BuildTools,
  [Parameter(Mandatory)][ValidateRange(2,2100000000)][int]$PreviousCode,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$Revision,
  [Parameter(Mandatory)][string]$Review,
  [string]$ConfirmRequest,
  [Parameter(Mandatory)][string]$Tag
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/signing_ledger.ps1"
. "$PSScriptRoot/delivery.ps1"
$vault="$env:LOCALAPPDATA/WowGallery/Signing"
$ledger="$env:LOCALAPPDATA/WowGallery/HostReleases"
$policy="$PSScriptRoot/release.py"
function Assert-ReviewedInput {
  $head=git rev-parse HEAD
  if($LASTEXITCODE -or $head -cne $Revision){throw 'Unreviewed revision'}
  $dirty=git status --porcelain --untracked-files=all
  if($LASTEXITCODE -or $dirty){throw 'Expected clean checkout'}
  if ((Get-FileHash -LiteralPath $Apk).Hash -ne $ExpectedSha256){throw 'Unexpected input digest'}
}
Assert-ReviewedInput
$identity=& python -I $policy --tag $Tag
if($LASTEXITCODE){throw 'Invalid release version'}
$v=$identity|ConvertFrom-Json
if ($v.versionCode -le $PreviousCode -or $v.certificate -cne 'fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92'){throw 'Unreviewed identity'}
if ([IO.Path]::GetFileName($Output) -cne $v.apk){throw 'Unexpected file name'}
foreach($file in $Output,"$Output.sha256","$Output.isolation.json","$Output.receipt.json"){
  if(Test-Path -LiteralPath $file){throw 'Keep frozen outputs. Use verification for retries.'}
}
$badging=& "$BuildTools/aapt2.exe" dump badging $Apk
$expected="package: name='$($v.package)' versionCode='$($v.versionCode)' versionName='$($v.version)' "
if ($LASTEXITCODE -or !$badging[0].StartsWith($expected) -or ($badging -match '^application-debuggable')){throw 'Invalid input identity'}
$verify=& java -jar "$BuildTools/lib/apksigner.jar" verify $Apk 2>&1
if (!$LASTEXITCODE -or !($verify -match 'Missing META-INF/MANIFEST.MF|No signatures')){throw 'Expected unsigned release'}
$inputs=@('--apk',$Apk,'--tag',$Tag,'--previous-code',"$PreviousCode",'--expected',$ExpectedSha256)
if(!$ConfirmRequest){
  Invoke-DeliveryGate sign-apk plan $Review '' $inputs | ConvertTo-Json -Depth 10
  return
}
& $Dart --packages=client/.dart_tool/package_config.json scripts/verify_apk_isolation.dart --mode release --apk $Apk --output "$Output.isolation.json"
if($LASTEXITCODE){throw 'APK isolation failed'}
Assert-ReviewedInput
$record=[ordered]@{revision=$Revision;version=$v.version;code=$v.versionCode;channel=$v.channel;digest=$ExpectedSha256;utc=[datetime]::UtcNow.ToString('o')}
$null=Invoke-DeliveryGate sign-apk claim $Review $ConfirmRequest $inputs
$secret=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes("$vault/application.dpapi"),$null,'CurrentUser')
$lock=$null
try {
  $password=[Convert]::ToBase64String($secret)
  $cert=[Security.Cryptography.X509Certificates.X509Certificate2]::new("$vault/wowgallery.p12",$password,[Security.Cryptography.X509Certificates.X509KeyStorageFlags]::EphemeralKeySet)
  try {
    if(!$cert.HasPrivateKey -or $cert.GetCertHashString('SHA256') -ne $v.certificate){throw 'Unexpected application key'}
  } finally { $cert.Dispose() }
  Assert-ReviewedInput
  $null=Invoke-DeliveryGate sign-apk check $Review $ConfirmRequest $inputs
  $lock=Start-HostSigning $ledger $PreviousCode $record
  $env:WG_OFFLINE_STORE_PASSWORD=$password
  & java -jar "$BuildTools/lib/apksigner.jar" sign --ks "$vault/wowgallery.p12" --ks-key-alias wowgallery --ks-pass env:WG_OFFLINE_STORE_PASSWORD --v4-signing-enabled false --out $Output $Apk
  if($LASTEXITCODE){throw 'Signing outcome uncertain. Retain the claim.'}
} finally {
  $env:WG_OFFLINE_STORE_PASSWORD=$null
  $password=$null
  [Array]::Clear($secret,0,$secret.Length)
  if($lock){$lock.Dispose()}
}
Assert-ReviewedInput
& python -I $policy --tag $Tag --apk $Output --tools $BuildTools
if($LASTEXITCODE){throw 'Signed identity failed. Do not reissue.'}
$hash=(Get-FileHash -LiteralPath $Output).Hash.ToLowerInvariant()
"$hash  $($v.apk)" | Set-Content -LiteralPath "$Output.sha256" -Encoding ascii
$record['signedSha256']=$hash
$record['certificate']=$v.certificate
$record|ConvertTo-Json|Set-Content -LiteralPath "$Output.receipt.json" -Encoding utf8NoBOM
Invoke-DeliveryGate sign-apk finish $Review $ConfirmRequest @('--output',$Output)
Write-Output "Verified WowGallery $Tag SHA256 $hash"

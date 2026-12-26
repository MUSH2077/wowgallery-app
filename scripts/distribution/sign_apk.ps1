# Offline only. Use a reviewed checkout and independently confirmed digests.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$ApkArm64,
  [Parameter(Mandatory)][string]$ApkArm32,
  [Parameter(Mandatory)][string]$OutputDir,
  [Parameter(Mandatory)][string]$Dart,
  [Parameter(Mandatory)][string]$BuildTools,
  [Parameter(Mandatory)][ValidateRange(2,2100000000)][int]$PreviousCode,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256Arm64,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256Arm32,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$Revision,
  [Parameter(Mandatory)][string]$DeviceQaDir,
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
  if ((Get-FileHash -LiteralPath $ApkArm64).Hash -ne $ExpectedSha256Arm64){throw 'Unexpected arm64-v8a input digest'}
  if ((Get-FileHash -LiteralPath $ApkArm32).Hash -ne $ExpectedSha256Arm32){throw 'Unexpected armeabi-v7a input digest'}
}
Assert-ReviewedInput
$identity=& python -I $policy --tag $Tag
if($LASTEXITCODE){throw 'Invalid release version'}
$v=$identity|ConvertFrom-Json
if ($v.versionCode -le $PreviousCode -or $v.certificate -cne 'fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92'){throw 'Unreviewed identity'}
$targets=@(
  [ordered]@{abi='arm64-v8a';inApk=$ApkArm64;expected=$ExpectedSha256Arm64.ToLowerInvariant();outApk=(Join-Path $OutputDir $v.apks.'arm64-v8a');abiCode=$v.abiVersionCodes.'arm64-v8a'},
  [ordered]@{abi='armeabi-v7a';inApk=$ApkArm32;expected=$ExpectedSha256Arm32.ToLowerInvariant();outApk=(Join-Path $OutputDir $v.apks.'armeabi-v7a');abiCode=$v.abiVersionCodes.'armeabi-v7a'}
)
foreach($t in $targets){
  foreach($file in $t.outApk,"$($t.outApk).sha256","$($t.outApk).isolation.json","$($t.outApk).receipt.json"){
    if(Test-Path -LiteralPath $file){throw 'Keep frozen outputs. Use verification for retries.'}
  }
  $badging=& "$BuildTools/aapt2.exe" dump badging $t.inApk
  $expectedLine="package: name='$($v.package)' versionCode='$($t.abiCode)' versionName='$($v.version)' "
  $nativeLines=@($badging | Where-Object { $_ -like 'native-code:*' })
  if ($LASTEXITCODE -or !$badging[0].StartsWith($expectedLine) -or ($badging -match '^application-debuggable') -or $nativeLines.Count -ne 1 -or $nativeLines[0].Trim() -cne "native-code: '$($t.abi)'"){
    throw "Invalid input identity for $($t.abi)"
  }
  $verify=& java -jar "$BuildTools/lib/apksigner.jar" verify $t.inApk 2>&1
  if (!$LASTEXITCODE -or !($verify -match 'Missing META-INF/MANIFEST.MF|No signatures')){throw "Expected unsigned release for $($t.abi)"}
}
$inputs=@('--apk-arm64',$ApkArm64,'--apk-arm32',$ApkArm32,'--tag',$Tag,'--previous-code',"$PreviousCode",'--expected-arm64',$ExpectedSha256Arm64,'--expected-arm32',$ExpectedSha256Arm32,'--device-qa-dir',$DeviceQaDir)
if(!$ConfirmRequest){
  Invoke-DeliveryGate sign-apk plan $Review '' $inputs | ConvertTo-Json -Depth 10
  return
}
$null=[IO.Directory]::CreateDirectory($OutputDir)
foreach($t in $targets){
  & $Dart --packages=client/.dart_tool/package_config.json scripts/verify_apk_isolation.dart --mode release --apk $t.inApk --output "$($t.outApk).isolation.json"
  if($LASTEXITCODE){throw "APK isolation failed for $($t.abi)"}
}
Assert-ReviewedInput
$pairDigestBytes=[Text.Encoding]::UTF8.GetBytes("arm64-v8a:$($ExpectedSha256Arm64.ToLowerInvariant())`narmeabi-v7a:$($ExpectedSha256Arm32.ToLowerInvariant())")
$pairDigest=([Security.Cryptography.SHA256]::HashData($pairDigestBytes)|ForEach-Object{$_.ToString('x2')}) -join ''
$record=[ordered]@{
  revision=$Revision
  version=$v.version
  code=$v.versionCode
  channel=$v.channel
  digest=$pairDigest
  digests=[ordered]@{'arm64-v8a'=$ExpectedSha256Arm64.ToLowerInvariant();'armeabi-v7a'=$ExpectedSha256Arm32.ToLowerInvariant()}
  utc=[datetime]::UtcNow.ToString('o')
}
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
  foreach($t in $targets){
    & java -jar "$BuildTools/lib/apksigner.jar" sign --ks "$vault/wowgallery.p12" --ks-key-alias wowgallery --ks-pass env:WG_OFFLINE_STORE_PASSWORD --v4-signing-enabled false --out $t.outApk $t.inApk
    if($LASTEXITCODE){throw "Signing outcome uncertain for $($t.abi). Retain the claim."}
  }
} finally {
  $env:WG_OFFLINE_STORE_PASSWORD=$null
  $password=$null
  [Array]::Clear($secret,0,$secret.Length)
  if($lock){$lock.Dispose()}
}
Assert-ReviewedInput
$signedHashes=[ordered]@{}
foreach($t in $targets){
  & python -I $policy --tag $Tag --abi $t.abi --apk $t.outApk --tools $BuildTools
  if($LASTEXITCODE){throw "Signed identity failed for $($t.abi). Do not reissue."}
  $hash=(Get-FileHash -LiteralPath $t.outApk).Hash.ToLowerInvariant()
  "$hash  $([IO.Path]::GetFileName($t.outApk))" | Set-Content -LiteralPath "$($t.outApk).sha256" -Encoding ascii
  $signedHashes[$t.abi]=$hash
  $receipt=[ordered]@{
    revision=$Revision;version=$v.version;code=$v.versionCode;abi=$t.abi;abiCode=$t.abiCode;channel=$v.channel;
    unsignedSha256=$t.expected;signedSha256=$hash;certificate=$v.certificate;utc=[datetime]::UtcNow.ToString('o')
  }
  $receipt|ConvertTo-Json|Set-Content -LiteralPath "$($t.outApk).receipt.json" -Encoding utf8NoBOM
}
Invoke-DeliveryGate sign-apk finish $Review $ConfirmRequest @('--output-arm64',$targets[0].outApk,'--output-arm32',$targets[1].outApk)
Write-Output "Verified WowGallery $Tag arm64-v8a=$($signedHashes['arm64-v8a']) armeabi-v7a=$($signedHashes['armeabi-v7a'])"

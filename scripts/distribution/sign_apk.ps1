# Run only from a reviewed checkout, with the matching named verification APK.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Apk,
  [Parameter(Mandatory)][string]$Output,
  [Parameter(Mandatory)][string]$Dart,
  [Parameter(Mandatory)][string]$BuildTools,
  [Parameter(Mandatory)][ValidateRange(1,2100000000)][int]$PreviousCode,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedSha256
)
$ErrorActionPreference='Stop'
$vault="$env:LOCALAPPDATA/WowGallery/Signing"
$pin='fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92'
$signer="$BuildTools/apksigner.bat"
if (Test-Path -LiteralPath $Output) {throw 'Choose a fresh output path'}
if ((Get-FileHash -LiteralPath $Apk).Hash -ne $ExpectedSha256) {throw 'Unexpected APK digest'}
$version=Get-Content -LiteralPath client/pubspec.yaml | Select-String '^version: (\d+\.\d+\.\d+)\+(\d+)$'
if (!$version -or $version.Count -ne 1){throw 'Expected a single release version'}
$name=$version.Matches[0].Groups[1].Value
$code=[int]$version.Matches[0].Groups[2].Value
if($code -le $PreviousCode){throw 'Release versionCode must increase'}
function Assert-WowPackageIdentity([string]$File) {
  $badging=& "$BuildTools/aapt2.exe" dump badging $File
  if ($LASTEXITCODE -or !$badging[0].StartsWith("package: name='io.wowgallery.wowgallery' versionCode='$code' versionName='$name'") -or ($badging -match '^application-debuggable')) {throw 'Invalid APK identity or version'}
}
Assert-WowPackageIdentity $Apk
& $Dart --packages=client/.dart_tool/package_config.json scripts/verify_apk_isolation.dart --mode release --apk $Apk --output "$Output.isolation.json"
if ($LASTEXITCODE) {throw 'APK isolation or plugin signatures failed'}
if ((Get-FileHash -LiteralPath $Apk).Hash -ne $ExpectedSha256){throw 'APK changed during verification'}
$secret=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes("$vault/application.dpapi"),$null,'CurrentUser')
try {
  $env:WG_OFFLINE_STORE_PASSWORD=[Convert]::ToBase64String($secret)
  & $signer sign --ks "$vault/wowgallery.p12" --ks-key-alias wowgallery --ks-pass env:WG_OFFLINE_STORE_PASSWORD --v4-signing-enabled false --out $Output $Apk
  if($LASTEXITCODE){throw 'Signing failed'}
} finally {
  $env:WG_OFFLINE_STORE_PASSWORD=$null
  [Array]::Clear($secret,0,$secret.Length)
}
Assert-WowPackageIdentity $Output
$certificate = & $signer verify --print-certs $Output
if($LASTEXITCODE -or ($certificate -match 'Android Debug') -or @($certificate -match 'certificate SHA-256 digest:').Count -ne 1 -or !($certificate -match "certificate SHA-256 digest: $pin$")){throw 'Release certificate mismatch'}
$hash=(Get-FileHash -LiteralPath $Output).Hash.ToLowerInvariant()
"$hash  $([IO.Path]::GetFileName($Output))" | Set-Content -LiteralPath "$Output.sha256" -Encoding ascii
Write-Output "Verified WowGallery $name+$code SHA256 $hash"

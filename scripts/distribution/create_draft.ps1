# Explicit publication step, separate from signing. Never pushes tags or changes visibility.
[CmdletBinding()]
param(
 [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')][string]$Repository,
 [Parameter(Mandatory)][string]$Apk,
 [Parameter(Mandatory)][string]$BuildTools,
 [Parameter(Mandatory)][string]$SourceKit,
 [Parameter(Mandatory)][string]$Notes,
 [switch]$UploadDraft
)
$ErrorActionPreference='Stop'
$badging=& "$BuildTools/aapt2.exe" dump badging $Apk
if ($LASTEXITCODE -or $badging[0] -notmatch "^package: name='io\.wowgallery\.wowgallery' versionCode='(\d+)' versionName='(\d+\.\d+\.\d+)'"){throw 'Invalid APK identity'}
$tag='v'+$Matches[2]
$code=$Matches[1]
if(!(Select-String -Path client/pubspec.yaml -SimpleMatch "version: $($Matches[2])+$code")){throw 'Checkout version mismatch'}
$cert=& "$BuildTools/apksigner.bat" verify --print-certs $Apk
if($LASTEXITCODE -or @($cert -match 'certificate SHA-256 digest:').Count -ne 1 -or !($cert -match 'certificate SHA-256 digest: fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92$')){throw 'Untrusted APK'}
if ((Get-Content -LiteralPath "$Apk.sha256" -Raw).Split(' ')[0] -ne (Get-FileHash -LiteralPath $Apk).Hash){throw 'APK digest mismatch'}
$files=@(& tar.exe -tf $SourceKit)
if($LASTEXITCODE){throw 'Cannot read source kit'}
foreach($entry in @('client/pubspec.lock','client/lib/main.dart','third_party/libsmb2/upstream-595d128.tar.gz','third_party/ffmpeg/SHA256SUMS','third_party/ffmpeg/min/patches/ffmpeg-n8.1.2-android.patch','BUILD.json','SBOM.cdx.json','LICENSE','NOTICE','REBUILD.md')){
 if ($entry -notin $files){throw "Incomplete source kit: $entry"}
}
if (!(Test-Path -LiteralPath $Notes -PathType Leaf)){throw 'Missing notes'}
$head=git rev-parse HEAD
if ($LASTEXITCODE -or (git status --porcelain)) {throw 'Clean committed checkout required'}
if ((Get-Content -LiteralPath "$SourceKit.sha256" -Raw).Split(' ')[0] -ne (Get-FileHash $SourceKit).Hash){throw 'Source kit digest mismatch'}
$record=tar.exe -xOf $SourceKit BUILD.json | ConvertFrom-Json
if($LASTEXITCODE -or $record.revision -ne $head -or $record.apkSha256 -ne (Get-FileHash $Apk).Hash){throw 'Source and APK provenance mismatch'}
foreach($entry in Get-Content scripts/distribution/ffmpeg.sha256){
 if("third_party/ffmpeg/$($entry.Substring(66))" -notin $files){throw 'Missing native input'}
}
if(!$UploadDraft){Write-Output "Local checks passed for $tag. No upload.";return}
$remote=gh api "repos/$Repository/commits/$tag" --jq .sha
if($LASTEXITCODE -or $remote -ne $head){throw 'Remote tag does not identify this checkout'}
gh release create $tag $Apk "$Apk.sha256" $SourceKit "$SourceKit.sha256" --repo $Repository --verify-tag --draft --notes-file $Notes --title "WowGallery $tag"
if($LASTEXITCODE){throw 'Check the remote draft before retrying'}

# PowerShell 7. Run from a clean host checkout. Only the reviewed source inputs
# and parsed dependency coordinates are copied, never local build logs.
[CmdletBinding()]
param(
 [Parameter(Mandatory)][string]$NativeInputs,
 [Parameter(Mandatory)][string]$Classpath,
 [Parameter(Mandatory)][string[]]$Apk,
 [Parameter(Mandatory)][string]$Stage,
 [Parameter(Mandatory)][string]$Output
)
$ErrorActionPreference='Stop'
$identity=& python -I "$PSScriptRoot/release.py"
if($LASTEXITCODE){throw 'Invalid release version'}
$v=$identity|ConvertFrom-Json
if([IO.Path]::GetFileName($Output) -cne $v.source -or (Test-Path -LiteralPath "$Output.sha256")){throw 'Use canonical fresh file names'}
$manifest=Join-Path (Split-Path -Parent ([IO.Path]::GetFullPath($Output))) 'checksums.txt'
if(Test-Path -LiteralPath $manifest){throw 'Use a fresh directory for checksums.txt'}
$expectedApks=@{}
foreach($prop in $v.apks.PSObject.Properties){$expectedApks[$prop.Value]=$prop.Name}
if($Apk.Count -ne $expectedApks.Count){throw 'Provide one signed APK per supported ABI'}
$apkHashes=[ordered]@{}
foreach($abi in @('arm64-v8a','armeabi-v7a')){$apkHashes[$abi]=$null}
foreach($apkPath in $Apk){
 $fileName=[IO.Path]::GetFileName($apkPath)
 if(!$expectedApks.ContainsKey($fileName)){throw "Unexpected APK filename $fileName"}
 $abi=$expectedApks[$fileName]
 if($apkHashes[$abi]){throw "Duplicate APK for $abi"}
 $h=(Get-FileHash -LiteralPath $apkPath).Hash.ToLowerInvariant()
 if((Get-Content "$apkPath.sha256" -Raw).Split(' ')[0] -ne $h){throw "APK digest mismatch for $abi"}
 $apkHashes[$abi]=$h
}
$dirty=git status --porcelain
if($LASTEXITCODE -or $dirty){throw 'A clean Git checkout is required'}
$head=git rev-parse HEAD
if($LASTEXITCODE -or (Test-Path $Stage) -or (Test-Path $Output) -or (Test-Path "$Stage.tar")){throw 'Use fresh paths'}
& "$PSScriptRoot/export_source.ps1" -Revision $head -Stage $Stage
foreach($inputFile in Get-Content -Raw "$Stage/third_party/libsmb2/sources.json"|ConvertFrom-Json){
 if((Get-FileHash -LiteralPath "$Stage/third_party/libsmb2/$($inputFile.file)").Hash -ne $inputFile.sha256){throw 'Invalid SMB inputs'}
}
$dest="$Stage/third_party/ffmpeg"
New-Item -ItemType Directory $dest|Out-Null
$checklist="$Stage/scripts/distribution/ffmpeg.sha256"
foreach($line in Get-Content $checklist){
 if($line -cnotmatch '^([a-f0-9]{64})  ((?:[a-zA-Z0-9_-]+/)*[a-zA-Z0-9_-][a-zA-Z0-9._-]*)$'){throw 'Invalid FFmpeg input'}
 $digest=$Matches[1]
 $rel=$Matches[2]
 $target="$dest/$rel"
 New-Item -ItemType Directory -Force (Split-Path $target)|Out-Null
 Copy-Item -LiteralPath "$NativeInputs/$rel" $target
 if((Get-FileHash -LiteralPath $target).Hash -ne $digest){throw "Mismatched source $rel"}
}
Copy-Item $checklist "$dest/SHA256SUMS"
$components=@()
$lock=Get-Content "$Stage/client/pubspec.lock" -Raw
foreach($item in [regex]::Matches($lock,'(?ms)^  ([\w-]+):\r?\n(.*?)^    version: "([^"]+)"')){
 $component=@{type='library';name=$item.Groups[1].Value;version=$item.Groups[3].Value;group='pub'}
 if($item.Groups[2].Value -match 'sha256: "?([0-9a-f]{64})'){
  $component.hashes=@(@{alg='SHA-256';content=$Matches[1]})
 }
 $components+=$component
}
$graph=Get-Content $Classpath -Raw
if($graph -match 'FAILED' -or $graph -notmatch 'releaseRuntimeClasspath -' -or $graph -notmatch 'com\.antonkarpenko:ffmpeg-kit-min:2\.2\.3'){throw 'Invalid release dependency report'}
$seen=@{}
foreach($m in [regex]::Matches($graph,'--- ([\w.-]+):([\w.-]+):([\w.+-]+)(?: -> ([\w.+-]+))?')){
 $group=$m.Groups[1].Value
 $name=$m.Groups[2].Value
 $version=if($m.Groups[4].Success){$m.Groups[4].Value}else{$m.Groups[3].Value}
 $key="$group/$name/$version"
 if($seen[$key]){continue}
 $seen[$key]=$true
 $components+=@{type='library';name=$name;version=$version;group=$group}
}
if(!$seen.Count -or $components.Count -le $seen.Count){throw 'Empty component inventory'}
$inventory=[ordered]@{bomFormat='CycloneDX';specVersion='1.5';version=1;components=$components}
$inventory|ConvertTo-Json -Depth 10|Set-Content "$Stage/SBOM.cdx.json" -Encoding utf8NoBOM
$record=[ordered]@{revision=$head;apkSha256=$apkHashes;flutter=(Get-Content .flutter-version -Raw).Trim();lock=(Get-FileHash "$Stage/client/pubspec.lock").Hash.ToLowerInvariant();sbom=(Get-FileHash "$Stage/SBOM.cdx.json").Hash.ToLowerInvariant()}
foreach($field in $v.PSObject.Properties){$record[$field.Name]=$field.Value}
$record|ConvertTo-Json -Depth 10|Set-Content "$Stage/BUILD.json" -Encoding utf8NoBOM
$roots=Get-ChildItem -LiteralPath $Stage -Force -Name
tar.exe -czf $Output -C $Stage @roots
if($LASTEXITCODE){throw 'Packaging failed'}
$sourceLine="$((Get-FileHash -LiteralPath $Output).Hash.ToLowerInvariant())  $($v.source)"
$sourceLine|Set-Content "$Output.sha256" -Encoding ascii
# sha256sum format, canonical ABI order, ASCII with LF even on Windows.
$lines=foreach($abi in $apkHashes.Keys){"$($apkHashes[$abi])  $($v.apks.$abi)"}
$contents=[Text.Encoding]::ASCII.GetBytes(($lines + $sourceLine -join "`n")+"`n")
$stream=[IO.File]::Open($manifest,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
try { $stream.Write($contents,0,$contents.Length) } finally { $stream.Dispose() }
Write-Output "Packaged $head with $($components.Count) dependency records"

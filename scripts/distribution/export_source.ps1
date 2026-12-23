# Export reviewed input blobs for the source kit, without local build output.
[CmdletBinding()]
param(
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$Revision,
  [Parameter(Mandatory)][string]$Stage
)
$ErrorActionPreference='Stop'
if((Test-Path -LiteralPath $Stage) -or (Test-Path -LiteralPath "$Stage.tar")){throw 'Use fresh paths'}
git -c core.autocrlf=false archive $Revision --format=tar -o "$Stage.tar"
if($LASTEXITCODE){throw 'Cannot archive revision'}
New-Item -ItemType Directory -Path $Stage|Out-Null
$tar=if ($IsWindows) {'tar.exe'} else {'tar'}
& $tar -xf "$Stage.tar" -C $Stage
if($LASTEXITCODE){throw 'Cannot unpack sources'}

# git archive applies the *.bat eol=crlf attribute even with autocrlf off.
# Only undo that conversion in staging. Require the exact reviewed Git blob.
$path='client/android/gradlew.bat'
$expected=git rev-parse --verify "${Revision}:$path"
if($LASTEXITCODE){throw 'Missing Gradle wrapper'}
$file=Join-Path $Stage $path
$text=[IO.File]::ReadAllText($file)
[IO.File]::WriteAllText($file,$text.Replace("`r`n","`n"),[Text.UTF8Encoding]::new($false))
$actual=git hash-object --no-filters -- $file
if($LASTEXITCODE -or $actual -cne $expected){throw 'Gradle wrapper differs from the reviewed blob'}

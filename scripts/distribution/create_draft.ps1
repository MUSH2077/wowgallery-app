# Local checks by default. Upload and read-only publication audit are separate.
[CmdletBinding(DefaultParameterSetName='Offline')]
param(
 [Parameter(Mandatory)][string]$Repository,
 [Parameter(Mandatory)][string]$Apk,
 [Parameter(Mandatory)][string]$BuildTools,
 [Parameter(Mandatory)][string]$SourceKit,
 [Parameter(Mandatory)][string]$Notes,
 [Parameter(ParameterSetName='Upload')][switch]$UploadDraft,
 [Parameter(ParameterSetName='Audit')][switch]$AuditPublished
)
$ErrorActionPreference='Stop'
$options=@('--repo',$Repository,'--apk',$Apk,'--tools',$BuildTools,'--source',$SourceKit,'--notes',$Notes)
if ($UploadDraft){$options+='--upload'}
if ($AuditPublished){$options+='--audit'}
& python -I "$PSScriptRoot/release.py" @options
if($LASTEXITCODE){throw 'Release checks failed. Inspect current state before retrying.'}

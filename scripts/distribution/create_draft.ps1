# Local checks by default. Upload and read-only publication audit are separate.
[CmdletBinding(DefaultParameterSetName='Offline')]
param(
 [Parameter(Mandatory)][string]$Repository,
 [Parameter(Mandatory)][string[]]$Apk,
 [Parameter(Mandatory)][string]$BuildTools,
 [Parameter(Mandatory)][string]$SourceKit,
 [Parameter(Mandatory)][string]$Notes,
 [string]$Review,
 [string]$ConfirmRequest,
 [Parameter(ParameterSetName='Upload')][switch]$UploadDraft,
 [Parameter(ParameterSetName='Audit')][switch]$AuditPublished
)
$ErrorActionPreference='Stop'
$options=@('--repo',$Repository,'--tools',$BuildTools,'--source',$SourceKit,'--notes',$Notes)
foreach($item in $Apk){$options+=@('--apk',$item)}
if ($Review){$options+=@('--review',$Review)}
if ($ConfirmRequest){$options+=@('--confirm',$ConfirmRequest)}
if ($UploadDraft){$options+='--upload'}
if ($AuditPublished){$options+='--audit'}
& python -I "$PSScriptRoot/release.py" @options
if($LASTEXITCODE){throw 'Release checks failed. Inspect current state before retrying.'}

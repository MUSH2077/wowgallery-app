# Shared by all working copies on the one offline signing station.
function Start-HostSigning([string]$Directory,[int]$PreviousCode,$Record) {
  $null=[IO.Directory]::CreateDirectory($Directory)
  $lock=[IO.File]::Open((Join-Path $Directory 'signing.lock'),'OpenOrCreate','ReadWrite','None')
  try {
    $highest=[Math]::Max(2,$PreviousCode)
    foreach($entry in Get-ChildItem -LiteralPath $Directory -File -Filter '*.claim.json'){
      $old=Get-Content -LiteralPath $entry.FullName -Raw | ConvertFrom-Json
      if ($entry.Name -cne "$($old.code).claim.json" -or !$old.version -or !$old.digest) {
        throw 'Invalid prior signing claim'
      }
      if ($old.version -ceq $Record.version){throw 'A release tag cannot be reissued'}
      $highest=[Math]::Max($highest,[int]$old.code)
    }
    if ($Record.code -le $highest){throw 'Release code is already used or out of order'}
    # Even an unknown signing result consumes the code. Recover the original
    # binary after a crash, never repeat signing on an assumed failure.
    $file=Join-Path $Directory "$($Record.code).claim.json"
    $stream=[IO.File]::Open($file,'CreateNew','Write','None')
    try {
      $stream.Write([Text.Encoding]::UTF8.GetBytes(($Record|ConvertTo-Json)))
      $stream.Flush($true)
    } finally { $stream.Dispose() }
    return $lock
  } catch {
    $lock.Dispose()
    throw
  }
}

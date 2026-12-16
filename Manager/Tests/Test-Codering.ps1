$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$files=@(Get-ChildItem -LiteralPath $root -File -Filter '*.ps1') + @(Get-ChildItem -LiteralPath (Join-Path $root 'Modules') -File -Filter '*.ps1') + @(Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'Test-*.ps1')
foreach($file in $files) {
  $bytes=[IO.File]::ReadAllBytes($file.FullName)
  if ($bytes.Length -lt 3 -or $bytes[0] -ne 0xEF -or $bytes[1] -ne 0xBB -or $bytes[2] -ne 0xBF) { throw ('UTF-8 BOM ontbreekt in '+$file.Name) }
  $decoder=[Text.UTF8Encoding]::new($false,$true); $null=$decoder.GetString($bytes,3,$bytes.Length-3)
}
"UTF-8-codering van $($files.Count) scripts gecontroleerd."

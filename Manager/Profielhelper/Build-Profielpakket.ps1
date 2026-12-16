#requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'Modules\VeiligeActies.ps1')
$package=Assert-PlainPath (Join-Path $PSScriptRoot 'pakket')
[void][IO.Directory]::CreateDirectory($package)
$compiler=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$options=@('/nologo','/target:library','/platform:x64','/langversion:5','/warnaserror+','/codepage:65001',
  "/out:$package\Kanaal.dll",(Join-Path $PSScriptRoot 'Kanaal.cs'))
& $compiler @options
if ($LASTEXITCODE) { throw 'Bouwen van het profielkanaal is mislukt.' }
foreach ($file in 'Start-Profielwerk.ps1','Protocol.ps1') {
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $package
}
foreach ($file in 'Beleid.ps1','VeiligeActies.ps1','Centrum.ps1','OneDriveProfiel.ps1') {
  Copy-Item -LiteralPath (Join-Path $root "Modules\$file") -Destination $package
}
$assets=@('Start-Profielwerk.ps1','Protocol.ps1','Kanaal.dll','Beleid.ps1','VeiligeActies.ps1','Centrum.ps1','OneDriveProfiel.ps1')
$manifest=foreach ($file in $assets) {
  "$((Get-FileHash -LiteralPath (Join-Path $package $file)).Hash)  $file"
}
$manifest | Set-Content -LiteralPath (Join-Path $package 'SHA256SUMS.txt') -Encoding ASCII
Write-Output $package

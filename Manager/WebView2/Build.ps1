param([switch]$Test,[switch]$StagedRelease,[ValidatePattern('^app-8B-4(?:-[a-z0-9]+)*$')][string]$StagedName='app-8B-4')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$packages = @{
    'microsoft.web.webview2.1.0.3537.50' = '5EA526BBD728ADDA0DA4D31219267E96460494A427E4894C4E09D9F320F4B9AA'
    'microsoft.netframework.referenceassemblies.net481.1.0.3' = '917848BB273021E5AD42D5CD38CF5E637C52D90760BA43D1B2192EBF7BD6CF44'
    'newtonsoft.json.13.0.4' = 'F09081D457405BAF35A973FA0C50D6BF272ED683F2568C5A620A49DA952F6529'
}
$packagePath = Join-Path $PSScriptRoot 'pakketten'
if ($Test -and $StagedRelease) { throw 'Kies een proefbuild of een staged release.' }
$output = Join-Path $PSScriptRoot $(if ($Test) {'proef'} elseif ($StagedRelease) {$StagedName} else {'app'})
$preview = Join-Path (Split-Path (Split-Path $PSScriptRoot)) 'Stap-8A\Preview'
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
foreach ($id in $packages.Keys) {
    $archive = Join-Path $packagePath "$id.nupkg"
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -cne $packages[$id]) {
        throw "Pakketintegriteit wijkt af: $id"
    }
}
$stage = New-Item -ItemType Directory -Path (Join-Path $packagePath ([guid]::NewGuid().ToString('N')))
try {
    foreach ($id in $packages.Keys) {
        [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $packagePath "$id.nupkg"), (Join-Path $stage.FullName $id))
    }
    $ref = Join-Path $stage.FullName 'microsoft.netframework.referenceassemblies.net481.1.0.3\build\.NETFramework\v4.8.1'
    $web = Join-Path $stage.FullName 'microsoft.web.webview2.1.0.3537.50'
    $json = Join-Path $stage.FullName 'newtonsoft.json.13.0.4\lib\net45\Newtonsoft.Json.dll'
    $libraries = @(
        (Join-Path $web 'lib\net462\Microsoft.Web.WebView2.Core.dll')
        (Join-Path $web 'lib\net462\Microsoft.Web.WebView2.WinForms.dll')
        $json
    )
    $references = @('mscorlib','System','System.Core','System.Drawing','System.Windows.Forms' | ForEach-Object { "/reference:$ref\$_.dll" })
    $references += @($libraries | ForEach-Object { "/reference:$_" })
    $assets = @("/resource:$preview\style.css,style.css", "/resource:$preview\icons.js,icons.js")
    $assets += @('index.html','live.js' | ForEach-Object { "/resource:$PSScriptRoot\$_,$_" })
    $name = if ($Test) { 'PCOrganisationManager.Test.exe' } else { 'PCOrganisationManager.exe' }
    $target = Join-Path $stage.FullName $name
    $sources = @('Host.cs','ReadBridge.cs' | ForEach-Object { Join-Path $PSScriptRoot $_ })
    $options = @()
    if ($Test) {
        $sources += Join-Path $PSScriptRoot 'NativeChecks.cs'
        $options += '/define:NATIVE_CHECKS'
    }
    & $compiler /nologo /noconfig /target:winexe /platform:x64 /langversion:5 /codepage:65001 /nostdlib+ /optimize+ /warnaserror+ "/win32manifest:$PSScriptRoot\Host.manifest" "/out:$target" @references @assets @options @sources
    if ($LASTEXITCODE) { throw 'Bouwen van de native host is mislukt.' }
    $null = New-Item -ItemType Directory -Force -Path $output
    Copy-Item -LiteralPath ($libraries + @((Join-Path $web 'runtimes\win-x64\native\WebView2Loader.dll'))) -Destination $output
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Host.config') -Destination (Join-Path $output "$name.config")
    Copy-Item -LiteralPath $target -Destination $output
} finally {
    $parent = (Resolve-Path -LiteralPath $packagePath).Path
    $resolved = (Resolve-Path -LiteralPath $stage.FullName).Path
    if ([IO.Path]::GetDirectoryName($resolved) -eq $parent -and !($stage.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}

param([switch]$Test)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$compiler = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$work = '.agent/work/QF01'
$version = '1.0.4402.50'
$hash = 'CE932A5FC2E49A050839434EEC3D31F8FF0B7CB8E2FFCC79CB541B256F4B1F2B'
New-Item -ItemType Directory -Path $work,bin -Force | Out-Null
if (!(Test-Path "$work/webview.zip")) {
    Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg" -OutFile "$work/webview.zip"
}
if ((Get-FileHash "$work/webview.zip").Hash -ne $hash) { throw 'Unexpected WebView2 SDK checksum' }
if (!(Test-Path "$work/sdk/lib/net462/Microsoft.Web.WebView2.WinForms.dll")) {
    Expand-Archive "$work/webview.zip" "$work/sdk" -Force
}
foreach ($item in 'lib/net462/Microsoft.Web.WebView2.Core.dll','lib/net462/Microsoft.Web.WebView2.WinForms.dll','runtimes/win-x64/native/WebView2Loader.dll','LICENSE.txt','NOTICE.txt') {
    $file = Join-Path "$work/sdk" $item
    $target = Join-Path bin (Split-Path $file -Leaf)
    if (!(Test-Path $target) -or (Get-FileHash $file).Hash -ne (Get-FileHash $target).Hash) { Copy-Item $file $target }
}
$flags = '/nologo','/platform:x64','/optimize+','/codepage:65001','/r:System.Web.Extensions.dll','/r:System.Net.Http.dll','/r:bin/Microsoft.Web.WebView2.Core.dll','/r:bin/Microsoft.Web.WebView2.WinForms.dll'
if ($Test) {
    & $compiler @flags /target:exe /out:bin/Check.exe /main:Check *.cs tests\Check.cs
} else {
    & $compiler @flags /target:winexe /out:bin/QuotaFloat.exe /win32manifest:app.manifest /win32icon:QuotaFloat.ico *.cs
}
if ($LASTEXITCODE) { throw 'Compilation failed' }

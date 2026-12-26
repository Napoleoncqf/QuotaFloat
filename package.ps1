#requires -Version 7.0
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    ./build.ps1
    New-Item -ItemType Directory -Force dist | Out-Null
    $archive = 'QuotaFloat-windows-x64.zip'
    $zip = Join-Path dist $archive
    $files = @(
        'bin/QuotaFloat.exe'
        'bin/Microsoft.Web.WebView2.Core.dll'
        'bin/Microsoft.Web.WebView2.WinForms.dll'
        'bin/WebView2Loader.dll'
        'bin/LICENSE.txt'
        'bin/NOTICE.txt'
        'QuickStart.txt'
    )
    Compress-Archive -LiteralPath $files -DestinationPath $zip -CompressionLevel Optimal -Force
    $sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
    "$sha  $archive" | Set-Content -LiteralPath "$zip.sha256" -Encoding ascii
    Get-Item $zip, "$zip.sha256" | Select-Object Name, Length
} finally {
    Pop-Location
}

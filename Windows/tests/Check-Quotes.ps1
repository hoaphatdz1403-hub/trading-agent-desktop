# Run under Windows PowerShell 5.1 x64. Requires the installed app and a desktop session.
# Each current-price scenario writes four new reports in Downloads\Trading Agent and copies them to a test directory.
[CmdletBinding()]
param(
    [ValidateSet("screens","auto","direct","reserve","broker","history","offline","all")][string] $Scenario = "all",
    [string] $AppDir = "$env:LOCALAPPDATA\Programs\Trading Agent"
)
$ErrorActionPreference = "Stop"
$folder=Join-Path $env:TEMP ("QuoteSmoke-"+[guid]::NewGuid().ToString("N"))
New-Item -Path $folder -ItemType Directory | Out-Null
Write-Output $folder
Push-Location -LiteralPath $folder
try {
    $exe=Join-Path $AppDir "TradingAgent.exe"
    foreach($file in @("Microsoft.Web.WebView2.Core.dll","Microsoft.Web.WebView2.WinForms.dll","runtimes","MoexRoot.crt")) {
        Copy-Item -LiteralPath (Join-Path $AppDir $file) -Destination $folder -Recurse
    }
    & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /platform:x64 /codepage:65001 /r:System.Web.Extensions.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:Microsoft.Web.WebView2.WinForms.dll /r:Microsoft.Web.WebView2.Core.dll /out:Smoke.exe "$PSScriptRoot\QuoteSmoke.cs"
    if ($LASTEXITCODE -ne 0) {throw "Compilation failed"}
    $scenarios = if ($Scenario -eq "all") { @("direct","reserve","broker","history","offline") } else { @($Scenario) }
    foreach($name in $scenarios) {
        & .\Smoke.exe $name $exe
        if ($LASTEXITCODE -ne 0) { throw "Failed $name" }
        if ($name -eq "screens" -or $name -eq "history" -or $name -eq "offline") {continue}
        foreach ($ticker in @("SU26238RMFS4","SBER")) {
            foreach ($format in @("docx","xlsx")) {
                $stem=Join-Path $folder "$name-$ticker"
                $check= & "$PSScriptRoot\Check-Report.ps1" -Path "$stem.$format" -RunPath "$stem.json" | ConvertFrom-Json
                if (!$check.OK) { throw ("Report check failed " + ($check.errors -join ", ")) }
                Write-Output "Validated $name $ticker $format"
            }
        }
    }
} finally { Pop-Location }

#Requires -Version 5.1
# Run in the trusted source checkout on a Windows signing workstation.
# The SHA-256 must come from the Mac build, independently of the input ZIP.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $InputZip,
    [Parameter(Mandatory)][ValidatePattern('^[A-Fa-f0-9]{64}\z')][string] $Sha256,
    [Parameter(Mandatory)][ValidatePattern('^[A-Fa-f0-9]{40}\z')][string] $Thumbprint,
    [ValidateSet('CurrentUser', 'LocalMachine')][string] $StoreLocation = 'CurrentUser',
    [string] $SignTool = 'signtool.exe',
    [string] $MakeNSIS = 'makensis.exe'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Windows is required for Authenticode signing.' }
$root = Split-Path -Parent $PSScriptRoot
$dest = Join-Path $root 'dist\signed'
$outputFile = Join-Path $dest 'TradingAgent-0.4.5-Windows11-x64-Setup.exe'
if (Test-Path -LiteralPath $outputFile) { throw 'Move the existing signed installer before signing again.' }
$nsisScript = Join-Path $root 'Packaging\Windows\Setup.nsi'
$sign = (Get-Command $SignTool -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$nsis = (Get-Command $MakeNSIS -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
# The uninstaller hook executes via cmd.exe. Keep its command line unambiguous.
if ($sign -match '[%!"$^]') { throw 'Use a simple absolute path for SignTool.' }
$cert = Get-Item -LiteralPath "Cert:\$StoreLocation\My\$Thumbprint"
$eku = $cert.Extensions['2.5.29.37']
if (-not $cert.HasPrivateKey -or $cert.Subject -eq $cert.Issuer -or
    $null -eq $eku -or $eku.EnhancedKeyUsages.Value -notcontains '1.3.6.1.5.5.7.3.3' -or
    -not $cert.Verify()) {
    throw 'A trusted, valid code-signing certificate with its private key is required.'
}
# /sha1 selects the certificate by thumbprint. The signatures and RFC 3161
# timestamps use SHA-256. A SignTool warning (exit code 2) fails this build.
$storeFlag = ''
$signArgs = @('sign', '/s', 'My', '/sha1', $Thumbprint, '/fd', 'SHA256',
              '/tr', 'http://timestamp.digicert.com', '/td', 'SHA256')
if ($StoreLocation -eq 'LocalMachine') {
    $storeFlag = '/sm'
    $signArgs += $storeFlag
}
function Set-ReleaseSignature([string] $Path) {
    & $sign @signArgs $Path
    if ($LASTEXITCODE -ne 0) { throw "Signing failed for $Path" }
    & $sign verify /pa /all /tw $Path
    if ($LASTEXITCODE -ne 0) { throw "Signature or timestamp verification failed for $Path" }
    $verified = Get-AuthenticodeSignature -LiteralPath $Path
    if ($verified.Status -ne 'Valid' -or $null -eq $verified.TimeStamperCertificate -or
        $verified.SignerCertificate.Thumbprint -ne $Thumbprint) {
        throw "Unexpected signer or missing timestamp on $Path"
    }
}

$stage = Join-Path $root ("build\sign-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage -Force | Out-Null
try {
    $zip = Join-Path $stage 'input.zip'
    Copy-Item -LiteralPath $InputZip -Destination $zip
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -ne $Sha256) {
        throw 'Signing input does not match the Mac build SHA-256.'
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $stage
    $payload = Join-Path $stage 'win'
    $icon = Join-Path $stage 'TradingAgent.ico'
    $app = Join-Path $payload 'TradingAgent.exe'
    $setup = Join-Path $stage 'TradingAgent-0.4.5-Windows11-x64-Setup.exe'
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $app).Hash -ne '20b14bf7e1e30346f502c97a77bb3c783c993cca5f917c54403bdd20cdac082c') {
        throw 'Unexpected application binary for v0.4.5.'
    }
    Set-ReleaseSignature $app
    & $nsis /NOCONFIG /WX /V3 /INPUTCHARSET UTF8 /DLEGACY_045 "/DAPPDIR=$payload" "/DAPPICON=$icon" `
        "/DOUTPUT=$setup" "/DSIGNTOOL=$sign" "/DSIGNER=$Thumbprint" "/DSTORE_FLAG=$storeFlag" $nsisScript
    if ($LASTEXITCODE -ne 0) { throw 'Installer build or uninstaller signing failed.' }
    Set-ReleaseSignature $setup
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Move-Item -LiteralPath $setup -Destination $outputFile
    Get-FileHash -Algorithm SHA256 -LiteralPath $outputFile
}
finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}

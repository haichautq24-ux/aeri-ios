<#
.SYNOPSIS
    Ky file Aeri-iOS26-unsigned.ipa truc tiep tren Windows bang zsign (khi ban da co .p12 + .mobileprovision).
.EXAMPLE
    .\scripts\sign-ipa-windows.ps1 -IpaPath .\dist\Aeri-iOS26-unsigned.ipa -P12Path .\cert.p12 -Password "123" -ProvisionPath .\profile.mobileprovision
#>
param(
    [Parameter(Mandatory = $true)][string]$IpaPath,
    [Parameter(Mandatory = $true)][string]$P12Path,
    [Parameter(Mandatory = $true)][string]$Password,
    [Parameter(Mandatory = $true)][string]$ProvisionPath,
    [string]$BundleId = "",
    [string]$OutputPath = ".\dist\Aeri-iOS26-signed-local.ipa"
)

$ErrorActionPreference = "Stop"

$zsign = Get-Command zsign -ErrorAction SilentlyContinue
if (-not $zsign) {
    $localZsign = Join-Path $PSScriptRoot "..\tools\zsign.exe"
    if (Test-Path $localZsign) {
        $zsign = $localZsign
    } else {
        Write-Host "Chua tim thay zsign.exe tren may Windows cua ban." -ForegroundColor Red
        Write-Host "Cach 1 (Khuyen dung): Upload .p12 + .mobileprovision vao GitHub Secrets de GitHub Actions macos-26 ky tu dong." -ForegroundColor Yellow
        Write-Host "Cach 2: Tai zsign ban Windows tu https://github.com/zhlynn/zsign/releases va dat vao tools\zsign.exe roi chay lai script nay." -ForegroundColor Yellow
        exit 1
    }
}

$outDir = Split-Path -Parent $OutputPath
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
}

$argsList = @(
    "-k", (Resolve-Path $P12Path).Path,
    "-p", $Password,
    "-m", (Resolve-Path $ProvisionPath).Path,
    "-o", $OutputPath,
    "-z", "9"
)
if ($BundleId -ne "") {
    $argsList += @("-b", $BundleId)
}
$argsList += (Resolve-Path $IpaPath).Path

Write-Host "Dang ky IPA bang zsign..." -ForegroundColor Cyan
& $zsign @argsList
if ($LASTEXITCODE -ne 0) {
    throw "zsign that bai voi ma loi $LASTEXITCODE"
}
Write-Host "Ky thanh cong! File IPA da san sang cai len iPhone: $OutputPath" -ForegroundColor Green

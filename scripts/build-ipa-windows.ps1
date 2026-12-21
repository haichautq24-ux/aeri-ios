<#
.SYNOPSIS
    Helper cho Windows: mã hóa chứng chỉ .p12/.mobileprovision (nếu có), đẩy code lên GitHub,
    kích hoạt GitHub Actions (macos-26 / Xcode 26) và tải file .ipa về thư mục dist\.
#>
param(
    [string]$P12Path = "",
    [string]$ProvisionPath = "",
    [switch]$EncodeSecretsOnly
)

$ErrorActionPreference = "Stop"
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
Set-Location $RepoRoot

if ($P12Path -ne "" -or $ProvisionPath -ne "") {
    Write-Host "=== Ma hoa Base64 de dan vao GitHub Secrets ===" -ForegroundColor Cyan
    if ($P12Path -ne "") {
        $p12B64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path $P12Path)))
        $outP12 = Join-Path $RepoRoot "IOS_P12_BASE64.txt"
        Set-Content -Path $outP12 -Value $p12B64 -NoNewline
        Write-Host "Da xuat IOS_P12_BASE64 ra: $outP12 (nho xoa file nay sau khi dan len GitHub Secrets!)" -ForegroundColor Yellow
    }
    if ($ProvisionPath -ne "") {
        $provB64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path $ProvisionPath)))
        $outProv = Join-Path $RepoRoot "IOS_PROVISION_BASE64.txt"
        Set-Content -Path $outProv -Value $provB64 -NoNewline
        Write-Host "Da xuat IOS_PROVISION_BASE64 ra: $outProv (nho xoa file nay sau khi dan len GitHub Secrets!)" -ForegroundColor Yellow
    }
    if ($EncodeSecretsOnly) { exit 0 }
}

if (-not (Test-Path (Join-Path $RepoRoot ".git"))) {
    Write-Host "Chua khoi tao git repository. Chay cac lenh sau de day len GitHub:" -ForegroundColor Yellow
    Write-Host "  git init -b main"
    Write-Host "  git add ."
    Write-Host '  git commit -m "Initial Aeri iOS 26 app"'
    Write-Host "  git remote add origin https://github.com/haichautq24-ux/aeri-ios.git"
    Write-Host "  git push -u origin main"
    exit 1
}

Write-Host "=== Day code len GitHub de kich hoat build macos-26 (Xcode 26) ===" -ForegroundColor Cyan
git status -s
git push origin main

if (Get-Command gh -ErrorAction SilentlyContinue) {
    Write-Host "Dang theo doi tien trinh GitHub Actions..." -ForegroundColor Cyan
    Start-Sleep -Seconds 3
    $runId = (gh run list --workflow "build-ipa.yml" --limit 1 --json databaseId --jq ".[0].databaseId")
    if ($runId) {
        gh run watch $runId --exit-status
        $distDir = Join-Path $RepoRoot "dist"
        New-Item -ItemType Directory -Force -Path $distDir | Out-Null
        gh run download $runId --dir $distDir
        Write-Host "HOAN TAT! File IPA da duoc tai ve thu muc: $distDir" -ForegroundColor Green
    }
} else {
    Write-Host "Da push thanh cong! Mo tab Actions tren GitHub repo cua ban de tai file .ipa (hoac cai GitHub CLI 'winget install GitHub.cli' de tu dong tai ve)." -ForegroundColor Green
}

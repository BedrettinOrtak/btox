# BTOX yardımcı betikleri (PowerShell)
#
# Kullanım:
#   .\scripts\build-rust-android.ps1                # Tüm ABI'lar için release
#   .\scripts\build-rust-android.ps1 -Abi arm64-v8a # Tek ABI
#   .\scripts\build-rust-android.ps1 -Profile debug

param(
    [string]$Abi = "all",
    [ValidateSet("release", "debug")]
    [string]$Profile = "release"
)

$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$rustDir = Join-Path $root "rust"
$jniLibs = Join-Path $root "flutter\android\app\src\main\jniLibs"

if (-not (Get-Command cargo-ndk -ErrorAction SilentlyContinue)) {
    Write-Host "cargo-ndk bulunamadı, kuruluyor..." -ForegroundColor Yellow
    cargo install cargo-ndk
}

$targets = @()
switch ($Abi) {
    "all"        { $targets = @("arm64-v8a", "armeabi-v7a", "x86_64") }
    default      { $targets = @($Abi) }
}

Push-Location $rustDir
try {
    $args = @("ndk")
    foreach ($t in $targets) { $args += @("-t", $t) }
    $args += @("-o", $jniLibs, "build")
    if ($Profile -eq "release") { $args += "--release" }
    Write-Host "cargo $($args -join ' ')" -ForegroundColor Cyan
    & cargo @args
} finally {
    Pop-Location
}

Write-Host "Tamamlandı → $jniLibs" -ForegroundColor Green

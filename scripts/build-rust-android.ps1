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

# Android NDK'yı bul (env değişkeni > en yüksek SDK içi sürüm).
function Resolve-Ndk() {
    if ($env:ANDROID_NDK_HOME -and (Test-Path $env:ANDROID_NDK_HOME)) {
        return $env:ANDROID_NDK_HOME
    }
    $sdkNdk = Join-Path $env:LOCALAPPDATA "Android\Sdk\ndk"
    if (Test-Path $sdkNdk) {
        # cargo-ndk + cc-rs NDK r28+'da Windows'ta `.cmd` çağrılarını çözemiyor;
        # önce r27.x'i tercih et, yoksa en yüksek mevcut sürümü al.
        $r27 = Get-ChildItem $sdkNdk -Directory | Where-Object { $_.Name -like "27.*" } | Sort-Object Name -Descending | Select-Object -First 1
        if ($r27) { return $r27.FullName }
        $any = Get-ChildItem $sdkNdk -Directory | Sort-Object Name -Descending | Select-Object -First 1
        if ($any) { return $any.FullName }
    }
    throw "Android NDK bulunamadı. ANDROID_NDK_HOME ayarla veya Android Studio'dan NDK kur."
}

$ndk = Resolve-Ndk
$ndkBin = Join-Path $ndk "toolchains\llvm\prebuilt\windows-x86_64\bin"
$env:ANDROID_NDK_HOME = $ndk
$env:ANDROID_NDK_ROOT = $ndk
# cc-rs Windows'da .cmd wrapper'ın�� PATH'ten resolve edemediği için bin dizinini
# PATH'in başına koyuyoruz; o zaman where.exe / Command::new bulabiliyor.
if ($env:Path -notlike "*$ndkBin*") {
    $env:Path = "$ndkBin;$env:Path"
}
Write-Host "NDK     : $ndk" -ForegroundColor DarkGray
Write-Host "NDK bin : $ndkBin" -ForegroundColor DarkGray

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

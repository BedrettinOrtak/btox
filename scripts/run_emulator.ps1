# BTOX — Tek tıkla emülatörde çalıştır
# Kullanım:  .\scripts\run_emulator.ps1
#
# Yaptıkları:
#   1. JAVA_HOME'u sistem JDK 17'sine zorlar (Android Studio JBR bozuksa bile çalışır)
#   2. Rust kütüphanesini Android için derler (cargo-ndk)
#   3. flutter pub get + bridge codegen
#   4. Bir AVD emülatörü çalışıyor değilse başlatır
#   5. flutter run

param(
    [string]$Abi = "x86_64",   # emülatör için x86_64 yeterli; cihaz için arm64-v8a
    [switch]$SkipRust,
    [switch]$SkipCodegen,
    [string]$EmulatorName
)

$ErrorActionPreference = "Stop"
$root      = Split-Path $PSScriptRoot -Parent
$flutterDir= Join-Path $root "flutter"
$rustDir   = Join-Path $root "rust"

function Section($t) { Write-Host "`n=== $t ===" -ForegroundColor Cyan }

# ---------------------------------------------------------------------------
# 1) JDK: Android Studio JBR'sini bypass et, sistem JDK 17 ara
# ---------------------------------------------------------------------------
Section "JDK kontrolü"
$candidates = @(
    "$env:JAVA_HOME",
    "$env:ProgramFiles\Eclipse Adoptium\jdk-17*",
    "$env:ProgramFiles\Microsoft\jdk-17*",
    "$env:ProgramFiles\Java\jdk-17*",
    "$env:ProgramFiles\BellSoft\LibericaJDK-17*",
    "$env:LOCALAPPDATA\Programs\Eclipse Adoptium\jdk-17*"
) | Where-Object { $_ } | ForEach-Object { Get-Item $_ -ErrorAction SilentlyContinue } |
    Where-Object { $_ -and (Test-Path (Join-Path $_.FullName 'bin\java.exe')) }

if (-not $candidates) {
    Write-Host "JDK 17 bulunamadı. Yükleniyor (winget)..." -ForegroundColor Yellow
    winget install --id EclipseAdoptium.Temurin.17.JDK -e --accept-package-agreements --accept-source-agreements
    $candidates = Get-Item "$env:ProgramFiles\Eclipse Adoptium\jdk-17*" -ErrorAction SilentlyContinue
}
if (-not $candidates) { throw "JDK 17 kurulamadı. Manuel kur: https://adoptium.net" }

$env:JAVA_HOME = $candidates[0].FullName
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
Write-Host "JAVA_HOME = $env:JAVA_HOME" -ForegroundColor Green
& java -version

# ---------------------------------------------------------------------------
# 2) Android SDK / emulator yolu
# ---------------------------------------------------------------------------
Section "Android SDK"
$sdk = $env:ANDROID_SDK_ROOT
if (-not $sdk) { $sdk = $env:ANDROID_HOME }
if (-not $sdk) { $sdk = "$env:LOCALAPPDATA\Android\Sdk" }
if (-not (Test-Path $sdk)) { throw "Android SDK bulunamadı: $sdk" }
$env:ANDROID_SDK_ROOT = $sdk
$env:ANDROID_HOME     = $sdk
$env:Path = "$sdk\platform-tools;$sdk\emulator;$env:Path"
Write-Host "SDK = $sdk" -ForegroundColor Green

# ---------------------------------------------------------------------------
# 3) Rust build
# ---------------------------------------------------------------------------
if (-not $SkipRust) {
    Section "Rust (cargo-ndk) build → $Abi"
    if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
        throw "cargo bulunamadı. Rust kur: https://rustup.rs"
    }
    if (-not (Get-Command cargo-ndk -ErrorAction SilentlyContinue)) {
        Write-Host "cargo-ndk yükleniyor..." -ForegroundColor Yellow
        cargo install cargo-ndk
    }
    & rustup target add "$($Abi -replace 'arm64-v8a','aarch64-linux-android' `
                                       -replace 'armeabi-v7a','armv7-linux-androideabi' `
                                       -replace 'x86_64','x86_64-linux-android')" | Out-Null

    $jniLibs = Join-Path $flutterDir "android\app\src\main\jniLibs"
    Push-Location $rustDir
    try {
        & cargo ndk -t $Abi -o $jniLibs build --release
        if ($LASTEXITCODE -ne 0) { throw "cargo ndk build failed ($LASTEXITCODE)" }
    } finally { Pop-Location }
}

# ---------------------------------------------------------------------------
# 4) Flutter pub get + bridge codegen
# ---------------------------------------------------------------------------
Section "flutter pub get"
Push-Location $flutterDir
try {
    & flutter pub get
    if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed" }

    if (-not $SkipCodegen) {
        if (Get-Command flutter_rust_bridge_codegen -ErrorAction SilentlyContinue) {
            Section "flutter_rust_bridge_codegen generate"
            & flutter_rust_bridge_codegen generate
            if ($LASTEXITCODE -ne 0) { Write-Host "codegen uyarı: $LASTEXITCODE" -ForegroundColor Yellow }
        } else {
            Write-Host "flutter_rust_bridge_codegen yok, atlanıyor (cargo install flutter_rust_bridge_codegen)" -ForegroundColor Yellow
        }
    }
} finally { Pop-Location }

# ---------------------------------------------------------------------------
# 5) Emülatör çalışıyor mu? Yoksa başlat
# ---------------------------------------------------------------------------
Section "Emülatör"
$adb = "$sdk\platform-tools\adb.exe"
$running = & $adb devices | Select-String "emulator-.*device$"
if (-not $running) {
    $emu = "$sdk\emulator\emulator.exe"
    if (-not (Test-Path $emu)) { throw "emulator.exe yok: $emu" }
    $avds = & $emu -list-avds
    if (-not $avds) { throw "AVD yok. Android Studio → Device Manager → Create Device" }
    if (-not $EmulatorName) { $EmulatorName = ($avds | Select-Object -First 1).ToString().Trim() }
    Write-Host "AVD başlatılıyor: $EmulatorName" -ForegroundColor Green
    Start-Process -FilePath $emu -ArgumentList "-avd",$EmulatorName,"-netdelay","none","-netspeed","full" -WindowStyle Minimized

    Write-Host "Cihaz hazırlanıyor..." -NoNewline
    for ($i=0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 2
        $boot = & $adb shell getprop sys.boot_completed 2>$null
        if ($boot -match "1") { Write-Host " OK" -ForegroundColor Green; break }
        Write-Host "." -NoNewline
    }
} else {
    Write-Host "Emülatör zaten çalışıyor: $running" -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# 6) flutter run
# ---------------------------------------------------------------------------
Section "flutter run"
Push-Location $flutterDir
try {
    & flutter run
} finally { Pop-Location }


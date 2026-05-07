# Copy built libsodium + libtoxcore artifacts into rust/vendor/android/<abi>/
param(
    [string]$BuildRoot = 'B:\btox-build',
    [string]$RustVendor = (Join-Path (Split-Path $PSScriptRoot -Parent) 'rust\vendor\android')
)
$ErrorActionPreference = 'Stop'

function Install-Abi($abi, $sodiumPrefix) {
    $tox = Join-Path $BuildRoot "toxcore-build\$abi\libtoxcore.a"
    $sod = Join-Path $sodiumPrefix 'lib\libsodium.a'
    $inc = Join-Path $sodiumPrefix 'include'
    $toxInc = Join-Path $BuildRoot 'vendor\src\c-toxcore'

    foreach ($f in @($tox, $sod)) {
        if (-not (Test-Path $f)) { throw "Missing: $f" }
    }

    $dst = Join-Path $RustVendor $abi
    New-Item -Type Directory -Force "$dst\lib","$dst\include\sodium","$dst\include\tox" | Out-Null

    Copy-Item $tox "$dst\lib\libtoxcore.a" -Force
    Copy-Item $sod "$dst\lib\libsodium.a" -Force

    # Tox public headers
    Copy-Item -Recurse -Force "$toxInc\toxcore\tox.h"            "$dst\include\tox\tox.h"
    Copy-Item -Recurse -Force "$toxInc\toxencryptsave\toxencryptsave.h" "$dst\include\tox\toxencryptsave.h"

    # Sodium headers
    Copy-Item -Recurse -Force "$inc\sodium.h" "$dst\include\sodium.h"
    if (Test-Path "$inc\sodium") {
        Copy-Item -Recurse -Force "$inc\sodium\*" "$dst\include\sodium\"
    }

    Write-Host ("[{0}] tox={1} bytes  sodium={2} bytes  -> {3}" -f $abi, (Get-Item $tox).Length, (Get-Item $sod).Length, $dst)
}

Install-Abi 'x86_64'    'B:\btox-build\vendor\src\libsodium-stable\libsodium-android-westmere'
Install-Abi 'arm64-v8a' 'B:\btox-build\vendor\src\libsodium-stable\libsodium-android-armv8-a+crypto'

# Build c-toxcore for an Android ABI using NDK toolchain.
# Requires already-built libsodium with pkgconfig in $SodiumPrefix.
param(
    [Parameter(Mandatory=$true)][string]$Abi,            # x86_64 | arm64-v8a
    [Parameter(Mandatory=$true)][string]$SodiumPrefix,   # libsodium install dir (must contain lib/libsodium.a + lib/pkgconfig/libsodium.pc + include/sodium.h)
    [string]$ToxSrc = 'B:\btox-build\vendor\src\c-toxcore',
    [string]$BuildRoot = 'B:\btox-build\toxcore-build',
    [string]$AndroidApi = '21'
)

$ErrorActionPreference = 'Stop'

$NDK = "$env:LOCALAPPDATA\Android\Sdk\ndk\28.2.13676358"
if (-not (Test-Path $NDK)) { throw "NDK not found at $NDK" }
$Toolchain = "$NDK\build\cmake\android.toolchain.cmake"
if (-not (Test-Path $Toolchain)) { throw "Toolchain file missing: $Toolchain" }

$cmake = "$env:LOCALAPPDATA\Android\Sdk\cmake\3.22.1\bin\cmake.exe"
$ninja = "$env:LOCALAPPDATA\Android\Sdk\cmake\3.22.1\bin\ninja.exe"
if (-not (Test-Path $cmake)) { throw "cmake not found: $cmake" }

$build = Join-Path $BuildRoot $Abi
if (Test-Path $build) { Remove-Item -Recurse -Force $build }
New-Item -Type Directory -Force $build | Out-Null

# pkg-config: kullan MSYS2 pkg-config'i, PKG_CONFIG_PATH'i sodium prefix'ine yönlendir
$env:PKG_CONFIG = 'C:\msys64\usr\bin\pkg-config.exe'
$env:PKG_CONFIG_PATH = (Join-Path $SodiumPrefix 'lib\pkgconfig') -replace '\\','/'
$env:PKG_CONFIG_LIBDIR = $env:PKG_CONFIG_PATH

# CMake'in pkg-config dependency arama motoruna sodium include + lib path'i veriyoruz.
$sodiumInc = (Join-Path $SodiumPrefix 'include') -replace '\\','/'
$sodiumLib = (Join-Path $SodiumPrefix 'lib\libsodium.a') -replace '\\','/'

Push-Location $build
try {
    $cmakeArgs = @(
        '-G','Ninja',
        "-DCMAKE_MAKE_PROGRAM=$ninja",
        "-DCMAKE_TOOLCHAIN_FILE=$Toolchain",
        "-DANDROID_ABI=$Abi",
        "-DANDROID_PLATFORM=android-$AndroidApi",
        '-DANDROID_STL=c++_static',
        '-DCMAKE_BUILD_TYPE=Release',
        '-DENABLE_STATIC=ON',
        '-DENABLE_SHARED=OFF',
        '-DBUILD_TOXAV=OFF',
        '-DMUST_BUILD_TOXAV=OFF',
        '-DDHT_BOOTSTRAP=OFF',
        '-DBOOTSTRAP_DAEMON=OFF',
        '-DUNITTEST=OFF',
        '-DAUTOTEST=OFF',
        '-DBUILD_MISC_TESTS=OFF',
        '-DBUILD_FUN_UTILS=OFF',
        '-DBUILD_FUZZ_TESTS=OFF',
        '-DEXPERIMENTAL_API=OFF',
        '-DUSE_IPV6=ON',
        "-DCMAKE_PREFIX_PATH=$($SodiumPrefix -replace '\\','/')",
        "-DLIBSODIUM_INCLUDE_DIRS=$sodiumInc",
        "-DLIBSODIUM_LIBRARIES=$sodiumLib",
        '-DLIBSODIUM_FOUND=TRUE',
        $ToxSrc
    )
    & $cmake @cmakeArgs
    if ($LASTEXITCODE -ne 0) { throw "cmake configure failed ($LASTEXITCODE)" }

    & $cmake --build . --target toxcore_static --config Release --parallel
    if ($LASTEXITCODE -ne 0) { throw "cmake build failed ($LASTEXITCODE)" }
}
finally { Pop-Location }

Write-Host "Build complete: $build"
Get-ChildItem -Recurse -Filter 'libtoxcore*.a' $build | Format-Table FullName,Length

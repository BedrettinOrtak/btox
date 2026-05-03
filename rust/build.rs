//! `build.rs` — Statik `libtoxcore.a` ve `libsodium.a`'yı
//! Android ABI'sine göre `vendor/android/<abi>/lib/` altından bulup linkler.
//!
//! Beklenen yerleşim:
//!   vendor/android/x86_64/lib/{libtoxcore.a,libsodium.a}
//!   vendor/android/arm64-v8a/lib/{libtoxcore.a,libsodium.a}
//!   vendor/android/armeabi-v7a/lib/{libtoxcore.a,libsodium.a} (opsiyonel)
//!   vendor/android/<abi>/include/tox/tox.h (referans amaçlı)
//!
//! Eğer ABI'ya ait klasör veya kütüphaneler yoksa link adımı atlanır;
//! bu durumda sembol çözümleme link aşamasında hata verir. Sodium build
//! tamamlanana kadar kütüphaneleri kopyalamak `scripts/install_vendor.ps1`
//! ile yapılır.

use std::env;
use std::path::PathBuf;

fn main() {
    let target = env::var("TARGET").unwrap_or_default();
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap());

    // Sadece Android hedeflerinde toxcore/sodium ile linkleyeceğiz.
    if !target.contains("android") {
        return;
    }

    let abi = match target.as_str() {
        "x86_64-linux-android" => "x86_64",
        "aarch64-linux-android" => "arm64-v8a",
        "armv7-linux-androideabi" => "armeabi-v7a",
        "i686-linux-android" => "x86",
        other => {
            println!("cargo:warning=Unknown Android target {other}, skipping toxcore link");
            return;
        }
    };

    let vendor = manifest_dir.join("vendor").join("android").join(abi);
    let lib_dir = vendor.join("lib");

    let toxcore_a = lib_dir.join("libtoxcore.a");
    let sodium_a = lib_dir.join("libsodium.a");

    println!("cargo:rerun-if-changed=vendor/android/{abi}/lib/libtoxcore.a");
    println!("cargo:rerun-if-changed=vendor/android/{abi}/lib/libsodium.a");

    if !toxcore_a.exists() || !sodium_a.exists() {
        println!(
            "cargo:warning=Vendor libraries not found for {abi} at {} — \
             toxcore symbols will be unresolved at link time. \
             Build libsodium + c-toxcore and copy artifacts.",
            lib_dir.display()
        );
        return;
    }

    println!("cargo:rustc-link-search=native={}", lib_dir.display());
    // Statik link sırası: toxcore, sodium (toxcore sodium'a bağımlı)
    println!("cargo:rustc-link-lib=static=toxcore");
    println!("cargo:rustc-link-lib=static=sodium");
    // Android NDK üzerinde libm/libc/libdl/liblog otomatik gelir, ama açık tut.
    println!("cargo:rustc-link-lib=dylib=log");
    println!("cargo:rustc-link-lib=dylib=m");
}

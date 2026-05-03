# BTOX Android

qTox (Tox protokolü) ile tam uyumlu, Rust + Flutter tabanlı modern Android istemcisi.

## Mimari

```
btox/
├── rust/                       # Rust çekirdeği (Tox Core, P2P, kripto)
│   ├── Cargo.toml
│   └── src/
│       ├── lib.rs              # FFI giriş noktası (flutter_rust_bridge)
│       ├── tox_id.rs           # Tox ID üretimi / yönetimi
│       ├── friends.rs          # Arkadaşlık istekleri
│       ├── p2p.rs              # P2P bağlantı katmanı
│       ├── messaging.rs        # Metin mesajlaşma
│       ├── voice.rs            # Push-to-talk ses paketleri
│       └── file_transfer.rs    # Chunk tabanlı (10GB+) dosya transferi
│
├── flutter/                    # Flutter ön yüz (Android)
│   ├── pubspec.yaml
│   ├── flutter_rust_bridge.yaml
│   └── lib/
│       ├── main.dart
│       ├── bridge_generated.dart   # otomatik üretilir
│       ├── screens/
│       │   ├── home_screen.dart
│       │   ├── add_friend_screen.dart
│       │   ├── chat_screen.dart
│       │   └── file_transfer_screen.dart
│       └── widgets/
│           └── push_to_talk_button.dart
│
└── android/                    # Android Gradle yapılandırması (Flutter create üretir)
```

## Kurulum

### Windows önkoşulları
- **Rust toolchain**: https://rustup.rs
- **Visual Studio 2022 Build Tools** (C++ workload) — yerel `cargo check` için gereklidir.
  ```powershell
  winget install Microsoft.VisualStudio.2022.BuildTools --override "--add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
  ```
- **Android Studio** (NDK + SDK) — Android için cross-compile.
- **Flutter SDK** ≥ 3.19: https://docs.flutter.dev/get-started/install/windows
- **JDK 17** (Android Gradle plugin için)

### Rust toolchain (Android target)
```powershell
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
cargo install cargo-ndk flutter_rust_bridge_codegen
```

### Flutter projesi oluşturma
```powershell
cd flutter
flutter create . --platforms=android --org=org.btox
flutter pub get
```

### Bridge kodu üretimi
```powershell
flutter_rust_bridge_codegen generate
```

### Rust kütüphanesini Android için derleme
```powershell
cd rust
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o ../flutter/android/app/src/main/jniLibs build --release
```

> Tek satırlık alternatif: `./scripts/build-rust-android.ps1`

### Çalıştırma
```powershell
cd flutter
flutter run
```

## Modüller

1. **Rust çekirdeği** — Tox kimliği, arkadaşlar, P2P, mesaj/dosya/ses akışı
2. **flutter_rust_bridge** — Asenkron FFI köprüsü (Stream destekli)
3. **Flutter UI** — Arkadaş ekleme, sohbet, push-to-talk, chunk dosya gönderimi

## Notlar

- Bu repo **iskelet** kodu içerir; `tox-rs` veya `toxcore-c` entegrasyonu ilerleyen aşamada bağlanacaktır.
- Dosya transfer modülü 1 MB chunk varsayılanı ile 10+ GB dosyaları destekleyecek şekilde tasarlanmıştır.

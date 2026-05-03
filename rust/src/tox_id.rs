//! Tox kimlik (ID) yönetimi.
//!
//! qTox uyumlu Tox ID formatı: 32 bayt public key + 4 bayt nospam + 2 bayt checksum
//! = 38 bayt → 76 karakter HEX (büyük harf).

use anyhow::{Context, Result};
use ed25519_dalek::SigningKey;
use rand::RngCore;

#[flutter_rust_bridge::frb(ignore)]
pub struct ToxIdentity {
    pub profile_name: String,
    pub signing_key: SigningKey,
    pub public_key: [u8; 32],
    pub nospam: [u8; 4],
}

impl ToxIdentity {
    /// Yeni bir kimlik üret veya diskten yükle (TODO: kalıcı saklama).
    pub fn create_or_load(profile_name: &str) -> Result<Self> {
        // TODO: profil dosyasından yükleme (encrypted .tox formatı).
        Self::generate(profile_name)
    }

    /// Yeni rastgele bir Tox kimliği üret.
    pub fn generate(profile_name: &str) -> Result<Self> {
        let mut rng = rand::thread_rng();
        let mut secret = [0u8; 32];
        rng.fill_bytes(&mut secret);
        let signing_key = SigningKey::from_bytes(&secret);
        let public_key = signing_key.verifying_key().to_bytes();

        let mut nospam = [0u8; 4];
        rng.fill_bytes(&mut nospam);

        Ok(Self {
            profile_name: profile_name.to_string(),
            signing_key,
            public_key,
            nospam,
        })
    }

    /// 76 karakterlik qTox uyumlu Tox ID üret.
    pub fn tox_id_string(&self) -> String {
        let mut id = [0u8; 38];
        id[0..32].copy_from_slice(&self.public_key);
        id[32..36].copy_from_slice(&self.nospam);
        let checksum = compute_checksum(&id[0..36]);
        id[36..38].copy_from_slice(&checksum);
        hex::encode_upper(id)
    }

    pub fn public_key_hex(&self) -> String {
        hex::encode_upper(self.public_key)
    }

    pub fn nospam_hex(&self) -> String {
        hex::encode_upper(self.nospam)
    }
}

/// Tox checksum: ilk 36 baytın ikişer baytlık XOR'u.
fn compute_checksum(data: &[u8]) -> [u8; 2] {
    let mut sum = [0u8; 2];
    for (i, b) in data.iter().enumerate() {
        sum[i % 2] ^= b;
    }
    sum
}

/// Bir Tox ID dizesinin geçerliliğini doğrular.
pub fn validate_tox_id(tox_id: &str) -> Result<[u8; 38]> {
    if tox_id.len() != 76 {
        anyhow::bail!("Tox ID 76 karakter olmalı (alındı: {})", tox_id.len());
    }
    let bytes = hex::decode(tox_id).context("Geçersiz HEX")?;
    if bytes.len() != 38 {
        anyhow::bail!("Tox ID 38 bayt olmalı");
    }
    let expected = compute_checksum(&bytes[0..36]);
    if expected != bytes[36..38] {
        anyhow::bail!("Tox ID checksum hatalı");
    }
    let mut out = [0u8; 38];
    out.copy_from_slice(&bytes);
    Ok(out)
}

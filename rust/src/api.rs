//! BTOX Flutter ↔ Rust köprüsü için açık API yüzeyi.
//! `flutter_rust_bridge_codegen` bu modülü tarayarak Dart tarafını üretir.
//!
//! Tüm gerçek Tox protokol işlemleri `crate::toxcore::ToxCore` üzerinden,
//! yani `c-toxcore` C kütüphanesi aracılığıyla yapılır. Bu sayede masaüstü
//! qTox istemcileriyle gerçek DHT üzerinden mesajlaşılabilir.

use std::path::PathBuf;

use anyhow::Result;
use serde::{Deserialize, Serialize};

use crate::core;
use crate::tox_id::ToxIdentity;
use crate::toxcore::{ToxCore, ToxEvent};

// ============================================================================
//  Tox kimliği
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ToxIdInfo {
    pub tox_id: String,
    pub public_key: String,
    pub nospam: String,
}

/// Çekirdeği başlat.
/// `data_dir`: Profil .tox dosyalarının saklanacağı dizin (Flutter tarafından
/// `getApplicationDocumentsDirectory()` ile sağlanır).
pub fn init_core(data_dir: String) -> Result<String> {
    #[cfg(target_os = "android")]
    {
        android_logger::init_once(
            android_logger::Config::default().with_max_level(log::LevelFilter::Info),
        );
    }
    log::info!("BTOX çekirdeği başlatıldı (data_dir={})", data_dir);
    let mut c = core().lock().unwrap();
    let dir = if data_dir.is_empty() {
        std::env::temp_dir().join("btox")
    } else {
        PathBuf::from(data_dir)
    };
    let _ = std::fs::create_dir_all(&dir);
    c.profile_dir = Some(dir);
    Ok("BTOX core ready".to_string())
}

/// Yeni bir Tox kimliği üret veya mevcut profili yükle.
pub fn create_or_load_identity(profile_name: String) -> Result<ToxIdInfo> {
    let mut c = core().lock().unwrap();
    let dir = c
        .profile_dir
        .clone()
        .unwrap_or_else(|| std::env::temp_dir().join("btox"));
    let _ = std::fs::create_dir_all(&dir);

    let safe_name = if profile_name.trim().is_empty() {
        "btox".to_string()
    } else {
        profile_name
            .chars()
            .filter(|ch| ch.is_alphanumeric() || *ch == '_' || *ch == '-')
            .collect::<String>()
    };
    let profile_path = dir.join(format!("{safe_name}.tox"));

    let tox = ToxCore::new(profile_path.clone()).map_err(anyhow::Error::msg)?;
    let _ = tox.set_name(&safe_name);
    let _ = tox.set_status_message("BTOX mobile");
    let _ = tox.save();

    let addr = tox.self_address_hex();
    let nospam = if addr.len() >= 32 * 2 + 4 * 2 {
        addr[(32 * 2)..(32 * 2 + 4 * 2)].to_string()
    } else {
        String::new()
    };

    let info = ToxIdInfo {
        tox_id: addr,
        public_key: tox.self_public_key_hex(),
        nospam,
    };

    if let Ok(legacy) = ToxIdentity::create_or_load(&safe_name) {
        c.identity = Some(legacy);
    }
    c.tox = Some(tox);
    Ok(info)
}

/// Mevcut Tox ID'yi döndür (76 hex karakter, qTox uyumlu).
pub fn get_my_tox_id() -> Result<String> {
    let c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        return Ok(tox.self_address_hex());
    }
    c.identity
        .as_ref()
        .map(|i| i.tox_id_string())
        .ok_or_else(|| anyhow::anyhow!("Kimlik henüz oluşturulmadı"))
}

/// Kendi bağlantı durumu (0=offline, 1=TCP, 2=UDP).
pub fn get_connection_status() -> Result<i32> {
    let c = core().lock().unwrap();
    Ok(c.tox.as_ref().map(|t| t.self_connection_status()).unwrap_or(0))
}

/// Ağ değişimi sonrasında (WiFi <-> Ethernet <-> Mobil) DHT bootstrap'i
/// zorla yenile. Flutter tarafı `connectivity_plus` ile dinleyip çağırabilir.
pub fn force_rebootstrap() -> Result<()> {
    let c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        tox.force_rebootstrap();
    }
    Ok(())
}

// ============================================================================
//  Arkadaşlar
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Friend {
    pub id: u32,
    pub tox_id: String,
    pub name: String,
    pub status: String,
}

pub fn send_friend_request(tox_id: String, message: String) -> Result<u32> {
    let mut c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        let id = tox.add_friend(&tox_id, &message).map_err(anyhow::Error::msg)?;
        let _ = tox.save();
        let pk_hex = tox.friend_public_key_hex(id).unwrap_or_default();
        c.friends.upsert(id, pk_hex, String::new(), "offline".into());
        return Ok(id);
    }
    c.friends.send_request(&tox_id, &message)
}

pub fn list_friends() -> Result<Vec<Friend>> {
    let mut c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        let ids = tox.friend_list();
        let mut out = Vec::with_capacity(ids.len());
        for id in ids {
            let pk = tox.friend_public_key_hex(id).unwrap_or_default();
            let connected = tox.friend_connected(id);
            let cached = c.friends.get(id);
            out.push(Friend {
                id,
                tox_id: pk,
                name: cached.as_ref().map(|f| f.name.clone()).unwrap_or_default(),
                status: if connected { "online".into() } else { "offline".into() },
            });
        }
        return Ok(out);
    }
    Ok(c.friends.list())
}

pub fn accept_friend_request(request_id: u32) -> Result<u32> {
    // toxcore otomatik kabul ediyor; bu sadece cache'i günceller.
    let mut c = core().lock().unwrap();
    c.friends.accept(request_id)
}

// ============================================================================
//  Mesajlar
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChatMessage {
    pub friend_id: u32,
    pub text: String,
    pub timestamp: i64,
    pub outgoing: bool,
}

pub fn send_text_message(friend_id: u32, text: String) -> Result<()> {
    let mut c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        tox.send_message(friend_id, &text).map_err(anyhow::Error::msg)?;
    }
    c.messages.send_text(friend_id, &text)
}

pub fn get_chat_history(friend_id: u32) -> Result<Vec<ChatMessage>> {
    let c = core().lock().unwrap();
    Ok(c.messages.history(friend_id))
}

/// Dart tarafından Timer.periodic ile çağrılacak hızlı yoklama.
/// Toxcore olaylarını cache'e göçürür ve bir İşlem yapıldıysa profili kaydeder.
/// Dönüş değeri: tetiklenen olay sayısı (UI yenileme için işaret).
pub fn poll_tox_events() -> Result<u32> {
    let mut c = core().lock().unwrap();
    let n = drain_tox_events(&mut c);
    Ok(n)
}

// ============================================================================
//  Push-to-talk ses (yerel buffer; toxav sonraki aşama)
// ============================================================================

pub fn send_voice_chunk(friend_id: u32, pcm_data: Vec<u8>) -> Result<()> {
    let mut c = core().lock().unwrap();
    c.voice.send_chunk(friend_id, &pcm_data)
}

pub fn start_ptt_session(friend_id: u32) -> Result<u32> {
    let mut c = core().lock().unwrap();
    c.voice.start_session(friend_id)
}

pub fn end_ptt_session(session_id: u32) -> Result<()> {
    let mut c = core().lock().unwrap();
    c.voice.end_session(session_id)
}

// ============================================================================
//  Dosya transferi
// ============================================================================

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileTransferInfo {
    pub transfer_id: u64,
    pub friend_id: u32,
    pub file_name: String,
    pub total_size: u64,
    pub bytes_transferred: u64,
    pub chunk_size: u32,
    pub state: String,
}

pub fn start_file_send(
    friend_id: u32,
    file_path: String,
    chunk_size: Option<u32>,
) -> Result<FileTransferInfo> {
    let mut c = core().lock().unwrap();
    c.files
        .start_send(friend_id, &file_path, chunk_size.unwrap_or(1024 * 1024))
}

pub fn pause_transfer(transfer_id: u64) -> Result<()> {
    let mut c = core().lock().unwrap();
    c.files.pause(transfer_id)
}

pub fn resume_transfer(transfer_id: u64) -> Result<()> {
    let mut c = core().lock().unwrap();
    c.files.resume(transfer_id)
}

pub fn cancel_transfer(transfer_id: u64) -> Result<()> {
    let mut c = core().lock().unwrap();
    c.files.cancel(transfer_id)
}

pub fn list_transfers() -> Result<Vec<FileTransferInfo>> {
    let c = core().lock().unwrap();
    Ok(c.files.list())
}

// ============================================================================
//  Dahili
// ============================================================================

fn drain_tox_events(c: &mut crate::BtoxCore) -> u32 {
    let events = match &c.tox {
        Some(t) => t.drain_events(),
        None => return 0,
    };
    let mut n: u32 = 0;
    let mut needs_save = false;
    for ev in events {
        n += 1;
        match ev {
            ToxEvent::FriendAdded {
                friend_id,
                public_key_hex,
            } => {
                c.friends
                    .upsert(friend_id, public_key_hex, String::new(), "offline".into());
                needs_save = true;
            }
            ToxEvent::FriendName { friend_id, name } => {
                c.friends.set_name(friend_id, name);
                needs_save = true;
            }
            ToxEvent::FriendConnectionStatus {
                friend_id,
                connected,
            } => {
                c.friends.set_status(
                    friend_id,
                    if connected { "online" } else { "offline" }.into(),
                );
            }
            ToxEvent::FriendMessage { friend_id, message } => {
                let _ = c.messages.record_incoming(friend_id, &message);
            }
            ToxEvent::FriendRequest { .. } | ToxEvent::SelfConnectionStatus(_) => {}
            // Dosya transferi olayları şimdilik sadece loglanır; gelecekte
            // FileTransferManager'a yönlendirilecek.
            ToxEvent::FileRecvOffer { .. }
            | ToxEvent::FileRecvChunk { .. }
            | ToxEvent::FileChunkRequest { .. } => {}
        }
    }
    // Profili sadece anlamlı bir değişiklik olduğunda kaydet (UI thread'i bloklamaz).
    if needs_save {
        if let Some(tox) = &c.tox {
            let _ = tox.save();
        }
    }
    n
}

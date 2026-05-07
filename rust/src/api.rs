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

/// Arka plan bildirim kaydı; Dart `drain_notifications()` ile çeker.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NotifyItem {
    /// 0 = mesaj, 1 = dosya teklifi, 2 = arkadaşlık isteği
    pub kind: i32,
    pub friend_id: u32,
    pub title: String,
    pub body: String,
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
    c.profile_dir = Some(dir.clone());
    // Mesaj geçmişini diskten yükle (NDJSON).
    c.messages.set_data_dir(&dir);
    Ok("BTOX core ready".to_string())
}

/// Halka açık indirme klasörünü ayarla. Ayarlanmazsa profile_dir/downloads kullanılır.
/// Android tarafında Dart `/storage/emulated/0/Download/btox` gibi bir yol verir.
pub fn set_downloads_dir(path: String) -> Result<()> {
    let mut c = core().lock().unwrap();
    let p = PathBuf::from(&path);
    let _ = std::fs::create_dir_all(&p);
    log::info!("İndirme klasörü ayarlandı: {}", p.display());
    c.downloads_dir = Some(p);
    Ok(())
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
    let is_new_profile = !profile_path.exists();

    let tox = ToxCore::new(profile_path.clone()).map_err(anyhow::Error::msg)?;
    // İlk kurulumda adı boş bırak — UI ilk girişte kullanıcıdan ister.
    // Mevcut profilde savedata içindeki kayıtlı adı bozma.
    if is_new_profile {
        let _ = tox.save();
    }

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
    // Mevcut avatar.png varsa yolu hatırla — bağlanan arkadaşlara otomatik yayınlanır.
    let avatar_file = dir.join("avatar.png");
    if avatar_file.exists() {
        c.self_avatar_path = Some(avatar_file);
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

/// Toxcore'da kayıtlı kendi görünen adımız. Boş ise UI ilk-giriş diyaloğu
/// göstermelidir.
pub fn get_self_name() -> Result<String> {
    let c = core().lock().unwrap();
    Ok(c.tox.as_ref().map(|t| t.self_name()).unwrap_or_default())
}

/// Kullanıcının ilk girişte (veya ayarlardan) belirlediği görünen adı kaydet.
/// Profili diske flush eder, böylece yeniden başlatmada korunur.
pub fn set_self_name(name: String) -> Result<()> {
    let c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        tox.set_name(name.trim()).map_err(anyhow::Error::msg)?;
        let _ = tox.save();
    }
    Ok(())
}

// ============================================================================
//  Kullanıcı durumu (Online / Away / Busy) ve durum mesajı
// ============================================================================

/// 0 = Online (NONE), 1 = Away, 2 = Busy
pub fn get_self_user_status() -> Result<i32> {
    let c = core().lock().unwrap();
    Ok(c.tox.as_ref().map(|t| t.self_user_status()).unwrap_or(0))
}

pub fn set_self_user_status(status: i32) -> Result<()> {
    let c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        tox.set_user_status(status).map_err(anyhow::Error::msg)?;
        let _ = tox.save();
    }
    Ok(())
}

pub fn get_self_status_message() -> Result<String> {
    let c = core().lock().unwrap();
    Ok(c.tox.as_ref().map(|t| t.self_status_message()).unwrap_or_default())
}

pub fn set_self_status_message(message: String) -> Result<()> {
    let c = core().lock().unwrap();
    if let Some(tox) = &c.tox {
        tox.set_status_message(&message).map_err(anyhow::Error::msg)?;
        let _ = tox.save();
    }
    Ok(())
}

// ============================================================================
//  Avatar
// ============================================================================

/// Kendi avatarımızın (PNG) diskteki yolunu döndürür. Boş ise henüz ayarlanmamıştır.
pub fn get_self_avatar_path() -> Result<String> {
    let c = core().lock().unwrap();
    Ok(c.self_avatar_path
        .as_ref()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default())
}

/// Kullanıcının seçtiği bir görseli (PNG) avatar olarak ayarla. `<profile_dir>/avatar.png`
/// konumuna kopyalanır ve tüm bağlı arkadaşlara yayınlanır. `source_path` boş ise
/// avatar kaldırılır (0-byte teklif yayınlanır).
pub fn set_self_avatar(source_path: String) -> Result<()> {
    let mut c = core().lock().unwrap();
    let profile_dir = c
        .profile_dir
        .clone()
        .ok_or_else(|| anyhow::anyhow!("Profil dizini ayarlanmadı"))?;
    let target = profile_dir.join("avatar.png");

    if source_path.trim().is_empty() {
        // Avatarı kaldır
        let _ = std::fs::remove_file(&target);
        c.self_avatar_path = None;
        if let Some(tox) = &c.tox {
            tox.broadcast_avatar(None);
        }
        return Ok(());
    }

    let src = PathBuf::from(&source_path);
    std::fs::copy(&src, &target)
        .map_err(|e| anyhow::anyhow!("Avatar kopyalanamadı: {e}"))?;
    c.self_avatar_path = Some(target.clone());

    if let Some(tox) = &c.tox {
        tox.broadcast_avatar(Some(&target));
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
    /// 0=NONE/online, 1=AWAY, 2=BUSY (qTox uyumlu user-status)
    pub user_status: i32,
    /// Arkadaşın ayarladığı durum mesajı (UTF-8). Boş olabilir.
    pub status_message: String,
    /// Arkadaşın avatarının diskteki yolu. Boş ise avatar yok / henüz alınmadı.
    pub avatar_path: String,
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
            let cached_name = c
                .friends
                .get(id)
                .as_ref()
                .map(|f| f.name.clone())
                .filter(|n| !n.is_empty())
                .unwrap_or_default();
            let name = if cached_name.is_empty() {
                tox.friend_name(id)
            } else {
                cached_name
            };
            // user_status / status_message anlık olarak toxcore'dan okunur.
            let user_status = if connected { tox.friend_user_status(id) } else { 0 };
            let status_message = tox.friend_status_message(id);
            // Avatar yolu cache'ten gelir (callback `<profile_dir>/avatars/<pk>.png` yazar).
            let avatar_path = c
                .friends
                .get(id)
                .map(|f| f.avatar_path.clone())
                .filter(|s| !s.is_empty())
                .or_else(|| {
                    // Yoksa diskte var mı? (yeniden başlatma sonrası)
                    c.profile_dir
                        .as_ref()
                        .map(|d| d.join("avatars").join(format!("{}.png", pk)))
                        .filter(|p| p.exists())
                        .map(|p| p.to_string_lossy().into_owned())
                })
                .unwrap_or_default();
            out.push(Friend {
                id,
                tox_id: pk,
                name,
                status: if connected { "online".into() } else { "offline".into() },
                user_status,
                status_message,
                avatar_path,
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

/// Arka plana düşmüş UI tarafının bildirim olarak göstereceği olayları çeker.
/// Her çağrı buffer'ı boşaltır.
pub fn drain_notifications() -> Result<Vec<NotifyItem>> {
    let mut c = core().lock().unwrap();
    Ok(std::mem::take(&mut c.pending_notifications))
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
    // Split-borrow: c.tox (immutable) ve c.files (mutable) ayrı alanlar.
    let core_ref: &mut crate::BtoxCore = &mut *c;
    let tox = core_ref
        .tox
        .as_ref()
        .ok_or_else(|| anyhow::anyhow!("Tox başlatılmadı"))?;
    let info = core_ref.files.start_send(
        tox,
        friend_id,
        &file_path,
        chunk_size.unwrap_or(1024 * 1024),
    )?;
    // Sohbete bir gönderildi etiketi düş — kullanıcı chat içinde de görsün.
    let label = format!("📎 {} ({})", info.file_name, human_size(info.total_size));
    let _ = c.messages.send_text(friend_id, &label);
    Ok(info)
}

fn human_size(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut v = bytes as f64;
    let mut u = 0usize;
    while v >= 1024.0 && u < UNITS.len() - 1 {
        v /= 1024.0;
        u += 1;
    }
    format!("{:.2} {}", v, UNITS[u])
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
    // UI-anlamlı olaylar (mesaj, arkadaş, dosya teklifi/EOF) sayısı.
    // Dosya chunk istek/cevapları çok yüksek frekansla gelir; UI tick'ini
    // tetiklemiyoruz, aksi halde Flutter ana thread'i tıkanır (ANR).
    let mut ui_n: u32 = 0;
    let mut needs_save = false;
    for ev in events {
        match ev {
            ToxEvent::FriendAdded {
                friend_id,
                public_key_hex,
            } => {
                c.friends
                    .upsert(friend_id, public_key_hex, String::new(), "offline".into());
                needs_save = true;
                ui_n += 1;
            }
            ToxEvent::FriendName { friend_id, name } => {
                c.friends.set_name(friend_id, name);
                needs_save = true;
                ui_n += 1;
            }
            ToxEvent::FriendConnectionStatus {
                friend_id,
                connected,
            } => {
                c.friends.set_status(
                    friend_id,
                    if connected { "online" } else { "offline" }.into(),
                );
                // Arkadaş bağlandığında avatarımızı ona ilet (qTox sözleşmesi):
                // - Avatarımız varsa PNG dosyası gönderilir.
                // - Avatarımız yoksa 0-byte teklif gönderilir, böylece karşı taraf
                //   eski cache'i temizleyebilir.
                if connected {
                    let avatar = c.self_avatar_path.clone();
                    if let Some(tox) = &c.tox {
                        let _ = tox.send_avatar(friend_id, avatar.as_deref());
                    }
                }
                ui_n += 1;
            }
            ToxEvent::FriendStatus { friend_id, status } => {
                c.friends.set_user_status(friend_id, status);
                ui_n += 1;
            }
            ToxEvent::FriendStatusMessage { friend_id, message } => {
                c.friends.set_status_message(friend_id, message);
                ui_n += 1;
            }
            ToxEvent::FriendAvatar { friend_id, path } => {
                c.friends.set_avatar_path(friend_id, path);
                ui_n += 1;
            }
            ToxEvent::FriendMessage { friend_id, message } => {
                let _ = c.messages.record_incoming(friend_id, &message);
                let title = c
                    .friends
                    .get(friend_id)
                    .map(|f| f.name.clone())
                    .filter(|s| !s.is_empty())
                    .unwrap_or_else(|| format!("Arkadaş #{friend_id}"));
                c.pending_notifications.push(NotifyItem {
                    kind: 0,
                    friend_id,
                    title,
                    body: message,
                });
                ui_n += 1;
            }
            ToxEvent::FriendRequest { .. } | ToxEvent::SelfConnectionStatus(_) => {}

            // ----------------------------------------------------------------
            //  Dosya transferi olayları
            // ----------------------------------------------------------------
            ToxEvent::FileRecvOffer {
                friend_id,
                file_number,
                kind: _,
                file_size,
                filename,
            } => {
                // İndirme dizini: önce kullanıcı ayarlamışsa onu kullan,
                // yoksa profile_dir/downloads (uygulama özel alanı).
                let dl_dir = c
                    .downloads_dir
                    .clone()
                    .or_else(|| c.profile_dir.clone().map(|p| p.join("downloads")))
                    .unwrap_or_else(|| std::env::temp_dir().join("btox").join("downloads"));
                // accept_offer artık tox handle'ına da ihtiyaç duyuyor (dosyayı ToxCore'a register etmek için).
                let core_ref: &mut crate::BtoxCore = &mut *c;
                let info = if let Some(tox) = core_ref.tox.as_ref() {
                    core_ref
                        .files
                        .accept_offer(tox, friend_id, file_number, file_size, &filename, &dl_dir)
                } else {
                    Err(anyhow::anyhow!("Tox başlatılmadı"))
                };
                // Toxcore'a kabul (RESUME) gönder
                if let Some(tox) = c.tox.as_ref() {
                    let _ = tox.file_control(
                        friend_id,
                        file_number,
                        crate::tox_sys::TOX_FILE_CONTROL::RESUME,
                    );
                }
                if let Ok(i) = info {
                    let label = format!("📎 {} ({}) — alınıyor", i.file_name, human_size(i.total_size));
                    c.messages.record_incoming(friend_id, &label);
                    let title = c
                        .friends
                        .get(friend_id)
                        .map(|f| f.name.clone())
                        .filter(|s| !s.is_empty())
                        .unwrap_or_else(|| format!("Arkadaş #{friend_id}"));
                    c.pending_notifications.push(NotifyItem {
                        kind: 1,
                        friend_id,
                        title,
                        body: format!("📎 {} ({})", i.file_name, human_size(i.total_size)),
                    });
                }
                ui_n += 1;
            }
            ToxEvent::FileRecvChunk {
                friend_id,
                file_number,
                position,
                data: _,
            } => {
                // Yazma işlemi callback içinde yapıldı; bu olay sadece progress sinyali.
                // `position` alanı, alınan toplam bayt sayısını içerir.
                c.files.set_progress(friend_id, file_number, position);
                // EOF olayını da burada finalize edebiliriz (callback dosyayı zaten kapattı).
                if position == 0 {
                    // ilk progress event
                } else if c.files.is_complete(friend_id, file_number) {
                    c.files.finalize(friend_id, file_number, true);
                }
                ui_n += 1;
            }
            ToxEvent::FileChunkRequest {
                friend_id,
                file_number,
                position,
                length,
            } => {
                if length == 0 {
                    // EOF
                    c.files.finalize(friend_id, file_number, true);
                } else {
                    // Progress sinyali — `position` alanı bayt cinsinden ilerlemeyi tutuyor.
                    c.files.set_progress(friend_id, file_number, position);
                }
                ui_n += 1;
            }
        }
    }
    // Profili sadece anlamlı bir değişiklik olduğunda kaydet (UI thread'i bloklamaz).
    if needs_save {
        if let Some(tox) = &c.tox {
            let _ = tox.save();
        }
    }
    ui_n
}

//! `toxcore` — Gerçek `c-toxcore` üzerine kurulu Tox protokol motoru.
//!
//! Bu modül `*mut Tox` işaretçisine sahip olur, `tox_iterate` döngüsünü
//! ayrı bir thread'de çalıştırır ve thread-safe API üzerinden Rust tarafının
//! tox.h fonksiyonlarına erişmesini sağlar.
//!
//! - Friend isteği geldiğinde otomatik kabul edilir (qTox uyumluluğu için).
//! - Gelen mesajlar / dosyalar olay kuyruklarına yazılır; üst katman bunları
//!   `drain_events()` ile okur.

#![allow(dead_code)]

use std::collections::{HashMap, VecDeque};
use std::ffi::CString;
use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::raw::c_void;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::Duration;

use crate::tox_sys::*;

// ---------------------------------------------------------------------------
//  Sabitler — Tox DHT bootstrap düğümleri (qTox ile aynı liste)
// ---------------------------------------------------------------------------

const BOOTSTRAP_NODES: &[(&str, u16, &str)] = &[
    (
        "tox.verdict.gg",
        33445,
        "1C5293AEF2114717547B39DA8EA6F1E331E5E358B35F9B6B5F19317911C5F976",
    ),
    (
        "tox.abilinski.com",
        33445,
        "10C00EB250C3233E343E2AEBA07115A5C28920E9C8D29492F6D00B29049EDC7E",
    ),
    (
        "tox.plastiras.org",
        33445,
        "8E8B63299B3D520FB377FE5100E65E3322F7AE5B20A0ACED2981769FC5B43725",
    ),
    (
        "tox.kurnevsky.net",
        33445,
        "82EF82BA33445A1F91A7DB27189ECFC0C013E06E3DA71F588ED692BED625EC23",
    ),
    (
        "tox2.abilinski.com",
        33445,
        "7A6098B590BDC73F9723FC59F82B3F9085A64D1B213AAF8E610FD351930D052D",
    ),
];

// ---------------------------------------------------------------------------
//  Olay tipleri (Rust tarafına döndürülür)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub enum ToxEvent {
    SelfConnectionStatus(bool),
    FriendRequest {
        public_key_hex: String,
        message: String,
    },
    FriendAdded {
        friend_id: u32,
        public_key_hex: String,
    },
    FriendConnectionStatus {
        friend_id: u32,
        connected: bool,
    },
    FriendName {
        friend_id: u32,
        name: String,
    },
    FriendStatus {
        friend_id: u32,
        /// 0=NONE/online, 1=AWAY, 2=BUSY
        status: i32,
    },
    FriendStatusMessage {
        friend_id: u32,
        message: String,
    },
    FriendAvatar {
        friend_id: u32,
        path: String,
    },
    FriendMessage {
        friend_id: u32,
        message: String,
    },
    FileRecvOffer {
        friend_id: u32,
        file_number: u32,
        kind: u32,
        file_size: u64,
        filename: String,
    },
    FileRecvChunk {
        friend_id: u32,
        file_number: u32,
        position: u64,
        data: Vec<u8>,
    },
    FileChunkRequest {
        friend_id: u32,
        file_number: u32,
        position: u64,
        length: usize,
    },
}

// ---------------------------------------------------------------------------
//  Paylaşılan Durum
// ---------------------------------------------------------------------------

struct SharedState {
    events: VecDeque<ToxEvent>,
    /// Yeni eklenen friend'ler için tox_iterate sonrası işlem listesi
    pending_accept: VecDeque<[u8; TOX_PUBLIC_KEY_SIZE]>,
    /// Giden dosya transferleri: (friend_id, file_number) → açık dosya kolu + toplam boy.
    /// `cb_file_chunk_request` callback'i bu kola erişir, chunk'ı diskten okur ve
    /// doğrudan `tox_file_send_chunk` ile gönderir; böylece transfer iterate
    /// hızında akar, Dart polling'i beklemez.
    outgoing_files: HashMap<(u32, u32), OutgoingTransfer>,
    /// Gelen dosya transferleri: aynı şekilde callback içinden yazılır.
    incoming_files: HashMap<(u32, u32), IncomingTransfer>,
    /// Giden avatar transferleri (TOX_FILE_KIND::AVATAR). Diskten okunup gönderilir.
    outgoing_avatars: HashMap<(u32, u32), OutgoingTransfer>,
    /// Gelen avatar transferleri. Tamamlandığında hedef yola taşınır ve
    /// `FriendAvatar` olayı yayınlanır.
    incoming_avatars: HashMap<(u32, u32), IncomingAvatar>,
    /// Avatar dosyalarının saklanacağı dizin (`<profile_dir>/avatars`).
    avatars_dir: Option<PathBuf>,
}

struct IncomingAvatar {
    file: File,
    total_size: u64,
    bytes_received: u64,
    /// Hedef diskteki nihai yol (örn. <profile_dir>/avatars/<pk_hex>.png).
    target_path: PathBuf,
    /// Arkadaşın public-key hex'i (avatar dosya adı için).
    friend_pk_hex: String,
}

struct OutgoingTransfer {
    file: File,
    total_size: u64,
    bytes_sent: u64,
}

struct IncomingTransfer {
    file: File,
    total_size: u64,
    bytes_received: u64,
}

impl SharedState {
    fn push(&mut self, ev: ToxEvent) {
        if self.events.len() > 1024 {
            self.events.pop_front();
        }
        self.events.push_back(ev);
    }
}

// ---------------------------------------------------------------------------
//  ToxCore — Yüksek seviyeli sarmalayıcı
// ---------------------------------------------------------------------------

/// `*mut Tox` için Send/Sync wrapper. Erişimler her zaman Mutex altında olduğundan
/// thread-güvenli kabul ediyoruz.
#[derive(Copy, Clone)]
struct ToxPtr(*mut Tox);
unsafe impl Send for ToxPtr {}
unsafe impl Sync for ToxPtr {}

pub struct ToxCore {
    handle: Arc<Mutex<ToxPtr>>,
    state: Arc<Mutex<SharedState>>,
    iter_thread: Option<JoinHandle<()>>,
    stop: Arc<Mutex<bool>>,
    profile_path: PathBuf,
    /// `tox_self_get_address` sonucu — bir kez hesaplanır, defalarca kilitsiz okunur.
    /// nospam değiştiğinde güncellenir.
    cached_address_hex: Arc<Mutex<String>>,
}

impl ToxCore {
    /// Yeni bir Tox örneği oluşturur veya `profile_path`'teki .tox kaydından yükler.
    pub fn new(profile_path: PathBuf) -> Result<Self, String> {
        unsafe {
            let mut err_opt = TOX_ERR_OPTIONS_NEW::OK;
            let opts = tox_options_new(&mut err_opt);
            if opts.is_null() {
                return Err(format!("tox_options_new failed: {:?}", err_opt));
            }

            tox_options_set_ipv6_enabled(opts, true);
            tox_options_set_udp_enabled(opts, true);
            tox_options_set_local_discovery_enabled(opts, true);

            // Mevcut profili yükle
            let savedata = std::fs::read(&profile_path).ok();
            if let Some(ref data) = savedata {
                tox_options_set_savedata_type(opts, TOX_SAVEDATA_TYPE::TOX_SAVE);
                tox_options_set_savedata_data(opts, data.as_ptr(), data.len());
            } else {
                tox_options_set_savedata_type(opts, TOX_SAVEDATA_TYPE::NONE);
            }

            let mut err_new = TOX_ERR_NEW::OK;
            let tox = tox_new(opts, &mut err_new);
            tox_options_free(opts);
            if tox.is_null() {
                return Err(format!("tox_new failed: {:?}", err_new));
            }

            let state = Arc::new(Mutex::new(SharedState {
                events: VecDeque::new(),
                pending_accept: VecDeque::new(),
                outgoing_files: HashMap::new(),
                incoming_files: HashMap::new(),
                outgoing_avatars: HashMap::new(),
                incoming_avatars: HashMap::new(),
                avatars_dir: profile_path.parent().map(|p| p.join("avatars")),
            }));
            // Avatar dizinini önceden oluştur
            if let Some(dir) = profile_path.parent().map(|p| p.join("avatars")) {
                let _ = std::fs::create_dir_all(&dir);
            }

            // Callback'leri kur
            install_callbacks(tox, &state);

            // Bootstrap
            for (host, port, pk_hex) in BOOTSTRAP_NODES {
                let pk = match hex::decode(pk_hex) {
                    Ok(v) if v.len() == TOX_PUBLIC_KEY_SIZE => v,
                    _ => continue,
                };
                let host_c = match CString::new(*host) {
                    Ok(c) => c,
                    Err(_) => continue,
                };
                let mut e = TOX_ERR_BOOTSTRAP::OK;
                tox_bootstrap(tox, host_c.as_ptr(), *port, pk.as_ptr(), &mut e);
                let mut e2 = TOX_ERR_BOOTSTRAP::OK;
                tox_add_tcp_relay(tox, host_c.as_ptr(), *port, pk.as_ptr(), &mut e2);
            }

            // Adresi bir kez oku ve cache'le
            let mut addr_buf = [0u8; TOX_ADDRESS_SIZE];
            tox_self_get_address(tox, addr_buf.as_mut_ptr());
            let cached_address_hex = Arc::new(Mutex::new(hex::encode_upper(addr_buf)));

            let handle = Arc::new(Mutex::new(ToxPtr(tox)));
            let stop = Arc::new(Mutex::new(false));

            // Iterate thread
            let h2 = handle.clone();
            let st2 = state.clone();
            let stop2 = stop.clone();
            let iter = thread::spawn(move || {
                run_iterate(h2, st2, stop2);
            });

            Ok(ToxCore {
                handle,
                state,
                iter_thread: Some(iter),
                stop,
                profile_path,
                cached_address_hex,
            })
        }
    }

    /// Bekleyen olayları çek.
    pub fn drain_events(&self) -> Vec<ToxEvent> {
        let mut s = self.state.lock().unwrap();
        s.events.drain(..).collect()
    }

    /// 76-haneli onaltılık Tox ID (qTox formatı). Kilitsiz cache'den okur.
    pub fn self_address_hex(&self) -> String {
        self.cached_address_hex.lock().unwrap().clone()
    }

    pub fn self_public_key_hex(&self) -> String {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut buf = [0u8; TOX_PUBLIC_KEY_SIZE];
            tox_self_get_public_key(h.0, buf.as_mut_ptr());
            hex::encode_upper(buf)
        }
    }

    pub fn set_name(&self, name: &str) -> Result<(), String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let bytes = name.as_bytes();
            let mut e = TOX_ERR_SET_INFO::OK;
            let ok = tox_self_set_name(h.0, bytes.as_ptr(), bytes.len(), &mut e);
            if ok {
                Ok(())
            } else {
                Err(format!("set_name: {:?}", e))
            }
        }
    }

    /// Toxcore'da kayıtlı kendi adımız (UTF-8). Boş olabilir.
    pub fn self_name(&self) -> String {
        unsafe {
            let h = self.handle.lock().unwrap();
            let len = tox_self_get_name_size(h.0);
            if len == 0 {
                return String::new();
            }
            let mut buf = vec![0u8; len];
            tox_self_get_name(h.0, buf.as_mut_ptr());
            String::from_utf8_lossy(&buf).to_string()
        }
    }

    pub fn set_status_message(&self, msg: &str) -> Result<(), String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let bytes = msg.as_bytes();
            let mut e = TOX_ERR_SET_INFO::OK;
            let ok = tox_self_set_status_message(h.0, bytes.as_ptr(), bytes.len(), &mut e);
            if ok {
                Ok(())
            } else {
                Err(format!("set_status: {:?}", e))
            }
        }
    }

    /// Toxcore'da kayıtlı kendi durum mesajımız (UTF-8). Boş olabilir.
    pub fn self_status_message(&self) -> String {
        unsafe {
            let h = self.handle.lock().unwrap();
            let len = tox_self_get_status_message_size(h.0);
            if len == 0 {
                return String::new();
            }
            let mut buf = vec![0u8; len];
            tox_self_get_status_message(h.0, buf.as_mut_ptr());
            String::from_utf8_lossy(&buf).to_string()
        }
    }

    /// Kendi user-status'umuzu ayarla (0=NONE/online, 1=AWAY, 2=BUSY). qTox'taki
    /// "Müsait / Uzakta / Meşgul" seçeneklerine karşılık gelir; arkadaşlar otomatik
    /// olarak `tox_callback_friend_status` üzerinden güncellemeyi alır.
    pub fn set_user_status(&self, status: i32) -> Result<(), String> {
        let s = match status {
            1 => TOX_USER_STATUS::AWAY,
            2 => TOX_USER_STATUS::BUSY,
            _ => TOX_USER_STATUS::NONE,
        };
        unsafe {
            let h = self.handle.lock().unwrap();
            tox_self_set_status(h.0, s);
        }
        Ok(())
    }

    pub fn self_user_status(&self) -> i32 {
        unsafe {
            let h = self.handle.lock().unwrap();
            tox_self_get_status(h.0)
        }
    }

    /// Bir arkadaşın user-status'u (NONE/AWAY/BUSY).
    pub fn friend_user_status(&self, friend_id: u32) -> i32 {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut err: std::os::raw::c_int = 0;
            tox_friend_get_status(h.0, friend_id, &mut err)
        }
    }

    /// Bir arkadaşın durum mesajı (UTF-8). Boş olabilir.
    pub fn friend_status_message(&self, friend_id: u32) -> String {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut err: std::os::raw::c_int = 0;
            let len = tox_friend_get_status_message_size(h.0, friend_id, &mut err);
            if len == 0 {
                return String::new();
            }
            let mut buf = vec![0u8; len];
            let mut err2: std::os::raw::c_int = 0;
            if tox_friend_get_status_message(h.0, friend_id, buf.as_mut_ptr(), &mut err2) {
                String::from_utf8_lossy(&buf).to_string()
            } else {
                String::new()
            }
        }
    }

    /// Bir arkadaşa kendi avatarımızı (PNG) `TOX_FILE_KIND::AVATAR` ile gönder.
    /// `avatar_path` boş ise "avatar yok" anlamında 0-baytlık bir teklif gönderilir
    /// (qTox sözleşmesi). Genellikle arkadaş bağlandığında çağrılır.
    pub fn send_avatar(&self, friend_id: u32, avatar_path: Option<&std::path::Path>) -> Result<(), String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            // Avatar yok → 0-byte teklif
            let (file_size, file): (u64, Option<File>) = match avatar_path {
                Some(p) if p.exists() => {
                    let meta = std::fs::metadata(p).map_err(|e| format!("avatar meta: {e}"))?;
                    let f = File::open(p).map_err(|e| format!("avatar open: {e}"))?;
                    (meta.len(), Some(f))
                }
                _ => (0, None),
            };
            // Avatar dosya adı önemli değil — qTox boş ya da "avatar.png" kullanır.
            let name = b"avatar.png";
            let mut e = TOX_ERR_FILE_SEND::OK;
            let file_number = tox_file_send(
                h.0,
                friend_id,
                TOX_FILE_KIND::AVATAR as u32,
                file_size,
                std::ptr::null(), // toxcore SHA256 hesaplar
                name.as_ptr(),
                name.len(),
                &mut e,
            );
            if e != TOX_ERR_FILE_SEND::OK {
                return Err(format!("avatar file_send: {:?}", e));
            }
            drop(h);
            if let Some(f) = file {
                if let Ok(mut s) = self.state.lock() {
                    s.outgoing_avatars.insert(
                        (friend_id, file_number),
                        OutgoingTransfer { file: f, total_size: file_size, bytes_sent: 0 },
                    );
                }
            }
            Ok(())
        }
    }

    /// Tüm bağlı arkadaşlara avatarı yeniden yayınla (kullanıcı avatarını değiştirdiğinde).
    pub fn broadcast_avatar(&self, avatar_path: Option<&std::path::Path>) {
        let ids = self.friend_list();
        for id in ids {
            if self.friend_connected(id) {
                let _ = self.send_avatar(id, avatar_path);
            }
        }
    }

    pub fn add_friend(&self, address_hex: &str, message: &str) -> Result<u32, String> {
        let addr = hex::decode(address_hex.trim())
            .map_err(|e| format!("bad hex: {e}"))?;
        if addr.len() != TOX_ADDRESS_SIZE {
            return Err(format!(
                "address must be {} bytes, got {}",
                TOX_ADDRESS_SIZE,
                addr.len()
            ));
        }
        let msg = if message.is_empty() {
            "Hi from BTOX!"
        } else {
            message
        };
        unsafe {
            let mut e = TOX_ERR_FRIEND_ADD::OK;
            let id = {
                let h = self.handle.lock().unwrap();
                tox_friend_add(
                    h.0,
                    addr.as_ptr(),
                    msg.as_bytes().as_ptr(),
                    msg.len(),
                    &mut e,
                )
                // h burada drop olur — save() aynı Mutex'i alabilsin diye.
            };
            if e == TOX_ERR_FRIEND_ADD::OK {
                let _ = self.save();
                Ok(id)
            } else {
                Err(format!("friend_add: {:?}", e))
            }
        }
    }

    pub fn send_message(&self, friend_id: u32, message: &str) -> Result<u32, String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let bytes = message.as_bytes();
            let mut e = TOX_ERR_FRIEND_SEND_MESSAGE::OK;
            let mid = tox_friend_send_message(
                h.0,
                friend_id,
                TOX_MESSAGE_TYPE::NORMAL,
                bytes.as_ptr(),
                bytes.len(),
                &mut e,
            );
            if e == TOX_ERR_FRIEND_SEND_MESSAGE::OK {
                Ok(mid)
            } else {
                Err(format!("send_message: {:?}", e))
            }
        }
    }

    pub fn friend_list(&self) -> Vec<u32> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let n = tox_self_get_friend_list_size(h.0);
            let mut v = vec![0u32; n];
            if n > 0 {
                tox_self_get_friend_list(h.0, v.as_mut_ptr());
            }
            v
        }
    }

    pub fn friend_public_key_hex(&self, friend_id: u32) -> Option<String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut buf = [0u8; TOX_PUBLIC_KEY_SIZE];
            let mut err: std::os::raw::c_int = 0;
            if tox_friend_get_public_key(h.0, friend_id, buf.as_mut_ptr(), &mut err) {
                Some(hex::encode_upper(buf))
            } else {
                None
            }
        }
    }

    pub fn friend_connected(&self, friend_id: u32) -> bool {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut err: std::os::raw::c_int = 0;
            tox_friend_get_connection_status(h.0, friend_id, &mut err) != 0
        }
    }

    /// Toxcore'da kayıtlı arkadaş adı (savedata'dan okunur, yeniden başlatmada
    /// kalıcı). Boş döndürürse arkadaş henüz hiç bağlanıp ad göndermemiştir.
    pub fn friend_name(&self, friend_id: u32) -> String {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut err: std::os::raw::c_int = 0;
            let len = tox_friend_get_name_size(h.0, friend_id, &mut err);
            if len == 0 {
                return String::new();
            }
            let mut buf = vec![0u8; len];
            let mut err2: std::os::raw::c_int = 0;
            if tox_friend_get_name(h.0, friend_id, buf.as_mut_ptr(), &mut err2) {
                String::from_utf8_lossy(&buf).to_string()
            } else {
                String::new()
            }
        }
    }

    pub fn self_connection_status(&self) -> i32 {
        unsafe {
            let h = self.handle.lock().unwrap();
            tox_self_get_connection_status(h.0)
        }
    }

    /// Tüm bootstrap düğümlerine yeniden istek gönder (ağ değişimi sonrası).
    pub fn force_rebootstrap(&self) {
        unsafe {
            let h = self.handle.lock().unwrap();
            for (host, port, pk_hex) in BOOTSTRAP_NODES {
                let pk = match hex::decode(pk_hex) {
                    Ok(v) if v.len() == TOX_PUBLIC_KEY_SIZE => v,
                    _ => continue,
                };
                let host_c = match CString::new(*host) {
                    Ok(c) => c,
                    Err(_) => continue,
                };
                let mut e = TOX_ERR_BOOTSTRAP::OK;
                tox_bootstrap(h.0, host_c.as_ptr(), *port, pk.as_ptr(), &mut e);
                let mut e2 = TOX_ERR_BOOTSTRAP::OK;
                tox_add_tcp_relay(h.0, host_c.as_ptr(), *port, pk.as_ptr(), &mut e2);
            }
        }
    }

    /// Profili `.tox` dosyasına kaydet.
    pub fn save(&self) -> Result<(), String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let n = tox_get_savedata_size(h.0);
            let mut buf = vec![0u8; n];
            tox_get_savedata(h.0, buf.as_mut_ptr());
            if let Some(parent) = self.profile_path.parent() {
                let _ = std::fs::create_dir_all(parent);
            }
            std::fs::write(&self.profile_path, &buf).map_err(|e| format!("save: {e}"))
        }
    }

    /// Yeni dosya transferi başlat (gönderici taraf). qTox'ta dosya teklifi olarak görünür.
    pub fn file_send(&self, friend_id: u32, file_size: u64, filename: &str) -> Result<u32, String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut e = TOX_ERR_FILE_SEND::OK;
            let bytes = filename.as_bytes();
            let id = tox_file_send(
                h.0,
                friend_id,
                TOX_FILE_KIND::DATA as u32,
                file_size,
                std::ptr::null(),
                bytes.as_ptr(),
                bytes.len(),
                &mut e,
            );
            if e == TOX_ERR_FILE_SEND::OK {
                Ok(id)
            } else {
                Err(format!("file_send: {:?}", e))
            }
        }
    }

    /// Giden bir dosya transferi için açık dosya kolunu kaydet. Callback bu kolu kullanarak
    /// chunk'ları diskten okur ve doğrudan toxcore'a yollar.
    pub fn register_outgoing_file(
        &self,
        friend_id: u32,
        file_number: u32,
        file: File,
        total_size: u64,
    ) {
        if let Ok(mut s) = self.state.lock() {
            s.outgoing_files.insert(
                (friend_id, file_number),
                OutgoingTransfer { file, total_size, bytes_sent: 0 },
            );
        }
    }

    /// Gelen bir dosya transferi için yazılacak dosyayı kaydet.
    pub fn register_incoming_file(
        &self,
        friend_id: u32,
        file_number: u32,
        file: File,
        total_size: u64,
    ) {
        if let Ok(mut s) = self.state.lock() {
            s.incoming_files.insert(
                (friend_id, file_number),
                IncomingTransfer { file, total_size, bytes_received: 0 },
            );
        }
    }

    /// Bir dosya chunk'ını gönder. `cb_file_chunk_request` tetiklediğinde çağrılır.
    pub fn file_send_chunk(
        &self,
        friend_id: u32,
        file_number: u32,
        position: u64,
        data: &[u8],
    ) -> Result<(), String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut e = TOX_ERR_FILE_SEND_CHUNK::OK;
            let ok = tox_file_send_chunk(
                h.0,
                friend_id,
                file_number,
                position,
                data.as_ptr(),
                data.len(),
                &mut e,
            );
            if ok && e == TOX_ERR_FILE_SEND_CHUNK::OK {
                Ok(())
            } else {
                Err(format!("file_send_chunk: {:?}", e))
            }
        }
    }

    /// Dosya transferi için kontrol komutu (RESUME / PAUSE / CANCEL) gönder.
    pub fn file_control(
        &self,
        friend_id: u32,
        file_number: u32,
        control: TOX_FILE_CONTROL,
    ) -> Result<(), String> {
        unsafe {
            let h = self.handle.lock().unwrap();
            let mut err: std::os::raw::c_int = 0;
            let ok = tox_file_control(h.0, friend_id, file_number, control, &mut err);
            if ok {
                Ok(())
            } else {
                Err(format!("file_control: err={err}"))
            }
        }
    }
}

impl Drop for ToxCore {
    fn drop(&mut self) {
        if let Ok(mut s) = self.stop.lock() {
            *s = true;
        }
        if let Some(t) = self.iter_thread.take() {
            let _ = t.join();
        }
        unsafe {
            if let Ok(h) = self.handle.lock() {
                if !h.0.is_null() {
                    tox_kill(h.0);
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
//  İterasyon Döngüsü
// ---------------------------------------------------------------------------

fn run_iterate(
    handle: Arc<Mutex<ToxPtr>>,
    state: Arc<Mutex<SharedState>>,
    stop: Arc<Mutex<bool>>,
) {
    let start = std::time::Instant::now();
    let mut last_rebootstrap = std::time::Instant::now();
    let mut last_status: i32 = -1;

    loop {
        if *stop.lock().unwrap() {
            break;
        }

        // Önce bekleyen friend kabul isteklerini işle
        let pendings: Vec<[u8; TOX_PUBLIC_KEY_SIZE]> = {
            let mut s = state.lock().unwrap();
            s.pending_accept.drain(..).collect()
        };
        for pk in pendings {
            unsafe {
                let h = handle.lock().unwrap();
                let mut e = TOX_ERR_FRIEND_ADD::OK;
                let id = tox_friend_add_norequest(h.0, pk.as_ptr(), &mut e);
                if e == TOX_ERR_FRIEND_ADD::OK {
                    let mut s = state.lock().unwrap();
                    s.push(ToxEvent::FriendAdded {
                        friend_id: id,
                        public_key_hex: hex::encode_upper(pk),
                    });
                }
            }
        }

        // Ağ değişimi takibi: Connection NONE ise her 10 saniyede bir tüm
        // bootstrap düğümlerine yeniden istek gönder. Bu sayede WiFi -> Ethernet
        // veya WiFi -> Mobil veri geçişlerinde DHT bağlantısı hızla yenilenir.
        let status = unsafe {
            let h = handle.lock().unwrap();
            tox_self_get_connection_status(h.0)
        };
        if status != last_status {
            log::info!("Tox bağlantı durumu değişti: {} -> {}", last_status, status);
            last_status = status;
        }
        let need_retry = status == 0
            && (last_rebootstrap.elapsed() >= Duration::from_secs(10)
                || start.elapsed() < Duration::from_secs(2));
        if need_retry {
            unsafe {
                let h = handle.lock().unwrap();
                for (host, port, pk_hex) in BOOTSTRAP_NODES {
                    let pk = match hex::decode(pk_hex) {
                        Ok(v) if v.len() == TOX_PUBLIC_KEY_SIZE => v,
                        _ => continue,
                    };
                    let host_c = match CString::new(*host) {
                        Ok(c) => c,
                        Err(_) => continue,
                    };
                    let mut e = TOX_ERR_BOOTSTRAP::OK;
                    tox_bootstrap(h.0, host_c.as_ptr(), *port, pk.as_ptr(), &mut e);
                    let mut e2 = TOX_ERR_BOOTSTRAP::OK;
                    tox_add_tcp_relay(h.0, host_c.as_ptr(), *port, pk.as_ptr(), &mut e2);
                }
            }
            last_rebootstrap = std::time::Instant::now();
        }

        let interval_ms = unsafe {
            let h = handle.lock().unwrap();
            // user_data taşıyıcısı olarak `state` Arc'ını ham pointer ile veriyoruz.
            let raw = Arc::into_raw(state.clone()) as *mut c_void;
            tox_iterate(h.0, raw);
            // Aldığımız Arc'ı geri al ki refcount bozulmasın.
            let _ = Arc::from_raw(raw as *const Mutex<SharedState>);
            tox_iteration_interval(h.0)
        };

        thread::sleep(Duration::from_millis(interval_ms.max(20) as u64));
    }
}

// ---------------------------------------------------------------------------
//  C Callback'leri
// ---------------------------------------------------------------------------

unsafe fn user_data_state(ud: *mut c_void) -> Option<Arc<Mutex<SharedState>>> {
    if ud.is_null() {
        return None;
    }
    // run_iterate her döngüde Arc'ı clone edip ham pointer veriyor; biz burada
    // Arc'ı geçici olarak yeniden inşa edip clone alıyoruz, böylece refcount korunur.
    let arc_ref = &*(ud as *const Mutex<SharedState>);
    // Wrap the &Mutex back into an Arc by cloning via a transmute-free path:
    // unfortunately we cannot recover the original Arc safely without consuming ud,
    // so we leak a reference and rely on caller to manage lifetime.
    // Bunun yerine Arc::increment_strong_count + Arc::from_raw kullanırız.
    let arc_ptr = ud as *const Mutex<SharedState>;
    Arc::increment_strong_count(arc_ptr);
    let arc = Arc::from_raw(arc_ptr);
    let _ = arc_ref; // suppress warning
    Some(arc)
}

unsafe extern "C" fn cb_self_connection_status(
    _tox: *mut Tox,
    status: std::os::raw::c_int,
    user_data: *mut c_void,
) {
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::SelfConnectionStatus(status != 0));
        }
    }
}

unsafe extern "C" fn cb_friend_request(
    _tox: *mut Tox,
    public_key: *const u8,
    message: *const u8,
    length: usize,
    user_data: *mut c_void,
) {
    if public_key.is_null() {
        return;
    }
    let mut pk = [0u8; TOX_PUBLIC_KEY_SIZE];
    std::ptr::copy_nonoverlapping(public_key, pk.as_mut_ptr(), TOX_PUBLIC_KEY_SIZE);
    let msg = if !message.is_null() && length > 0 {
        let slice = std::slice::from_raw_parts(message, length);
        String::from_utf8_lossy(slice).into_owned()
    } else {
        String::new()
    };
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FriendRequest {
                public_key_hex: hex::encode_upper(pk),
                message: msg,
            });
            // Otomatik kabul: pending kuyruğuna at
            s.pending_accept.push_back(pk);
        }
    }
}

unsafe extern "C" fn cb_friend_message(
    _tox: *mut Tox,
    friend_number: u32,
    _ty: std::os::raw::c_int,
    message: *const u8,
    length: usize,
    user_data: *mut c_void,
) {
    let msg = if !message.is_null() && length > 0 {
        let slice = std::slice::from_raw_parts(message, length);
        String::from_utf8_lossy(slice).into_owned()
    } else {
        String::new()
    };
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FriendMessage {
                friend_id: friend_number,
                message: msg,
            });
        }
    }
}

unsafe extern "C" fn cb_friend_connection_status(
    _tox: *mut Tox,
    friend_number: u32,
    status: std::os::raw::c_int,
    user_data: *mut c_void,
) {
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FriendConnectionStatus {
                friend_id: friend_number,
                connected: status != 0,
            });
        }
    }
}

unsafe extern "C" fn cb_friend_name(
    _tox: *mut Tox,
    friend_number: u32,
    name: *const u8,
    length: usize,
    user_data: *mut c_void,
) {
    let n = if !name.is_null() && length > 0 {
        let slice = std::slice::from_raw_parts(name, length);
        String::from_utf8_lossy(slice).into_owned()
    } else {
        String::new()
    };
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FriendName {
                friend_id: friend_number,
                name: n,
            });
        }
    }
}

unsafe extern "C" fn cb_friend_status(
    _tox: *mut Tox,
    friend_number: u32,
    status: std::os::raw::c_int,
    user_data: *mut c_void,
) {
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FriendStatus {
                friend_id: friend_number,
                status: status as i32,
            });
        }
    }
}

unsafe extern "C" fn cb_friend_status_message(
    _tox: *mut Tox,
    friend_number: u32,
    message: *const u8,
    length: usize,
    user_data: *mut c_void,
) {
    let m = if !message.is_null() && length > 0 {
        let slice = std::slice::from_raw_parts(message, length);
        String::from_utf8_lossy(slice).into_owned()
    } else {
        String::new()
    };
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FriendStatusMessage {
                friend_id: friend_number,
                message: m,
            });
        }
    }
}

unsafe fn install_callbacks(tox: *mut Tox, _state: &Arc<Mutex<SharedState>>) {
    tox_callback_self_connection_status(tox, Some(cb_self_connection_status));
    tox_callback_friend_request(tox, Some(cb_friend_request));
    tox_callback_friend_message(tox, Some(cb_friend_message));
    tox_callback_friend_connection_status(tox, Some(cb_friend_connection_status));
    tox_callback_friend_name(tox, Some(cb_friend_name));
    tox_callback_friend_status(tox, Some(cb_friend_status));
    tox_callback_friend_status_message(tox, Some(cb_friend_status_message));
    tox_callback_file_recv(tox, Some(cb_file_recv));
    tox_callback_file_recv_chunk(tox, Some(cb_file_recv_chunk));
    tox_callback_file_chunk_request(tox, Some(cb_file_chunk_request));
}

unsafe extern "C" fn cb_file_recv(
    tox: *mut Tox,
    friend_number: u32,
    file_number: u32,
    kind: u32,
    file_size: u64,
    filename: *const u8,
    filename_length: usize,
    user_data: *mut c_void,
) {
    // Avatar (TOX_FILE_KIND::AVATAR == 1) → otomatik kabul, dosya teklifi olarak gösterme.
    if kind == TOX_FILE_KIND::AVATAR as u32 {
        // Arkadaşın public-key'ini al — avatar dosya adı için kullanılacak.
        let mut pk = [0u8; TOX_PUBLIC_KEY_SIZE];
        let mut perr: std::os::raw::c_int = 0;
        let pk_ok = tox_friend_get_public_key(tox, friend_number, pk.as_mut_ptr(), &mut perr);
        let pk_hex = if pk_ok { hex::encode_upper(pk) } else { format!("friend_{friend_number}") };

        if let Some(state) = user_data_state(user_data) {
            if let Ok(mut s) = state.lock() {
                let dir = s
                    .avatars_dir
                    .clone()
                    .unwrap_or_else(|| std::env::temp_dir().join("btox-avatars"));
                let _ = std::fs::create_dir_all(&dir);
                let target = dir.join(format!("{pk_hex}.png"));

                if file_size == 0 {
                    // qTox sözleşmesi: 0-byte = avatar yok / kaldırıldı
                    let _ = std::fs::remove_file(&target);
                    s.push(ToxEvent::FriendAvatar {
                        friend_id: friend_number,
                        path: String::new(),
                    });
                    // Yine de kontrol mesajı gönder
                    let mut e: std::os::raw::c_int = 0;
                    let _ = tox_file_control(tox, friend_number, file_number, TOX_FILE_CONTROL::CANCEL, &mut e);
                    return;
                }

                // Geçici hedef dosyaya yaz; tamamlanınca olayı yayınlayacağız.
                let tmp = dir.join(format!("{pk_hex}.png.part"));
                if let Ok(f) = std::fs::OpenOptions::new()
                    .write(true)
                    .create(true)
                    .truncate(true)
                    .open(&tmp)
                {
                    s.incoming_avatars.insert(
                        (friend_number, file_number),
                        IncomingAvatar {
                            file: f,
                            total_size: file_size,
                            bytes_received: 0,
                            target_path: target,
                            friend_pk_hex: pk_hex,
                        },
                    );
                    // RESUME → toxcore chunk'ları gönderecek
                    let mut e: std::os::raw::c_int = 0;
                    let _ = tox_file_control(tox, friend_number, file_number, TOX_FILE_CONTROL::RESUME, &mut e);
                }
            }
        }
        let _ = filename;
        let _ = filename_length;
        return;
    }

    let name = if !filename.is_null() && filename_length > 0 {
        let slice = std::slice::from_raw_parts(filename, filename_length);
        String::from_utf8_lossy(slice).into_owned()
    } else {
        String::new()
    };
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            s.push(ToxEvent::FileRecvOffer {
                friend_id: friend_number,
                file_number,
                kind,
                file_size,
                filename: name,
            });
        }
    }
}

unsafe extern "C" fn cb_file_recv_chunk(
    _tox: *mut Tox,
    friend_number: u32,
    file_number: u32,
    position: u64,
    data: *const u8,
    length: usize,
    user_data: *mut c_void,
) {
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            let key = (friend_number, file_number);
            // Avatar chunk mı?
            if s.incoming_avatars.contains_key(&key) {
                if length == 0 {
                    // EOF — geçici dosyayı taşı, olay yayınla
                    if let Some(mut t) = s.incoming_avatars.remove(&key) {
                        let _ = t.file.flush();
                        drop(t.file);
                        let tmp = t.target_path.with_extension("png.part");
                        let _ = std::fs::rename(&tmp, &t.target_path);
                        s.push(ToxEvent::FriendAvatar {
                            friend_id: friend_number,
                            path: t.target_path.to_string_lossy().into_owned(),
                        });
                        let _ = t.friend_pk_hex; // suppress unused
                    }
                    return;
                }
                if let Some(t) = s.incoming_avatars.get_mut(&key) {
                    if !data.is_null() {
                        let slice = std::slice::from_raw_parts(data, length);
                        if t.file.seek(SeekFrom::Start(position)).is_ok() {
                            let _ = t.file.write_all(slice);
                            t.bytes_received = t.bytes_received.saturating_add(length as u64);
                        }
                    }
                    // Tamamlandıysa hemen finalize et (toxcore EOF göndermeyebilir — qTox 0-byte EOF gönderir)
                    if t.bytes_received >= t.total_size {
                        if let Some(mut tt) = s.incoming_avatars.remove(&key) {
                            let _ = tt.file.flush();
                            drop(tt.file);
                            let tmp = tt.target_path.with_extension("png.part");
                            let _ = std::fs::rename(&tmp, &tt.target_path);
                            s.push(ToxEvent::FriendAvatar {
                                friend_id: friend_number,
                                path: tt.target_path.to_string_lossy().into_owned(),
                            });
                        }
                    }
                }
                return;
            }
            // Boş chunk → EOF: dosyayı kapat ve UI'ya bildir.
            if length == 0 {
                if let Some(mut t) = s.incoming_files.remove(&key) {
                    let _ = t.file.flush();
                    drop(t);
                }
                s.push(ToxEvent::FileRecvChunk {
                    friend_id: friend_number,
                    file_number,
                    position,
                    data: Vec::new(),
                });
                return;
            }
            // Diske yaz
            if let Some(t) = s.incoming_files.get_mut(&key) {
                if !data.is_null() {
                    let slice = std::slice::from_raw_parts(data, length);
                    if t.file.seek(SeekFrom::Start(position)).is_ok() {
                        let _ = t.file.write_all(slice);
                        t.bytes_received = t.bytes_received.saturating_add(length as u64);
                    }
                }
                // UI'ya periyodik ilerleme bildirimi: her ~256KB'da bir, veya tamamlandığında
                let total = t.total_size;
                let received = t.bytes_received;
                let should_notify = received >= total
                    || (received % (256 * 1024) < length as u64);
                if should_notify {
                    s.push(ToxEvent::FileRecvChunk {
                        friend_id: friend_number,
                        file_number,
                        position: received,
                        // payload yok, sadece progress sinyali
                        data: Vec::new(),
                    });
                }
            }
        }
    }
}

unsafe extern "C" fn cb_file_chunk_request(
    tox: *mut Tox,
    friend_number: u32,
    file_number: u32,
    position: u64,
    length: usize,
    user_data: *mut c_void,
) {
    if let Some(state) = user_data_state(user_data) {
        if let Ok(mut s) = state.lock() {
            let key = (friend_number, file_number);
            // Avatar gönderim mi?
            if s.outgoing_avatars.contains_key(&key) {
                if length == 0 {
                    s.outgoing_avatars.remove(&key);
                    return;
                }
                if let Some(t) = s.outgoing_avatars.get_mut(&key) {
                    let mut buf = vec![0u8; length];
                    let n = if t.file.seek(SeekFrom::Start(position)).is_ok() {
                        t.file.read(&mut buf).unwrap_or(0)
                    } else {
                        0
                    };
                    buf.truncate(n);
                    let mut e = TOX_ERR_FILE_SEND_CHUNK::OK;
                    let _ = tox_file_send_chunk(
                        tox, friend_number, file_number, position,
                        buf.as_ptr(), buf.len(), &mut e,
                    );
                    t.bytes_sent = t.bytes_sent.saturating_add(n as u64);
                }
                return;
            }
            // length=0 → EOF: gönderim tamam, dosyayı kapat ve UI'ya bildir.
            if length == 0 {
                s.outgoing_files.remove(&key);
                s.push(ToxEvent::FileChunkRequest {
                    friend_id: friend_number,
                    file_number,
                    position,
                    length: 0,
                });
                return;
            }
            // Diskten oku ve doğrudan gönder
            if let Some(t) = s.outgoing_files.get_mut(&key) {
                let mut buf = vec![0u8; length];
                let n = if t.file.seek(SeekFrom::Start(position)).is_ok() {
                    t.file.read(&mut buf).unwrap_or(0)
                } else {
                    0
                };
                buf.truncate(n);
                let mut e = TOX_ERR_FILE_SEND_CHUNK::OK;
                let ok = tox_file_send_chunk(
                    tox,
                    friend_number,
                    file_number,
                    position,
                    buf.as_ptr(),
                    buf.len(),
                    &mut e,
                );
                if ok && e == TOX_ERR_FILE_SEND_CHUNK::OK {
                    t.bytes_sent = t.bytes_sent.saturating_add(n as u64);
                    let total = t.total_size;
                    let sent = t.bytes_sent;
                    let should_notify = sent >= total || (sent % (256 * 1024) < n as u64);
                    if should_notify {
                        s.push(ToxEvent::FileChunkRequest {
                            friend_id: friend_number,
                            file_number,
                            position: sent,
                            length: 1, // progress signal
                        });
                    }
                }
                // hata durumunda: toxcore tekrar isteyecek, sessizce devam.
            }
        }
    }
}

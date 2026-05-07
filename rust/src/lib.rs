//! BTOX Rust çekirdeği — flutter_rust_bridge v2 üzerinden Flutter'a köprülenir.
//!
//! Açık API `crate::api` modülündedir.

use std::sync::{Mutex, OnceLock};

use flutter_rust_bridge::frb;

pub mod api;
pub mod tox_id;
pub mod tox_sys;
pub mod toxcore;
pub mod friends;
pub mod p2p;
pub mod messaging;
pub mod voice;
pub mod file_transfer;

mod frb_generated;

use crate::file_transfer::FileTransferManager;
use crate::friends::FriendManager;
use crate::messaging::MessageManager;
use crate::p2p::P2pLayer;
use crate::tox_id::ToxIdentity;
use crate::voice::VoiceManager;

// Geriye uyumluluk: alt modüller bu tipleri `crate::*` üzerinden alıyor.
pub use crate::api::{ChatMessage, FileTransferInfo, Friend};

// ============================================================================
//  Global Çekirdek Durumu
// ============================================================================

static CORE: OnceLock<Mutex<BtoxCore>> = OnceLock::new();

#[frb(ignore)]
pub(crate) struct BtoxCore {
    pub(crate) identity: Option<ToxIdentity>,
    pub(crate) friends: FriendManager,
    #[allow(dead_code)]
    pub(crate) p2p: P2pLayer,
    pub(crate) messages: MessageManager,
    pub(crate) voice: VoiceManager,
    pub(crate) files: FileTransferManager,
    pub(crate) tox: Option<crate::toxcore::ToxCore>,
    pub(crate) profile_dir: Option<std::path::PathBuf>,
    /// Kullanıcının görebileceği indirme klasörü. Ayarlanmazsa profile_dir/downloads kullanılır.
    pub(crate) downloads_dir: Option<std::path::PathBuf>,
    /// Kullanıcının kendi avatar dosyasının diskteki yolu (genellikle <profile_dir>/avatar.png).
    pub(crate) self_avatar_path: Option<std::path::PathBuf>,
    /// Arka plan bildirimi için biriken olaylar; Dart `drain_notifications()`
    /// ile boşaltır ve `flutter_local_notifications` aracılığıyla gösterir.
    pub(crate) pending_notifications: Vec<crate::api::NotifyItem>,
}

impl BtoxCore {
    fn new() -> Self {
        Self {
            identity: None,
            friends: FriendManager::new(),
            p2p: P2pLayer::new(),
            messages: MessageManager::new(),
            voice: VoiceManager::new(),
            files: FileTransferManager::new(),
            tox: None,
            profile_dir: None,
            downloads_dir: None,
            self_avatar_path: None,
            pending_notifications: Vec::new(),
        }
    }
}

pub(crate) fn core() -> &'static Mutex<BtoxCore> {
    CORE.get_or_init(|| Mutex::new(BtoxCore::new()))
}

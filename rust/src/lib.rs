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
        }
    }
}

pub(crate) fn core() -> &'static Mutex<BtoxCore> {
    CORE.get_or_init(|| Mutex::new(BtoxCore::new()))
}

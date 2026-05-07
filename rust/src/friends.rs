//! Arkadaş listesi ve arkadaşlık istekleri.

use anyhow::Result;
use std::collections::HashMap;

use crate::tox_id::validate_tox_id;
use crate::Friend;

#[flutter_rust_bridge::frb(ignore)]
pub struct FriendManager {
    next_id: u32,
    friends: HashMap<u32, Friend>,
    pending_requests: HashMap<u32, PendingRequest>,
}

struct PendingRequest {
    tox_id: String,
    #[allow(dead_code)]
    message: String,
}

impl FriendManager {
    pub fn new() -> Self {
        Self {
            next_id: 1,
            friends: HashMap::new(),
            pending_requests: HashMap::new(),
        }
    }

    /// Tox ID ile arkadaşlık isteği gönder.
    pub fn send_request(&mut self, tox_id: &str, message: &str) -> Result<u32> {
        validate_tox_id(tox_id)?;
        let id = self.next_id;
        self.next_id += 1;
        // TODO: gerçek Tox protokolü çağrısı (tox_friend_add).
        self.pending_requests.insert(
            id,
            PendingRequest {
                tox_id: tox_id.to_string(),
                message: message.to_string(),
            },
        );
        log::info!("Arkadaşlık isteği gönderildi #{} → {}", id, &tox_id[..16]);
        Ok(id)
    }

    /// Bekleyen isteği kabul et ve arkadaş olarak ekle.
    pub fn accept(&mut self, request_id: u32) -> Result<u32> {
        let req = self
            .pending_requests
            .remove(&request_id)
            .ok_or_else(|| anyhow::anyhow!("İstek bulunamadı: {}", request_id))?;
        let id = self.next_id;
        self.next_id += 1;
        self.friends.insert(
            id,
            Friend {
                id,
                tox_id: req.tox_id,
                name: format!("Friend #{}", id),
                status: "offline".into(),
                user_status: 0,
                status_message: String::new(),
                avatar_path: String::new(),
            },
        );
        Ok(id)
    }

    pub fn list(&self) -> Vec<Friend> {
        self.friends.values().cloned().collect()
    }

    /// Toxcore tarafından eklenen/güncellenen friend'i cache'e yaz.
    pub fn upsert(&mut self, id: u32, tox_id: String, name: String, status: String) {
        self.friends
            .entry(id)
            .and_modify(|f| {
                if !tox_id.is_empty() {
                    f.tox_id = tox_id.clone();
                }
                if !name.is_empty() {
                    f.name = name.clone();
                }
                f.status = status.clone();
            })
            .or_insert(Friend {
                id,
                tox_id,
                name,
                status,
                user_status: 0,
                status_message: String::new(),
                avatar_path: String::new(),
            });
    }

    pub fn set_name(&mut self, id: u32, name: String) {
        if let Some(f) = self.friends.get_mut(&id) {
            f.name = name;
        }
    }

    pub fn set_status(&mut self, id: u32, status: String) {
        if let Some(f) = self.friends.get_mut(&id) {
            f.status = status;
        }
    }

    pub fn set_user_status(&mut self, id: u32, user_status: i32) {
        if let Some(f) = self.friends.get_mut(&id) {
            f.user_status = user_status;
        }
    }

    pub fn set_status_message(&mut self, id: u32, msg: String) {
        if let Some(f) = self.friends.get_mut(&id) {
            f.status_message = msg;
        }
    }

    pub fn set_avatar_path(&mut self, id: u32, path: String) {
        if let Some(f) = self.friends.get_mut(&id) {
            f.avatar_path = path;
        }
    }

    pub fn get(&self, id: u32) -> Option<Friend> {
        self.friends.get(&id).cloned()
    }
}

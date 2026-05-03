//! Metin mesajlaşma yöneticisi.

use anyhow::Result;
use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::ChatMessage;

#[flutter_rust_bridge::frb(ignore)]
pub struct MessageManager {
    history: HashMap<u32, Vec<ChatMessage>>,
}

impl MessageManager {
    pub fn new() -> Self {
        Self {
            history: HashMap::new(),
        }
    }

    pub fn send_text(&mut self, friend_id: u32, text: &str) -> Result<()> {
        // TODO: tox_friend_send_message ile P2P üzerinden gönder.
        let msg = ChatMessage {
            friend_id,
            text: text.to_string(),
            timestamp: now_ms(),
            outgoing: true,
        };
        self.history.entry(friend_id).or_default().push(msg);
        log::info!("→ {}: {} bayt", friend_id, text.len());
        Ok(())
    }

    pub fn record_incoming(&mut self, friend_id: u32, text: &str) {
        let msg = ChatMessage {
            friend_id,
            text: text.to_string(),
            timestamp: now_ms(),
            outgoing: false,
        };
        self.history.entry(friend_id).or_default().push(msg);
    }

    pub fn history(&self, friend_id: u32) -> Vec<ChatMessage> {
        self.history.get(&friend_id).cloned().unwrap_or_default()
    }
}

fn now_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

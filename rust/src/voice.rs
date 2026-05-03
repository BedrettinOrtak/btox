//! Push-to-talk ses yöneticisi.
//!
//! Ses akışı Tox'un `toxav` modülü üzerinden gönderilir.
//! Bas-bırak modunda kayıt yalnızca buton basılıyken gerçekleşir.

use anyhow::Result;
use std::collections::HashMap;

#[flutter_rust_bridge::frb(ignore)]
pub struct VoiceManager {
    next_session: u32,
    sessions: HashMap<u32, PttSession>,
}

struct PttSession {
    friend_id: u32,
    started_at: i64,
    bytes_sent: u64,
}

impl VoiceManager {
    pub fn new() -> Self {
        Self {
            next_session: 1,
            sessions: HashMap::new(),
        }
    }

    pub fn start_session(&mut self, friend_id: u32) -> Result<u32> {
        let id = self.next_session;
        self.next_session += 1;
        self.sessions.insert(
            id,
            PttSession {
                friend_id,
                started_at: now_ms(),
                bytes_sent: 0,
            },
        );
        log::info!("PTT oturumu başladı #{} (arkadaş {})", id, friend_id);
        Ok(id)
    }

    pub fn end_session(&mut self, session_id: u32) -> Result<()> {
        if let Some(s) = self.sessions.remove(&session_id) {
            let dur = now_ms() - s.started_at;
            log::info!("PTT oturumu bitti #{} ({} bayt, {} ms)", session_id, s.bytes_sent, dur);
        }
        Ok(())
    }

    /// 16-bit PCM mono 48kHz örneklerden oluşan paketi gönder.
    /// Gerçek implementasyonda Opus ile sıkıştırılıp `toxav_audio_send_frame` ile yollanır.
    pub fn send_chunk(&mut self, friend_id: u32, pcm_data: &[u8]) -> Result<()> {
        // TODO: Opus encode + toxav_audio_send_frame.
        if let Some(session) = self.sessions.values_mut().find(|s| s.friend_id == friend_id) {
            session.bytes_sent += pcm_data.len() as u64;
        }
        Ok(())
    }
}

fn now_ms() -> i64 {
    use std::time::{SystemTime, UNIX_EPOCH};
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

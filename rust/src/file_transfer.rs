//! Chunk tabanlı dosya transfer yöneticisi (gerçek toxcore üzerinden).
//!
//! Tasarım:
//! - Gönderici: `start_send` çağrıldığında `tox.file_send` ile karşı tarafa
//!   teklif gider, dosya yolu saklanır. Toxcore `FileChunkRequest` callback'i
//!   ile bayt aralığı istediğinde `read_chunk` ile okuyup `tox.file_send_chunk`
//!   ile yollarız. EOF (length=0) geldiğinde transfer "done" olur.
//! - Alıcı: `accept_offer` çağrıldığında indirilecek dosya açılır ve
//!   `FileRecvChunk` olaylarında `write_chunk` ile yazılır. position+len
//!   total_size'a ulaşınca veya boş chunk gelince "done" olur.

use anyhow::{Context, Result};
use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::PathBuf;
use std::sync::Mutex;

use crate::FileTransferInfo;

#[derive(Copy, Clone, Eq, PartialEq, Debug)]
enum Direction {
    Outgoing,
    Incoming,
}

struct Transfer {
    info: FileTransferInfo,
    local_path: PathBuf,
    file_number: u32,
    direction: Direction,
    /// Gönderici tarafta okunan, alıcı tarafta yazılan dosya kolu.
    handle: Mutex<Option<File>>,
}

#[flutter_rust_bridge::frb(ignore)]
pub struct FileTransferManager {
    next_id: u64,
    transfers: HashMap<u64, Transfer>,
    /// (friend_id, file_number) → transfer_id
    by_tox_key: HashMap<(u32, u32), u64>,
}

impl FileTransferManager {
    pub fn new() -> Self {
        Self {
            next_id: 1,
            transfers: HashMap::new(),
            by_tox_key: HashMap::new(),
        }
    }

    pub fn start_send(
        &mut self,
        tox: &crate::toxcore::ToxCore,
        friend_id: u32,
        file_path: &str,
        chunk_size: u32,
    ) -> Result<FileTransferInfo> {
        let path = PathBuf::from(file_path);
        let metadata = std::fs::metadata(&path)
            .with_context(|| format!("Dosya açılamadı: {}", file_path))?;
        let total_size = metadata.len();

        let file_name = path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("unknown")
            .to_string();

        let file_number = tox
            .file_send(friend_id, total_size, &file_name)
            .map_err(|e| anyhow::anyhow!("toxcore file_send: {e}"))?;

        let handle = File::open(&path)
            .with_context(|| format!("Dosya açılamadı: {}", file_path))?;

        // Dosya kolunu ToxCore'a aktar; chunk gönderimi callback içinden yapılacak.
        tox.register_outgoing_file(friend_id, file_number, handle, total_size);

        let id = self.next_id;
        self.next_id += 1;

        let info = FileTransferInfo {
            transfer_id: id,
            friend_id,
            file_name: file_name.clone(),
            total_size,
            bytes_transferred: 0,
            chunk_size,
            state: "active".into(),
        };

        log::info!(
            "Dosya gönderim #{} (friend={}, fnum={}, size={}, chunk={})",
            id, friend_id, file_number, total_size, chunk_size
        );

        self.transfers.insert(
            id,
            Transfer {
                info: info.clone(),
                local_path: path,
                file_number,
                direction: Direction::Outgoing,
                handle: Mutex::new(None),
            },
        );
        self.by_tox_key.insert((friend_id, file_number), id);

        Ok(info)
    }

    pub fn accept_offer(
        &mut self,
        tox: &crate::toxcore::ToxCore,
        friend_id: u32,
        file_number: u32,
        file_size: u64,
        filename: &str,
        downloads_dir: &std::path::Path,
    ) -> Result<FileTransferInfo> {
        std::fs::create_dir_all(downloads_dir).ok();

        let safe = filename
            .chars()
            .filter(|c| c.is_alphanumeric() || *c == '.' || *c == '_' || *c == '-')
            .collect::<String>();
        let safe = if safe.is_empty() { "incoming.bin".into() } else { safe };
        let mut target = downloads_dir.join(&safe);
        let mut counter = 1u32;
        while target.exists() {
            target = downloads_dir.join(format!("{counter}_{safe}"));
            counter += 1;
        }
        // UI'a/Dart'a diskteki GERÇEK dosya adını döndür (çakışma varsa "1_foo.bin").
        // Aksi halde Dart, dosyayı orijinal adla arar ve bulamaz → MediaStore'a
        // publish başarısız olur.
        let on_disk_name = target
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(&safe)
            .to_string();

        let f = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .open(&target)
            .with_context(|| format!("İndirme açılamadı: {}", target.display()))?;

        // Dosya kolunu ToxCore'a aktar; gelen chunk'lar callback içinden yazılacak.
        tox.register_incoming_file(friend_id, file_number, f, file_size);

        let id = self.next_id;
        self.next_id += 1;

        let info = FileTransferInfo {
            transfer_id: id,
            friend_id,
            file_name: on_disk_name.clone(),
            total_size: file_size,
            bytes_transferred: 0,
            chunk_size: 0,
            state: "active".into(),
        };

        log::info!(
            "Dosya alımı #{} (friend={}, fnum={}, size={}) → {}",
            id, friend_id, file_number, file_size, target.display()
        );

        self.transfers.insert(
            id,
            Transfer {
                info: info.clone(),
                local_path: target,
                file_number,
                direction: Direction::Incoming,
                handle: Mutex::new(None),
            },
        );
        self.by_tox_key.insert((friend_id, file_number), id);

        Ok(info)
    }

    pub fn read_chunk(
        &self,
        friend_id: u32,
        file_number: u32,
        position: u64,
        length: usize,
    ) -> Option<Vec<u8>> {
        let id = *self.by_tox_key.get(&(friend_id, file_number))?;
        let t = self.transfers.get(&id)?;
        if t.direction != Direction::Outgoing {
            return None;
        }
        let mut guard = t.handle.lock().ok()?;
        let file = guard.as_mut()?;
        if file.seek(SeekFrom::Start(position)).is_err() {
            return None;
        }
        let mut buf = vec![0u8; length];
        match file.read(&mut buf) {
            Ok(n) => {
                buf.truncate(n);
                Some(buf)
            }
            Err(_) => None,
        }
    }

    pub fn advance_progress(
        &mut self,
        friend_id: u32,
        file_number: u32,
        delta_bytes: u64,
    ) {
        if let Some(id) = self.by_tox_key.get(&(friend_id, file_number)).copied() {
            if let Some(t) = self.transfers.get_mut(&id) {
                t.info.bytes_transferred =
                    t.info.bytes_transferred.saturating_add(delta_bytes);
                if t.info.total_size > 0 && t.info.bytes_transferred >= t.info.total_size {
                    t.info.state = "done".into();
                    *t.handle.lock().unwrap() = None;
                }
            }
        }
    }

    /// Toplam transfer edilen bayt sayısını mutlak değer olarak ayarla
    /// (callback içinden gelen progress sinyalleri kullanır).
    pub fn set_progress(&mut self, friend_id: u32, file_number: u32, bytes: u64) {
        if let Some(id) = self.by_tox_key.get(&(friend_id, file_number)).copied() {
            if let Some(t) = self.transfers.get_mut(&id) {
                t.info.bytes_transferred = bytes.min(t.info.total_size.max(bytes));
                if t.info.total_size > 0 && t.info.bytes_transferred >= t.info.total_size {
                    t.info.state = "done".into();
                }
            }
        }
    }

    pub fn is_complete(&self, friend_id: u32, file_number: u32) -> bool {
        if let Some(id) = self.by_tox_key.get(&(friend_id, file_number)).copied() {
            if let Some(t) = self.transfers.get(&id) {
                return t.info.total_size > 0 && t.info.bytes_transferred >= t.info.total_size;
            }
        }
        false
    }

    pub fn finalize(&mut self, friend_id: u32, file_number: u32, succeeded: bool) {
        if let Some(id) = self.by_tox_key.get(&(friend_id, file_number)).copied() {
            if let Some(t) = self.transfers.get_mut(&id) {
                t.info.state = if succeeded {
                    "done".into()
                } else {
                    "cancelled".into()
                };
                *t.handle.lock().unwrap() = None;
            }
        }
    }

    pub fn write_chunk(
        &mut self,
        friend_id: u32,
        file_number: u32,
        position: u64,
        data: &[u8],
    ) -> Result<()> {
        let id = match self.by_tox_key.get(&(friend_id, file_number)).copied() {
            Some(i) => i,
            None => return Ok(()),
        };
        let Some(t) = self.transfers.get_mut(&id) else {
            return Ok(());
        };
        if t.direction != Direction::Incoming {
            return Ok(());
        }
        if data.is_empty() {
            t.info.state = "done".into();
            *t.handle.lock().unwrap() = None;
            return Ok(());
        }
        {
            let mut guard = t.handle.lock().unwrap();
            if let Some(f) = guard.as_mut() {
                f.seek(SeekFrom::Start(position))?;
                f.write_all(data)?;
            }
        }
        t.info.bytes_transferred =
            t.info.bytes_transferred.saturating_add(data.len() as u64);
        if t.info.total_size > 0 && t.info.bytes_transferred >= t.info.total_size {
            t.info.state = "done".into();
            *t.handle.lock().unwrap() = None;
        }
        Ok(())
    }

    pub fn pause(&mut self, transfer_id: u64) -> Result<()> {
        if let Some(t) = self.transfers.get_mut(&transfer_id) {
            t.info.state = "paused".into();
        }
        Ok(())
    }

    pub fn resume(&mut self, transfer_id: u64) -> Result<()> {
        if let Some(t) = self.transfers.get_mut(&transfer_id) {
            t.info.state = "active".into();
        }
        Ok(())
    }

    pub fn cancel(&mut self, transfer_id: u64) -> Result<()> {
        if let Some(t) = self.transfers.remove(&transfer_id) {
            self.by_tox_key
                .remove(&(t.info.friend_id, t.file_number));
        }
        Ok(())
    }

    pub fn list(&self) -> Vec<FileTransferInfo> {
        self.transfers.values().map(|t| t.info.clone()).collect()
    }
}

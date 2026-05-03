//! Chunk tabanlı dosya transfer yöneticisi.
//!
//! Tasarım hedefi: 10 GB ve üzeri dosyaları küçük (varsayılan 1 MiB) parçalara
//! bölerek bellek kullanımı düşük şekilde aktarmak. Her chunk için
//! offset takibi yapılır, böylece duraklat/devam et ve yeniden bağlanma
//! sonrası sürdürme mümkündür.

use anyhow::{Context, Result};
use std::collections::HashMap;
use std::path::PathBuf;

use crate::FileTransferInfo;

#[flutter_rust_bridge::frb(ignore)]
pub struct FileTransferManager {
    next_id: u64,
    transfers: HashMap<u64, Transfer>,
}

struct Transfer {
    info: FileTransferInfo,
    #[allow(dead_code)]
    local_path: PathBuf,
}

impl FileTransferManager {
    pub fn new() -> Self {
        Self {
            next_id: 1,
            transfers: HashMap::new(),
        }
    }

    pub fn start_send(
        &mut self,
        friend_id: u32,
        file_path: &str,
        chunk_size: u32,
    ) -> Result<FileTransferInfo> {
        let path = PathBuf::from(file_path);
        let metadata = std::fs::metadata(&path)
            .with_context(|| format!("Dosya açılamadı: {}", file_path))?;
        let total_size = metadata.len();

        let id = self.next_id;
        self.next_id += 1;

        let file_name = path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("unknown")
            .to_string();

        let info = FileTransferInfo {
            transfer_id: id,
            friend_id,
            file_name,
            total_size,
            bytes_transferred: 0,
            chunk_size,
            state: "queued".into(),
        };

        log::info!(
            "Dosya transferi başladı #{}: {} bayt, {} bayt chunk",
            id, total_size, chunk_size
        );

        self.transfers.insert(
            id,
            Transfer {
                info: info.clone(),
                local_path: path,
            },
        );

        // TODO: tokio görevi içinde dosyayı chunk'lara bölerek
        // tox_file_send_chunk üzerinden gönder. Geri bildirim Stream ile
        // Flutter'a aktarılacak.

        Ok(info)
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
        self.transfers.remove(&transfer_id);
        Ok(())
    }

    pub fn list(&self) -> Vec<FileTransferInfo> {
        self.transfers.values().map(|t| t.info.clone()).collect()
    }
}

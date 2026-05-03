//! P2P bağlantı katmanı (Tox DHT + UDP/TCP relay).
//!
//! Gerçek implementasyon `tox-rs` veya `toxcore-c` üzerinden yapılacaktır.
//! Bu modül iskelet/placeholder içerir.

use anyhow::Result;

#[flutter_rust_bridge::frb(ignore)]
pub struct P2pLayer {
    pub running: bool,
    pub bootstrap_nodes: Vec<BootstrapNode>,
}

#[derive(Clone)]
pub struct BootstrapNode {
    pub host: String,
    pub port: u16,
    pub public_key: String,
}

impl P2pLayer {
    pub fn new() -> Self {
        Self {
            running: false,
            // qTox varsayılan bootstrap düğümlerinden bazıları:
            bootstrap_nodes: vec![
                BootstrapNode {
                    host: "tox.verdict.gg".into(),
                    port: 33445,
                    public_key:
                        "1C5293AEF2114717547B39DA8EA6F1E331E5E358B35F9B6B5F19317911C5F976".into(),
                },
                BootstrapNode {
                    host: "tox.abilinski.com".into(),
                    port: 33445,
                    public_key:
                        "10C00EB250C3233E343E2AEBA07115A5C28920E9C8D29492F6D00B29049EDC7E".into(),
                },
            ],
        }
    }

    /// DHT katmanını başlat ve bootstrap düğümlerine bağlan.
    pub fn start(&mut self) -> Result<()> {
        // TODO: Tox DHT başlatma.
        self.running = true;
        log::info!("P2P katmanı başlatıldı, {} bootstrap düğümü", self.bootstrap_nodes.len());
        Ok(())
    }

    pub fn stop(&mut self) -> Result<()> {
        self.running = false;
        Ok(())
    }
}

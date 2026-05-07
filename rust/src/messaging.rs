//! Metin mesajlaşma yöneticisi (kalıcı NDJSON geçmişi ile).

use anyhow::Result;
use std::collections::HashMap;
use std::fs::{File, OpenOptions};
use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use crate::ChatMessage;

#[flutter_rust_bridge::frb(ignore)]
pub struct MessageManager {
    history: HashMap<u32, Vec<ChatMessage>>,
    data_dir: Option<PathBuf>,
}

impl MessageManager {
    pub fn new() -> Self {
        Self {
            history: HashMap::new(),
            data_dir: None,
        }
    }

    /// Disk dizinini ayarla ve mevcut tüm `msgs_*.ndjson` dosyalarını
    /// belleğe yükle. Yeni mesajlar bu dizine append edilir.
    pub fn set_data_dir(&mut self, dir: &std::path::Path) {
        let msgs_dir = dir.join("messages");
        let _ = std::fs::create_dir_all(&msgs_dir);
        self.data_dir = Some(msgs_dir.clone());
        self.history.clear();

        let entries = match std::fs::read_dir(&msgs_dir) {
            Ok(e) => e,
            Err(_) => return,
        };
        for ent in entries.flatten() {
            let path = ent.path();
            let name = match path.file_name().and_then(|s| s.to_str()) {
                Some(n) => n.to_string(),
                None => continue,
            };
            // msgs_<friend_id>.ndjson
            let fid = match name
                .strip_prefix("msgs_")
                .and_then(|s| s.strip_suffix(".ndjson"))
                .and_then(|s| s.parse::<u32>().ok())
            {
                Some(v) => v,
                None => continue,
            };
            let f = match File::open(&path) {
                Ok(f) => f,
                Err(_) => continue,
            };
            let mut vec = Vec::new();
            for line in BufReader::new(f).lines().map_while(Result::ok) {
                if line.trim().is_empty() {
                    continue;
                }
                if let Ok(m) = parse_line(&line, fid) {
                    vec.push(m);
                }
            }
            log::info!("Mesaj geçmişi yüklendi: friend={} → {} kayıt", fid, vec.len());
            self.history.insert(fid, vec);
        }
    }

    fn append(&self, msg: &ChatMessage) {
        let dir = match &self.data_dir {
            Some(d) => d,
            None => return,
        };
        let path = dir.join(format!("msgs_{}.ndjson", msg.friend_id));
        let line = format!(
            "{{\"t\":{},\"o\":{},\"x\":{}}}\n",
            msg.timestamp,
            if msg.outgoing { 1 } else { 0 },
            json_escape(&msg.text),
        );
        if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(&path) {
            let _ = f.write_all(line.as_bytes());
        }
    }

    pub fn send_text(&mut self, friend_id: u32, text: &str) -> Result<()> {
        // Not: gerçek toxcore gönderimi `api.rs::send_text_message` içinden yapılır;
        // burası sadece kayıt tutar.
        let msg = ChatMessage {
            friend_id,
            text: text.to_string(),
            timestamp: now_ms(),
            outgoing: true,
        };
        self.append(&msg);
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
        self.append(&msg);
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

/// JSON string olarak kaçışlı yazımı.
fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// Hafif elle parse: serde_json bağımlılığı eklemek istemediğimiz için
/// formatımız sabit: `{"t":<i64>,"o":<0|1>,"x":"<text>"}`.
fn parse_line(line: &str, friend_id: u32) -> Result<ChatMessage> {
    let s = line.trim();
    let s = s.strip_prefix('{').unwrap_or(s);
    let s = s.strip_suffix('}').unwrap_or(s);

    let mut t: i64 = 0;
    let mut o: bool = false;
    let mut x: String = String::new();

    let mut i = 0usize;
    let bytes = s.as_bytes();
    while i < bytes.len() {
        // Anahtarı bul: "k"
        while i < bytes.len() && bytes[i] != b'"' { i += 1; }
        if i >= bytes.len() { break; }
        i += 1; // " sonrası
        let key_start = i;
        while i < bytes.len() && bytes[i] != b'"' { i += 1; }
        if i >= bytes.len() { break; }
        let key = &s[key_start..i];
        i += 1; // kapanış "
        // : 'a kadar atla
        while i < bytes.len() && bytes[i] != b':' { i += 1; }
        if i >= bytes.len() { break; }
        i += 1;
        // değeri al
        // string mi sayı mı?
        while i < bytes.len() && bytes[i].is_ascii_whitespace() { i += 1; }
        if i >= bytes.len() { break; }
        if bytes[i] == b'"' {
            i += 1;
            let mut val = String::new();
            while i < bytes.len() && bytes[i] != b'"' {
                if bytes[i] == b'\\' && i + 1 < bytes.len() {
                    match bytes[i + 1] {
                        b'"' => { val.push('"'); i += 2; }
                        b'\\' => { val.push('\\'); i += 2; }
                        b'n' => { val.push('\n'); i += 2; }
                        b'r' => { val.push('\r'); i += 2; }
                        b't' => { val.push('\t'); i += 2; }
                        b'u' => {
                            if i + 5 < bytes.len() {
                                let hex = &s[i + 2..i + 6];
                                if let Ok(cp) = u32::from_str_radix(hex, 16) {
                                    if let Some(ch) = char::from_u32(cp) {
                                        val.push(ch);
                                    }
                                }
                                i += 6;
                            } else { i += 2; }
                        }
                        _ => { val.push(bytes[i + 1] as char); i += 2; }
                    }
                } else {
                    // UTF-8 karakteri olduğu gibi al
                    let c = s[i..].chars().next().unwrap();
                    val.push(c);
                    i += c.len_utf8();
                }
            }
            i += 1; // kapanış "
            if key == "x" { x = val; }
        } else {
            // sayı
            let num_start = i;
            while i < bytes.len() && bytes[i] != b',' && bytes[i] != b'}' && !bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            let num_str = s[num_start..i].trim();
            match key {
                "t" => { t = num_str.parse::<i64>().unwrap_or(0); }
                "o" => { o = num_str == "1" || num_str.eq_ignore_ascii_case("true"); }
                _ => {}
            }
        }
        // virgüle git
        while i < bytes.len() && bytes[i] != b',' { i += 1; }
        if i < bytes.len() { i += 1; }
    }

    Ok(ChatMessage {
        friend_id,
        text: x,
        timestamp: t,
        outgoing: o,
    })
}

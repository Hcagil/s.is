//! What a notification says for a message of a private chat: the same words per kind as an ordinary message gets from the server (app_private.push_targets_for_message), made on the phone from the opened envelope (encodeContent in message_envelope.dart).
//! The iPhone extension uses this; Android says the same through noticeText in Dart. Both are checked against test/fixtures/locked_notice_vectors.json.
use serde_json::Value;

pub(crate) struct Notice {
    pub text: String,
    /// Any kind but a text.
    pub rich: bool,
    pub video: bool,
    /// The file key, only for the kinds whose notification shows a picture: a photo and a video.
    key: Option<String>,
}

impl Notice {
    pub fn picture_key(&self) -> Option<Vec<u8>> {
        vodozemac::base64_decode(self.key.as_deref()?).ok().filter(|k| k.len() == 32)
    }
}

impl Drop for Notice {
    fn drop(&mut self) {
        for s in [Some(&mut self.text), self.key.as_mut()].into_iter().flatten() {
            let mut bytes = std::mem::take(s).into_bytes();
            crate::c_api::wipe(&mut bytes);
        }
    }
}

/// [s] cut to [max] characters: a longer one keeps max - 1 and gets an ellipsis.
fn cut(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        s.chars().take(max - 1).chain(['…']).collect()
    }
}

/// The notice of the envelope [json]; None when it is not a message envelope, or not that of [message_id].
pub(crate) fn of(json: &[u8], message_id: &str, turkish: bool) -> Option<Notice> {
    let mut map: Value = serde_json::from_slice(json).ok()?;
    let notice = read(&map, message_id, turkish);
    crate::c_api::wipe_value(&mut map);
    notice
}

fn read(map: &Value, message_id: &str, turkish: bool) -> Option<Notice> {
    if map.get("i")?.as_str()? != message_id {
        return None;
    }
    let body = map.get("t")?.as_str()?;
    match map.get("v")?.as_i64()? {
        1 => return Some(Notice { text: body.to_string(), rich: false, video: false, key: None }),
        2 => {}
        _ => return None,
    }
    let body = body.trim_matches(' ');
    let say = |en: &str, tr: &str| if turkish { tr.to_string() } else { en.to_string() };
    let has = |name: &str| map.get(name).is_some_and(|v| !v.is_null() && v != &Value::Bool(false));
    let file = map.get("f").filter(|f| f.is_object());
    let mime = file.and_then(|f| f.get("m")).and_then(Value::as_str).unwrap_or("");
    let timed = file.and_then(|f| f.get("d")).is_some_and(|d| !d.is_null());
    let video = timed && mime.starts_with("video/");
    let key = map.get("k").and_then(Value::as_str);
    let fileless = has("st") || has("al") || has("p") || has("loc") || has("c");
    if !fileless && key.is_none() {
        return None;
    }
    let text = if has("st") {
        say("Sticker", "Çıkartma")
    } else if has("al") {
        say("Sticker album", "Çıkartma albümü")
    } else if has("p") {
        say("Poll: ", "Anket: ") + &cut(body, 120)
    } else if has("loc") {
        say("Location", "Konum")
    } else if has("c") {
        let name: String = body.split('\n').next().unwrap_or("").chars().take(60).collect();
        say("Contact: ", "Kişi: ") + &name
    } else if !body.is_empty() {
        cut(body, 120)
    } else if timed && mime == "audio/mp4" {
        say("Voice message", "Sesli mesaj")
    } else if timed {
        "Video".to_string()
    } else if let Some(file) = file {
        say("File: ", "Dosya: ") + &cut(file.get("n").and_then(Value::as_str).unwrap_or(""), 100)
    } else {
        say("Photo", "Fotoğraf")
    };
    let pictured = !fileless && (file.is_none() || video);
    Some(Notice { text, rich: true, video, key: key.filter(|_| pictured).map(str::to_string) })
}

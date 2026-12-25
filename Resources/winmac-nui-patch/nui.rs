//! In-process FasterMP NUI wire adapter & scoped PE IAT interceptor (in-process NUI).
//!
//! Unmodified Windows `sixm.dll` unpacks `sixm-nui-host.exe` (Edge WebView2) and
//! speaks a 4-byte little-endian length-prefixed JSON protocol over its `stdin` /
//! `stdout` pipes (`mount`, `remove`, `msg`, `reply`, `focus`, `visibility`,
//! `rect`, `suspend`, `typing`, `stage_state`).
//!
//! On macOS Direct Metal, this module patches ONLY `sixm.dll`'s own PE Import
//! Address Table (`CreateProcessW`, `TerminateProcess`, `GetExitCodeProcess`,
//! `CloseHandle`) to intercept `sixm-nui-host.exe` launches in-process and route
//! every resource page into WinMac's centralised, strictly lazy `WKWebView` stage
//! (`winmac_gpu::nui_stage`). Solo play and non-NUI servers pay 0 WebKit RAM / 0 ms GPU.

use std::collections::{BTreeMap, BTreeSet};
use std::io::{self, Read, Write};

use winmac_gpu::nui_stage::{
    MAX_BUNDLE_BYTES, MAX_FILES_PER_PAGE, MountSpec, NuiStage, StageBackend, js_string, name_ok,
    path_ok,
};

/// Maximum wire frame length from `sixm.dll` (16 MiB, matching FasterMP `wire.rs`).
#[cfg_attr(not(windows), allow(dead_code))]
pub const MAX_FRAME: usize = 16 * 1024 * 1024;
/// Maximum outgoing non-image event frame length (96 KiB, matching FasterMP `wire.rs`).
pub const MAX_EVENT: usize = 96 * 1024;
const MAX_JSON_DEPTH: usize = 64;

// ============================================================================
// Zero-dependency JSON parser / serializer + Base64 decoder + LE wire framing
// ============================================================================

/// Minimal lossless JSON value (numbers preserve exact raw token for u64/f64 parity).
#[derive(Debug, Clone, PartialEq)]
pub enum JsonValue {
    Null,
    Bool(bool),
    Number(f64, String),
    String(String),
    Array(Vec<JsonValue>),
    Object(Vec<(String, JsonValue)>),
}

impl JsonValue {
    pub fn as_str(&self) -> Option<&str> {
        match self {
            Self::String(s) => Some(s.as_str()),
            _ => None,
        }
    }

    pub fn as_bool(&self) -> Option<bool> {
        match self {
            Self::Bool(b) => Some(*b),
            _ => None,
        }
    }

    pub fn as_u64(&self) -> Option<u64> {
        match self {
            Self::Number(_, raw) => raw.parse::<u64>().ok(),
            _ => None,
        }
    }

    pub fn as_f64(&self) -> Option<f64> {
        match self {
            Self::Number(v, _) if v.is_finite() => Some(*v),
            _ => None,
        }
    }

    pub fn as_array(&self) -> Option<&[JsonValue]> {
        match self {
            Self::Array(a) => Some(a.as_slice()),
            _ => None,
        }
    }

    pub fn as_object(&self) -> Option<&[(String, JsonValue)]> {
        match self {
            Self::Object(o) => Some(o.as_slice()),
            _ => None,
        }
    }

    pub fn get(&self, key: &str) -> Option<&JsonValue> {
        self.as_object()?
            .iter()
            .rev()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v)
    }

    /// Serializes back to compact UTF-8 JSON (valid as both wire JSON and JS expression).
    pub fn to_json_string(&self) -> String {
        let mut out = String::new();
        self.write_json(&mut out);
        out
    }

    fn write_json(&self, out: &mut String) {
        match self {
            Self::Null => out.push_str("null"),
            Self::Bool(true) => out.push_str("true"),
            Self::Bool(false) => out.push_str("false"),
            Self::Number(_, raw) => out.push_str(raw),
            Self::String(s) => out.push_str(&js_string(s)),
            Self::Array(items) => {
                out.push('[');
                for (i, item) in items.iter().enumerate() {
                    if i > 0 {
                        out.push(',');
                    }
                    item.write_json(out);
                }
                out.push(']');
            }
            Self::Object(entries) => {
                out.push('{');
                for (i, (k, v)) in entries.iter().enumerate() {
                    if i > 0 {
                        out.push(',');
                    }
                    out.push_str(&js_string(k));
                    out.push(':');
                    v.write_json(out);
                }
                out.push('}');
            }
        }
    }
}

struct JsonParser<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> JsonParser<'a> {
    fn new(input: &'a str) -> Self {
        Self {
            bytes: input.as_bytes(),
            pos: 0,
        }
    }

    fn skip_ws(&mut self) {
        while let Some(&b) = self.bytes.get(self.pos) {
            if matches!(b, b' ' | b'\t' | b'\r' | b'\n') {
                self.pos += 1;
            } else {
                break;
            }
        }
    }

    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.pos).copied()
    }

    fn parse_value(&mut self, depth: usize) -> Result<JsonValue, &'static str> {
        if depth > MAX_JSON_DEPTH {
            return Err("json nesting too deep");
        }
        self.skip_ws();
        match self.peek() {
            Some(b'n') => self.parse_literal(b"null", JsonValue::Null),
            Some(b't') => self.parse_literal(b"true", JsonValue::Bool(true)),
            Some(b'f') => self.parse_literal(b"false", JsonValue::Bool(false)),
            Some(b'"') => self.parse_string().map(JsonValue::String),
            Some(b'[') => self.parse_array(depth + 1),
            Some(b'{') => self.parse_object(depth + 1),
            Some(b'-' | b'0'..=b'9') => self.parse_number(),
            _ => Err("unexpected json token"),
        }
    }

    fn parse_literal(&mut self, lit: &[u8], val: JsonValue) -> Result<JsonValue, &'static str> {
        if self.bytes.get(self.pos..self.pos + lit.len()) == Some(lit) {
            self.pos += lit.len();
            Ok(val)
        } else {
            Err("invalid json literal")
        }
    }

    fn parse_hex4(&mut self) -> Result<u16, &'static str> {
        let slice = self
            .bytes
            .get(self.pos..self.pos + 4)
            .ok_or("truncated unicode escape")?;
        let mut v = 0u16;
        for &b in slice {
            let d = match b {
                b'0'..=b'9' => u16::from(b - b'0'),
                b'a'..=b'f' => u16::from(b - b'a' + 10),
                b'A'..=b'F' => u16::from(b - b'A' + 10),
                _ => return Err("invalid unicode escape"),
            };
            v = (v << 4) | d;
        }
        self.pos += 4;
        Ok(v)
    }

    fn parse_string(&mut self) -> Result<String, &'static str> {
        if self.peek() != Some(b'"') {
            return Err("expected string");
        }
        self.pos += 1;
        let mut out = String::new();
        let mut chunk_start = self.pos;
        while let Some(&b) = self.bytes.get(self.pos) {
            if b == b'"' {
                let tail = std::str::from_utf8(&self.bytes[chunk_start..self.pos])
                    .map_err(|_| "invalid utf-8 in string")?;
                out.push_str(tail);
                self.pos += 1;
                return Ok(out);
            }
            if b == b'\\' {
                let head = std::str::from_utf8(&self.bytes[chunk_start..self.pos])
                    .map_err(|_| "invalid utf-8 in string")?;
                out.push_str(head);
                self.pos += 1;
                let esc = *self.bytes.get(self.pos).ok_or("unterminated escape")?;
                self.pos += 1;
                match esc {
                    b'"' => out.push('"'),
                    b'\\' => out.push('\\'),
                    b'/' => out.push('/'),
                    b'b' => out.push('\u{08}'),
                    b'f' => out.push('\u{0C}'),
                    b'n' => out.push('\n'),
                    b'r' => out.push('\r'),
                    b't' => out.push('\t'),
                    b'u' => {
                        let code = self.parse_hex4()?;
                        if (0xD800..=0xDBFF).contains(&code) {
                            if self.bytes.get(self.pos..self.pos + 2) != Some(b"\\u") {
                                return Err("unpaired high surrogate");
                            }
                            self.pos += 2;
                            let low = self.parse_hex4()?;
                            if !(0xDC00..=0xDFFF).contains(&low) {
                                return Err("invalid low surrogate");
                            }
                            let cp = 0x10000
                                + ((u32::from(code) - 0xD800) << 10)
                                + (u32::from(low) - 0xDC00);
                            out.push(char::from_u32(cp).ok_or("invalid codepoint")?);
                        } else if (0xDC00..=0xDFFF).contains(&code) {
                            return Err("unexpected low surrogate");
                        } else {
                            out.push(char::from_u32(u32::from(code)).ok_or("invalid codepoint")?);
                        }
                    }
                    _ => return Err("unknown json escape"),
                }
                chunk_start = self.pos;
            } else if b < 0x20 {
                return Err("unescaped control character in string");
            } else {
                self.pos += 1;
            }
        }
        Err("unterminated json string")
    }

    fn parse_number(&mut self) -> Result<JsonValue, &'static str> {
        let start = self.pos;
        if self.peek() == Some(b'-') {
            self.pos += 1;
        }
        match self.peek() {
            Some(b'0') => self.pos += 1,
            Some(b'1'..=b'9') => {
                while matches!(self.peek(), Some(b'0'..=b'9')) {
                    self.pos += 1;
                }
            }
            _ => return Err("invalid json number"),
        }
        if self.peek() == Some(b'.') {
            self.pos += 1;
            if !matches!(self.peek(), Some(b'0'..=b'9')) {
                return Err("invalid json fraction");
            }
            while matches!(self.peek(), Some(b'0'..=b'9')) {
                self.pos += 1;
            }
        }
        if matches!(self.peek(), Some(b'e' | b'E')) {
            self.pos += 1;
            if matches!(self.peek(), Some(b'+' | b'-')) {
                self.pos += 1;
            }
            if !matches!(self.peek(), Some(b'0'..=b'9')) {
                return Err("invalid json exponent");
            }
            while matches!(self.peek(), Some(b'0'..=b'9')) {
                self.pos += 1;
            }
        }
        let raw =
            std::str::from_utf8(&self.bytes[start..self.pos]).map_err(|_| "invalid number")?;
        let val = raw.parse::<f64>().map_err(|_| "number overflow")?;
        Ok(JsonValue::Number(val, raw.to_owned()))
    }

    fn parse_array(&mut self, depth: usize) -> Result<JsonValue, &'static str> {
        self.pos += 1; // '['
        let mut items = Vec::new();
        self.skip_ws();
        if self.peek() == Some(b']') {
            self.pos += 1;
            return Ok(JsonValue::Array(items));
        }
        loop {
            items.push(self.parse_value(depth)?);
            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b']') => {
                    self.pos += 1;
                    return Ok(JsonValue::Array(items));
                }
                _ => return Err("expected ',' or ']' in array"),
            }
        }
    }

    fn parse_object(&mut self, depth: usize) -> Result<JsonValue, &'static str> {
        self.pos += 1; // '{'
        let mut entries = Vec::new();
        self.skip_ws();
        if self.peek() == Some(b'}') {
            self.pos += 1;
            return Ok(JsonValue::Object(entries));
        }
        loop {
            self.skip_ws();
            let key = self.parse_string()?;
            self.skip_ws();
            if self.peek() != Some(b':') {
                return Err("expected ':' in object");
            }
            self.pos += 1;
            let val = self.parse_value(depth)?;
            entries.push((key, val));
            self.skip_ws();
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b'}') => {
                    self.pos += 1;
                    return Ok(JsonValue::Object(entries));
                }
                _ => return Err("expected ',' or '}' in object"),
            }
        }
    }
}

/// Parses a UTF-8 JSON document into [`JsonValue`].
pub fn parse_json(input: &str) -> Result<JsonValue, &'static str> {
    let mut p = JsonParser::new(input);
    let val = p.parse_value(0)?;
    p.skip_ws();
    if p.pos != p.bytes.len() {
        return Err("trailing characters after json");
    }
    Ok(val)
}

/// Decodes standard RFC 4648 base64 into raw bytes.
pub fn decode_base64(input: &str) -> Result<Vec<u8>, &'static str> {
    let mut out = Vec::with_capacity((input.len() / 4) * 3);
    let mut buf = [0u8; 4];
    let mut n = 0usize;
    let mut pad = 0usize;
    for &b in input.as_bytes() {
        if matches!(b, b' ' | b'\t' | b'\r' | b'\n') {
            continue;
        }
        if pad > 0 && b != b'=' {
            return Err("invalid base64 padding");
        }
        let v = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'+' => 62,
            b'/' => 63,
            b'=' => {
                pad += 1;
                0
            }
            _ => return Err("invalid base64 character"),
        };
        buf[n] = v;
        n += 1;
        if n == 4 {
            if pad > 2 {
                return Err("excess base64 padding");
            }
            out.push((buf[0] << 2) | (buf[1] >> 4));
            if pad < 2 {
                out.push((buf[1] << 4) | (buf[2] >> 2));
            }
            if pad == 0 {
                out.push((buf[2] << 6) | buf[3]);
            }
            n = 0;
        }
    }
    if n != 0 {
        return Err("truncated base64 input");
    }
    Ok(out)
}

/// Reads one 4-byte LE length-prefixed JSON frame from `r`.
pub fn read_frame(r: &mut impl Read, limit: usize) -> io::Result<JsonValue> {
    let mut hdr = [0u8; 4];
    r.read_exact(&mut hdr)?;
    let len = u32::from_le_bytes(hdr) as usize;
    if len == 0 || len > limit {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid NUI frame length",
        ));
    }
    let mut buf = vec![0u8; len];
    r.read_exact(&mut buf)?;
    let text = std::str::from_utf8(&buf)
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "non-utf8 NUI frame"))?;
    parse_json(text).map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
}

/// Writes one 4-byte LE length-prefixed JSON frame to `w`.
pub fn write_raw_frame(w: &mut impl Write, json_bytes: &[u8], limit: usize) -> io::Result<()> {
    if json_bytes.is_empty() || json_bytes.len() > limit {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "NUI event frame out of bounds",
        ));
    }
    w.write_all(&(json_bytes.len() as u32).to_le_bytes())?;
    w.write_all(json_bytes)?;
    w.flush()
}

// ============================================================================
// FasterMP command-line matching & wire session dispatcher
// ============================================================================

/// Returns true if a `CreateProcessW` invocation targets FasterMP's `sixm-nui-host.exe`.
pub fn is_sixm_nui_host_command(app: Option<&str>, cmd: Option<&str>) -> bool {
    let matches = |s: &str| s.to_ascii_lowercase().contains("sixm-nui-host.exe");
    app.is_some_and(matches) || cmd.is_some_and(matches)
}

/// Returns true if the intercepted `sixm-nui-host.exe` command line asked for `--probe`.
pub fn has_probe_flag(cmd: Option<&str>) -> bool {
    cmd.is_some_and(|c| c.split_whitespace().any(|tok| tok == "--probe"))
}

fn parse_rect(v: Option<&JsonValue>) -> Option<[f64; 4]> {
    let arr = v?.as_array()?;
    if arr.len() != 4 {
        return None;
    }
    let mut out = [0.0f64; 4];
    for (i, item) in arr.iter().enumerate() {
        let f = item.as_f64()?;
        if !(0.0..=1.0).contains(&f) {
            return None;
        }
        out[i] = f;
    }
    Some(out)
}

fn parse_mount_spec(v: &JsonValue) -> Result<MountSpec, String> {
    let name = v.get("name").and_then(JsonValue::as_str).ok_or("name")?;
    let generation = v.get("gen").and_then(JsonValue::as_u64).ok_or("gen")?;
    let entry = v.get("entry").and_then(JsonValue::as_str).ok_or("entry")?;
    let map = v
        .get("files")
        .and_then(JsonValue::as_object)
        .ok_or("missing files")?;
    if !name_ok(name)
        || !path_ok(entry)
        || !map.iter().any(|(k, _)| k == entry)
        || map.len() > MAX_FILES_PER_PAGE
    {
        return Err("invalid or missing NUI page".into());
    }
    let mut size = 0usize;
    let mut files = BTreeMap::new();
    for (k, val) in map {
        if !path_ok(k) {
            return Err("invalid asset path".into());
        }
        let b64 = val.as_str().ok_or("invalid file")?;
        let bytes = decode_base64(b64).map_err(|_| "invalid base64")?;
        size = size.saturating_add(bytes.len());
        if size > MAX_BUNDLE_BYTES {
            return Err("assets too large".into());
        }
        files.insert(k.clone(), bytes);
    }
    let visible = v.get("hidden").and_then(JsonValue::as_bool) != Some(true);
    let rect = parse_rect(v.get("rect"));
    let pinned = v.get("pinned").and_then(JsonValue::as_bool) == Some(true);
    let net_hosts = v
        .get("net")
        .and_then(JsonValue::as_array)
        .map(|arr| {
            arr.iter()
                .filter_map(JsonValue::as_str)
                .map(str::to_owned)
                .collect()
        })
        .unwrap_or_default();
    Ok(MountSpec {
        name: name.to_owned(),
        generation,
        entry: entry.to_owned(),
        files,
        visible,
        rect,
        pinned,
        net_hosts,
    })
}

/// Stateful FasterMP NUI wire session translating commands into [`NuiStage`].
#[derive(Default)]
pub struct SessionDispatch {
    mounted: BTreeSet<String>,
    pending_routes: BTreeMap<(String, u64), String>,
}

impl SessionDispatch {
    pub fn mounted_count(&self) -> usize {
        self.mounted.len()
    }

    /// Emits the initial handshake declaring the shared native stage ready
    /// (`capture: false`) WITHOUT instantiating `WKWebView` yet (strictly lazy).
    pub fn emit_handshake<F>(&self, emit: &mut F) -> io::Result<()>
    where
        F: FnMut(&[u8]) -> io::Result<()>,
    {
        emit(br#"{"op":"stage","ok":true,"gen":1,"capture":false}"#)
    }

    /// Processes one JSON command from `sixm.dll`.
    pub fn handle_command<B: StageBackend, F>(
        &mut self,
        cmd: &JsonValue,
        stage: &mut NuiStage<B>,
        emit: &mut F,
    ) -> io::Result<()>
    where
        F: FnMut(&[u8]) -> io::Result<()>,
    {
        let op = cmd.get("op").and_then(JsonValue::as_str).unwrap_or("");
        let name = cmd.get("name").and_then(JsonValue::as_str).unwrap_or("");
        match op {
            "mount" => match parse_mount_spec(cmd) {
                Ok(spec) => {
                    let page_name = spec.name.clone();
                    let generation = spec.generation;
                    let file_count = spec.files.len();
                    let visible = spec.visible;
                    let pinned = spec.pinned;
                    let has_rect = spec.rect.is_some();
                    let net_hosts = spec.net_hosts.len();
                    match stage.mount_page(spec) {
                        Ok(()) => {
                            self.mounted.insert(page_name.clone());
                            tracing::info!(
                                page = %page_name,
                                generation,
                                files = file_count,
                                visible,
                                pinned,
                                has_rect,
                                net_hosts,
                                total_frames = stage.frame_count(),
                                "nui_page_mounted"
                            );
                        }
                        Err(e) => {
                            tracing::warn!(
                                page = %page_name,
                                generation,
                                reason = %e,
                                "nui_page_mount_failed"
                            );
                            let err = format!(
                                "{{\"op\":\"error\",\"name\":{},\"gen\":{generation},\"message\":{}}}",
                                js_string(&page_name),
                                js_string(&e)
                            );
                            emit(err.as_bytes())?;
                        }
                    }
                }
                Err(e) => {
                    tracing::warn!(page = %name, reason = %e, "nui_page_mount_failed");
                    let gen_json = cmd
                        .get("gen")
                        .map_or_else(|| "null".to_owned(), JsonValue::to_json_string);
                    let err = format!(
                        "{{\"op\":\"error\",\"name\":{},\"gen\":{gen_json},\"message\":{}}}",
                        js_string(name),
                        js_string(&e)
                    );
                    emit(err.as_bytes())?;
                }
            },
            "remove" => {
                self.mounted.remove(name);
                if stage.remove_page(name) {
                    tracing::info!(
                        page = %name,
                        remaining = stage.frame_count(),
                        "nui_page_removed"
                    );
                }
            }
            "msg" => {
                let data = cmd
                    .get("data")
                    .map_or_else(|| "null".to_owned(), JsonValue::to_json_string);
                let _ = stage.send_message(name, &data);
            }
            "reply" => {
                if let (Some(generation), Some(id)) = (
                    cmd.get("gen").and_then(JsonValue::as_u64),
                    cmd.get("id").and_then(JsonValue::as_u64),
                ) {
                    let data = cmd
                        .get("data")
                        .map_or_else(|| "null".to_owned(), JsonValue::to_json_string);
                    let delivered = stage.reply_callback(name, generation, id, &data);
                    if let Some(route) = self.pending_routes.remove(&(name.to_owned(), id)) {
                        tracing::info!(
                            page = %name,
                            route = %route,
                            id,
                            delivered,
                            bytes = data.len(),
                            "nui_page_reply"
                        );
                    } else if !delivered {
                        tracing::warn!(
                            page = %name,
                            generation,
                            id,
                            "nui_page_reply_dropped"
                        );
                    }
                }
            }
            "focus" => {
                let keyboard = cmd.get("key").and_then(JsonValue::as_bool) == Some(true);
                let cursor = cmd.get("cursor").and_then(JsonValue::as_bool) == Some(true);
                if stage.set_focus(name, keyboard, cursor) {
                    tracing::info!(page = %name, keyboard, cursor, "nui_page_focus_changed");
                }
            }
            "visibility" => {
                let visible = cmd.get("value").and_then(JsonValue::as_bool) == Some(true);
                if stage.set_visible(name, visible) {
                    tracing::info!(page = %name, visible, "nui_page_visibility_changed");
                }
            }
            "rect" => {
                let rect = parse_rect(cmd.get("value"));
                let pinned = cmd.get("pinned").and_then(JsonValue::as_bool) == Some(true);
                let _ = stage.set_rect(name, rect, pinned);
            }
            "suspend" => {
                let suspended = cmd.get("value").and_then(JsonValue::as_bool) == Some(true);
                tracing::info!(suspended, "nui_stage_suspend_changed");
                stage.set_suspended(suspended);
            }
            "typing" => {
                let typing = cmd.get("value").and_then(JsonValue::as_bool) == Some(true);
                // `sixm.dll` emits `typing: true` when its own modal input gate opens
                // for the NUI page itself; do not strip cursor/keyboard focus from WKWebView.
                tracing::info!(typing, "nui_typing_ignored_for_webview");
            }
            "stage_state" => {
                let points = cmd
                    .get("points")
                    .map_or_else(|| "[]".to_owned(), JsonValue::to_json_string);
                if !stage.request_stage_state(&points) {
                    emit(br#"{"op":"stage_state","state":null}"#)?;
                }
            }
            _ => {}
        }
        Ok(())
    }

    /// Drains any pending events from [`NuiStage`] and forwards them to `sixm.dll`.
    pub fn pump_events<B: StageBackend, F>(
        &mut self,
        stage: &mut NuiStage<B>,
        emit: &mut F,
    ) -> io::Result<()>
    where
        F: FnMut(&[u8]) -> io::Result<()>,
    {
        for ev in stage.poll_events() {
            if let Ok(parsed) = parse_json(&ev) {
                let op = parsed.get("op").and_then(JsonValue::as_str).unwrap_or("");
                let page = parsed.get("name").and_then(JsonValue::as_str).unwrap_or("");
                match op {
                    "ready" => tracing::info!(page, "nui_page_ready"),
                    "call" => {
                        let route = parsed.get("route").and_then(JsonValue::as_str).unwrap_or("");
                        if route != "vue" {
                            if let Some(id) = parsed.get("id").and_then(JsonValue::as_u64) {
                                if self.pending_routes.len() >= 64 {
                                    self.pending_routes.pop_first();
                                }
                                self.pending_routes
                                    .insert((page.to_owned(), id), route.to_owned());
                            }
                            tracing::info!(page, route, "nui_page_callback");
                        }
                    }
                    "error" => {
                        let msg = parsed
                            .get("message")
                            .and_then(JsonValue::as_str)
                            .unwrap_or("");
                        tracing::warn!(page, reason = msg, "nui_page_error");
                    }
                    _ => {}
                }
            }
            if ev.len() <= MAX_EVENT {
                emit(ev.as_bytes())?;
            }
        }
        Ok(())
    }

    /// Removes all pages owned by this session; destroys `WKWebView` if no
    /// other mod still has pages mounted on the shared stage.
    pub fn teardown<B: StageBackend>(&mut self, stage: &mut NuiStage<B>) {
        for name in std::mem::take(&mut self.mounted) {
            let _ = stage.remove_page(&name);
        }
        if stage.frame_count() == 0 {
            stage.destroy();
        }
    }
}

// ============================================================================
// PE32+ Import Address Table (IAT) scanner (tested on macOS host + Windows)
// ============================================================================

/// One located PE32+ IAT slot (`import_name`, RVA of the 8-byte IAT entry).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IatSlot {
    pub dll: String,
    pub func: String,
    pub iat_rva: usize,
}

fn read_u16_le(buf: &[u8], off: usize) -> Option<u16> {
    Some(u16::from_le_bytes(buf.get(off..off + 2)?.try_into().ok()?))
}

fn read_u32_le(buf: &[u8], off: usize) -> Option<u32> {
    Some(u32::from_le_bytes(buf.get(off..off + 4)?.try_into().ok()?))
}

fn read_u64_le(buf: &[u8], off: usize) -> Option<u64> {
    Some(u64::from_le_bytes(buf.get(off..off + 8)?.try_into().ok()?))
}

fn read_cstr(buf: &[u8], off: usize, max_len: usize) -> Option<&str> {
    let tail = buf.get(off..)?;
    let limit = tail.len().min(max_len);
    let end = tail[..limit].iter().position(|&b| b == 0)?;
    std::str::from_utf8(&tail[..end]).ok()
}

fn is_process_kernel_dll(dll: &str) -> bool {
    let low = dll.to_ascii_lowercase();
    low == "kernel32.dll"
        || low == "kernelbase.dll"
        || low.starts_with("api-ms-win-core-processthreads-")
        || low.starts_with("api-ms-win-core-handle-")
}

/// Scans a mapped PE32+ image's Import Directory for `CreateProcessW`,
/// `TerminateProcess`, `GetExitCodeProcess`, and `CloseHandle` IAT slots.
pub fn find_process_iat_slots(image: &[u8]) -> Result<Vec<IatSlot>, &'static str> {
    if image.len() < 0x100 || &image[0..2] != b"MZ" {
        return Err("missing MZ header");
    }
    let pe = read_u32_le(image, 0x3C).ok_or("bad e_lfanew")? as usize;
    if image.get(pe..pe + 4) != Some(b"PE\0\0") {
        return Err("missing PE signature");
    }
    let opt = pe + 24;
    if read_u16_le(image, opt) != Some(0x020B) {
        return Err("not PE32+");
    }
    // DataDirectory[1] = Import Table (offset 112 + 8 inside PE32+ optional header).
    let import_rva = read_u32_le(image, opt + 112 + 8).ok_or("missing import dir")? as usize;
    let import_size = read_u32_le(image, opt + 112 + 12).ok_or("missing import size")? as usize;
    if import_rva == 0 || import_size < 20 {
        return Ok(Vec::new());
    }

    let mut slots = Vec::new();
    let mut desc = import_rva;
    let desc_end = import_rva.saturating_add(import_size).min(image.len());
    while desc + 20 <= desc_end {
        let orig_first_thunk = read_u32_le(image, desc).unwrap_or(0) as usize;
        let name_rva = read_u32_le(image, desc + 12).unwrap_or(0) as usize;
        let first_thunk = read_u32_le(image, desc + 16).unwrap_or(0) as usize;
        if orig_first_thunk == 0 && name_rva == 0 && first_thunk == 0 {
            break;
        }
        desc += 20;
        let Some(dll) = read_cstr(image, name_rva, 128) else {
            continue;
        };
        if !is_process_kernel_dll(dll) || first_thunk == 0 {
            continue;
        }
        let lookup_base = if orig_first_thunk != 0 {
            orig_first_thunk
        } else {
            first_thunk
        };
        let mut idx = 0usize;
        while idx < 4096 {
            let Some(thunk) = read_u64_le(image, lookup_base + idx * 8) else {
                break;
            };
            if thunk == 0 {
                break;
            }
            // Skip import-by-ordinal (bit 63 set on PE32+).
            if (thunk & (1u64 << 63)) == 0 {
                let hint_name = thunk as usize;
                if let Some(func) = read_cstr(image, hint_name + 2, 128)
                    && matches!(
                        func,
                        "CreateProcessW"
                            | "TerminateProcess"
                            | "GetExitCodeProcess"
                            | "CloseHandle"
                    )
                {
                    slots.push(IatSlot {
                        dll: dll.to_owned(),
                        func: func.to_owned(),
                        iat_rva: first_thunk + idx * 8,
                    });
                }
            }
            idx += 1;
        }
    }
    Ok(slots)
}

// ============================================================================
// Windows / Wine runtime: scoped IAT hooks & in-process pipe session worker
// ============================================================================

#[cfg(windows)]
mod win_runtime {
    use super::*;
    use std::collections::HashMap;
    use std::ffi::c_void;
    use std::sync::atomic::{AtomicBool, AtomicU32, AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex, OnceLock, mpsc};
    use std::time::Duration;

    const STARTF_USESTDHANDLES: u32 = 0x0000_0100;
    const DUPLICATE_SAME_ACCESS: u32 = 0x0000_0002;
    const STILL_ACTIVE: u32 = 259;
    const PAGE_READWRITE: u32 = 0x04;
    const INVALID_HANDLE_VALUE: *mut c_void = -1isize as *mut c_void;

    #[repr(C)]
    struct StartupInfoW {
        cb: u32,
        lp_reserved: *mut u16,
        lp_desktop: *mut u16,
        lp_title: *mut u16,
        dw_x: u32,
        dw_y: u32,
        dw_x_size: u32,
        dw_y_size: u32,
        dw_x_count_chars: u32,
        dw_y_count_chars: u32,
        dw_fill_attribute: u32,
        dw_flags: u32,
        w_show_window: u16,
        cb_reserved2: u16,
        lp_reserved2: *mut u8,
        h_std_input: *mut c_void,
        h_std_output: *mut c_void,
        h_std_error: *mut c_void,
    }

    #[repr(C)]
    struct ProcessInformation {
        h_process: *mut c_void,
        h_thread: *mut c_void,
        dw_process_id: u32,
        dw_thread_id: u32,
    }

    type CreateProcessWFn = unsafe extern "system" fn(
        *const u16,
        *mut u16,
        *const c_void,
        *const c_void,
        i32,
        u32,
        *const c_void,
        *const u16,
        *const StartupInfoW,
        *mut ProcessInformation,
    ) -> i32;
    type TerminateProcessFn = unsafe extern "system" fn(*mut c_void, u32) -> i32;
    type GetExitCodeProcessFn = unsafe extern "system" fn(*mut c_void, *mut u32) -> i32;
    type CloseHandleFn = unsafe extern "system" fn(*mut c_void) -> i32;

    unsafe extern "system" {
        fn VirtualProtect(addr: *mut c_void, size: usize, new_prot: u32, old_prot: *mut u32)
        -> i32;
        fn GetCurrentProcess() -> *mut c_void;
        fn DuplicateHandle(
            src_proc: *mut c_void,
            src_handle: *mut c_void,
            dst_proc: *mut c_void,
            dst_handle: *mut *mut c_void,
            desired_access: u32,
            inherit: i32,
            options: u32,
        ) -> i32;
        fn CreateEventW(
            attrs: *const c_void,
            manual_reset: i32,
            initial_state: i32,
            name: *const u16,
        ) -> *mut c_void;
        fn SetEvent(handle: *mut c_void) -> i32;
        fn ReadFile(
            file: *mut c_void,
            buf: *mut u8,
            to_read: u32,
            read_out: *mut u32,
            overlapped: *mut c_void,
        ) -> i32;
        fn WriteFile(
            file: *mut c_void,
            buf: *const u8,
            to_write: u32,
            written_out: *mut u32,
            overlapped: *mut c_void,
        ) -> i32;
        fn CloseHandle(handle: *mut c_void) -> i32;
        fn CreateProcessW(
            app: *const u16,
            cmd: *mut u16,
            proc_attrs: *const c_void,
            thread_attrs: *const c_void,
            inherit: i32,
            flags: u32,
            env: *const c_void,
            cwd: *const u16,
            si: *const StartupInfoW,
            pi: *mut ProcessInformation,
        ) -> i32;
        fn TerminateProcess(proc: *mut c_void, code: u32) -> i32;
        fn GetExitCodeProcess(proc: *mut c_void, code: *mut u32) -> i32;
    }

    struct WinPipe {
        handle: usize,
    }

    impl WinPipe {
        fn new(handle: *mut c_void) -> Self {
            Self {
                handle: handle as usize,
            }
        }
    }

    impl Read for WinPipe {
        fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
            let mut got = 0u32;
            let len = buf.len().min(u32::MAX as usize) as u32;
            // SAFETY: valid duplicated Win32 pipe handle and mutable output slice.
            let ok = unsafe {
                ReadFile(
                    self.handle as *mut c_void,
                    buf.as_mut_ptr(),
                    len,
                    &raw mut got,
                    std::ptr::null_mut(),
                )
            };
            if ok == 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(got as usize)
        }
    }

    impl Write for WinPipe {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            let mut written = 0u32;
            let len = buf.len().min(u32::MAX as usize) as u32;
            // SAFETY: valid duplicated Win32 pipe handle and readable input slice.
            let ok = unsafe {
                WriteFile(
                    self.handle as *mut c_void,
                    buf.as_ptr(),
                    len,
                    &raw mut written,
                    std::ptr::null_mut(),
                )
            };
            if ok == 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(written as usize)
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    impl Drop for WinPipe {
        fn drop(&mut self) {
            if self.handle != 0 {
                // SAFETY: owned duplicated handle.
                unsafe {
                    let _ = CloseHandle(self.handle as *mut c_void);
                }
            }
        }
    }

    struct VirtualSession {
        stop: Arc<AtomicBool>,
        exited: Arc<AtomicBool>,
        exit_code: Arc<AtomicU32>,
    }

    static ORIG_CREATE_PROCESS_W: AtomicUsize = AtomicUsize::new(0);
    static ORIG_TERMINATE_PROCESS: AtomicUsize = AtomicUsize::new(0);
    static ORIG_GET_EXIT_CODE_PROCESS: AtomicUsize = AtomicUsize::new(0);
    static ORIG_CLOSE_HANDLE: AtomicUsize = AtomicUsize::new(0);

    static ACTIVE_COUNT: AtomicUsize = AtomicUsize::new(0);
    static FAKE_PID_SEQ: AtomicU32 = AtomicU32::new(0x00F0_0001);
    static SESSIONS: OnceLock<Mutex<HashMap<usize, VirtualSession>>> = OnceLock::new();

    fn sessions() -> &'static Mutex<HashMap<usize, VirtualSession>> {
        SESSIONS.get_or_init(|| Mutex::new(HashMap::new()))
    }

    unsafe fn utf16_ptr_to_string(ptr: *const u16) -> Option<String> {
        if ptr.is_null() {
            return None;
        }
        let mut len = 0usize;
        while len < 32_768 {
            // SAFETY: caller guarantees NUL-terminated UTF-16 Win32 string.
            if unsafe { *ptr.add(len) } == 0 {
                break;
            }
            len += 1;
        }
        // SAFETY: bounded by NUL terminator scan above.
        let slice = unsafe { std::slice::from_raw_parts(ptr, len) };
        Some(String::from_utf16_lossy(slice))
    }

    fn dup_pipe_handle(raw: *mut c_void) -> Option<*mut c_void> {
        if raw.is_null() || raw == INVALID_HANDLE_VALUE {
            return None;
        }
        let mut dup: *mut c_void = std::ptr::null_mut();
        // SAFETY: duplicates caller's inherited pipe handle into an owned non-inheritable handle.
        let ok = unsafe {
            let cur = GetCurrentProcess();
            DuplicateHandle(cur, raw, cur, &raw mut dup, 0, 0, DUPLICATE_SAME_ACCESS)
        };
        (ok != 0 && !dup.is_null()).then_some(dup)
    }

    fn register_virtual_session(
        h_proc: *mut c_void,
        stop: Arc<AtomicBool>,
        exited: Arc<AtomicBool>,
        exit_code: Arc<AtomicU32>,
    ) {
        let mut map = sessions().lock().unwrap_or_else(|e| e.into_inner());
        map.insert(
            h_proc as usize,
            VirtualSession {
                stop,
                exited,
                exit_code,
            },
        );
        ACTIVE_COUNT.store(map.len(), Ordering::Release);
    }

    fn handle_probe_spawn(si: *const StartupInfoW, pi: *mut ProcessInformation) -> i32 {
        let Some(dup_out) = (unsafe {
            (!si.is_null() && ((*si).dw_flags & STARTF_USESTDHANDLES) != 0)
                .then(|| dup_pipe_handle((*si).h_std_output))
                .flatten()
        }) else {
            return 0;
        };

        let hwnd = {
            let h = winmac_gpu::mod_bridge::game_hwnd();
            if h != 0 { h } else { 1 }
        };
        let payload = format!("{{\"op\":\"probe\",\"window\":{hwnd}}}");
        let mut pipe = WinPipe::new(dup_out);
        let _ = write_raw_frame(&mut pipe, payload.as_bytes(), MAX_EVENT);
        drop(pipe);

        // Already-signaled events so `wait()` succeeds immediately with exit code 0.
        // SAFETY: plain Win32 anonymous manual-reset event creation.
        let h_proc = unsafe { CreateEventW(std::ptr::null(), 1, 1, std::ptr::null()) };
        let h_thread = unsafe { CreateEventW(std::ptr::null(), 1, 1, std::ptr::null()) };
        if h_proc.is_null() || h_thread.is_null() {
            unsafe {
                if !h_proc.is_null() {
                    let _ = CloseHandle(h_proc);
                }
                if !h_thread.is_null() {
                    let _ = CloseHandle(h_thread);
                }
            }
            return 0;
        }
        register_virtual_session(
            h_proc,
            Arc::new(AtomicBool::new(true)),
            Arc::new(AtomicBool::new(true)),
            Arc::new(AtomicU32::new(0)),
        );
        let fake_id = FAKE_PID_SEQ.fetch_add(1, Ordering::Relaxed);
        // SAFETY: `pi` is guaranteed non-null by `CreateProcessW` contract (checked by caller).
        unsafe {
            *pi = ProcessInformation {
                h_process: h_proc,
                h_thread,
                dw_process_id: fake_id,
                dw_thread_id: fake_id,
            };
        }
        tracing::info!(hwnd, "mod_api_v4_nui_probe_answered");
        1
    }

    fn handle_session_spawn(si: *const StartupInfoW, pi: *mut ProcessInformation) -> i32 {
        let (dup_in, dup_out) = unsafe {
            if si.is_null() || ((*si).dw_flags & STARTF_USESTDHANDLES) == 0 {
                return 0;
            }
            let Some(hi) = dup_pipe_handle((*si).h_std_input) else {
                return 0;
            };
            let Some(ho) = dup_pipe_handle((*si).h_std_output) else {
                let _ = CloseHandle(hi);
                return 0;
            };
            (hi, ho)
        };

        // Unsignaled process event while running; signaled thread event.
        // SAFETY: plain Win32 anonymous manual-reset event creation.
        let h_proc = unsafe { CreateEventW(std::ptr::null(), 1, 0, std::ptr::null()) };
        let h_thread = unsafe { CreateEventW(std::ptr::null(), 1, 1, std::ptr::null()) };
        if h_proc.is_null() || h_thread.is_null() {
            unsafe {
                let _ = CloseHandle(dup_in);
                let _ = CloseHandle(dup_out);
                if !h_proc.is_null() {
                    let _ = CloseHandle(h_proc);
                }
                if !h_thread.is_null() {
                    let _ = CloseHandle(h_thread);
                }
            }
            return 0;
        }

        let stop = Arc::new(AtomicBool::new(false));
        let exited = Arc::new(AtomicBool::new(false));
        let exit_code = Arc::new(AtomicU32::new(0));
        register_virtual_session(
            h_proc,
            Arc::clone(&stop),
            Arc::clone(&exited),
            Arc::clone(&exit_code),
        );

        let fake_id = FAKE_PID_SEQ.fetch_add(1, Ordering::Relaxed);
        // SAFETY: `pi` checked non-null by caller.
        unsafe {
            *pi = ProcessInformation {
                h_process: h_proc,
                h_thread,
                dw_process_id: fake_id,
                dw_thread_id: fake_id,
            };
        }

        let done_event = h_proc as usize;
        let (tx, rx) = mpsc::channel::<JsonValue>();
        let in_pipe = WinPipe::new(dup_in);
        let out_pipe = WinPipe::new(dup_out);

        let _ = std::thread::Builder::new()
            .name("winmac-nui-rx".into())
            .spawn(move || {
                let mut reader = in_pipe;
                while let Ok(frame) = read_frame(&mut reader, MAX_FRAME) {
                    if tx.send(frame).is_err() {
                        break;
                    }
                }
            });

        let _ = std::thread::Builder::new()
            .name("winmac-nui-coord".into())
            .spawn(move || {
                run_session_loop(out_pipe, rx, stop, exited, exit_code, done_event);
            });

        tracing::info!(session_id = fake_id, "mod_api_v4_nui_session_started");
        1
    }

    fn run_session_loop(
        mut out_pipe: WinPipe,
        rx: mpsc::Receiver<JsonValue>,
        stop: Arc<AtomicBool>,
        exited: Arc<AtomicBool>,
        exit_code: Arc<AtomicU32>,
        done_event: usize,
    ) {
        let mut dispatch = SessionDispatch::default();
        let mut write_err = false;
        let mut emit =
            |bytes: &[u8]| -> io::Result<()> { write_raw_frame(&mut out_pipe, bytes, MAX_EVENT) };
        if dispatch.emit_handshake(&mut emit).is_err() {
            write_err = true;
        }

        while !write_err && !stop.load(Ordering::Acquire) {
            let wait = if dispatch.mounted_count() > 0 {
                Duration::from_millis(4)
            } else {
                Duration::from_millis(25)
            };
            match rx.recv_timeout(wait) {
                Ok(cmd) => {
                    let mut stage = winmac_gpu::nui_stage::global()
                        .lock()
                        .unwrap_or_else(|e| e.into_inner());
                    if dispatch
                        .handle_command(&cmd, &mut stage, &mut emit)
                        .is_err()
                    {
                        break;
                    }
                    // Drain any immediately queued commands in the same lock acquisition.
                    while let Ok(more) = rx.try_recv() {
                        if dispatch
                            .handle_command(&more, &mut stage, &mut emit)
                            .is_err()
                        {
                            write_err = true;
                            break;
                        }
                    }
                    if !write_err && dispatch.pump_events(&mut stage, &mut emit).is_err() {
                        write_err = true;
                    }
                }
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    if dispatch.mounted_count() > 0 {
                        let mut stage = winmac_gpu::nui_stage::global()
                            .lock()
                            .unwrap_or_else(|e| e.into_inner());
                        if dispatch.pump_events(&mut stage, &mut emit).is_err() {
                            write_err = true;
                        }
                    }
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            }
        }

        {
            let mut stage = winmac_gpu::nui_stage::global()
                .lock()
                .unwrap_or_else(|e| e.into_inner());
            dispatch.teardown(&mut stage);
        }
        drop(out_pipe);
        if !exited.swap(true, Ordering::AcqRel) {
            exit_code.store(0, Ordering::Release);
            // SAFETY: `done_event` is the manual-reset event stored for `hProcess`.
            // Guarded against concurrent `CloseHandle` by checking `SESSIONS`.
            let map = sessions().lock().unwrap_or_else(|e| e.into_inner());
            if map.contains_key(&done_event) {
                unsafe {
                    let _ = SetEvent(done_event as *mut c_void);
                }
            }
        }
        tracing::info!("mod_api_v4_nui_session_ended");
    }

    unsafe extern "system" fn hook_create_process_w(
        app: *const u16,
        cmd: *mut u16,
        proc_attrs: *const c_void,
        thread_attrs: *const c_void,
        inherit: i32,
        flags: u32,
        env: *const c_void,
        cwd: *const u16,
        si: *const StartupInfoW,
        pi: *mut ProcessInformation,
    ) -> i32 {
        // SAFETY: Win32 passes NUL-terminated UTF-16 strings or null pointers.
        let app_str = unsafe { utf16_ptr_to_string(app) };
        let cmd_str = unsafe { utf16_ptr_to_string(cmd) };
        if !pi.is_null() && is_sixm_nui_host_command(app_str.as_deref(), cmd_str.as_deref()) {
            if has_probe_flag(cmd_str.as_deref()) {
                return handle_probe_spawn(si, pi);
            }
            return handle_session_spawn(si, pi);
        }
        let orig = ORIG_CREATE_PROCESS_W.load(Ordering::Acquire);
        if orig != 0 {
            // SAFETY: original `CreateProcessW` pointer saved from IAT.
            let f: CreateProcessWFn = unsafe { std::mem::transmute(orig) };
            return unsafe {
                f(
                    app,
                    cmd,
                    proc_attrs,
                    thread_attrs,
                    inherit,
                    flags,
                    env,
                    cwd,
                    si,
                    pi,
                )
            };
        }
        // SAFETY: fallback to direct Win32 import.
        unsafe {
            CreateProcessW(
                app,
                cmd,
                proc_attrs,
                thread_attrs,
                inherit,
                flags,
                env,
                cwd,
                si,
                pi,
            )
        }
    }

    unsafe extern "system" fn hook_terminate_process(proc: *mut c_void, code: u32) -> i32 {
        if ACTIVE_COUNT.load(Ordering::Acquire) > 0 {
            let key = proc as usize;
            let map = sessions().lock().unwrap_or_else(|e| e.into_inner());
            if let Some(sess) = map.get(&key) {
                sess.stop.store(true, Ordering::Release);
                if !sess.exited.swap(true, Ordering::AcqRel) {
                    sess.exit_code.store(code, Ordering::Release);
                }
                // SAFETY: `proc` is our live manual-reset event handle while in `map`.
                unsafe {
                    let _ = SetEvent(proc);
                }
                return 1;
            }
        }
        let orig = ORIG_TERMINATE_PROCESS.load(Ordering::Acquire);
        if orig != 0 {
            // SAFETY: original `TerminateProcess` pointer saved from IAT.
            let f: TerminateProcessFn = unsafe { std::mem::transmute(orig) };
            return unsafe { f(proc, code) };
        }
        // SAFETY: direct Win32 fallback.
        unsafe { TerminateProcess(proc, code) }
    }

    unsafe extern "system" fn hook_get_exit_code_process(proc: *mut c_void, code: *mut u32) -> i32 {
        if ACTIVE_COUNT.load(Ordering::Acquire) > 0 && !code.is_null() {
            let key = proc as usize;
            let map = sessions().lock().unwrap_or_else(|e| e.into_inner());
            if let Some(sess) = map.get(&key) {
                let val = if sess.exited.load(Ordering::Acquire) {
                    sess.exit_code.load(Ordering::Acquire)
                } else {
                    STILL_ACTIVE
                };
                // SAFETY: `code` verified non-null above.
                unsafe { *code = val };
                return 1;
            }
        }
        let orig = ORIG_GET_EXIT_CODE_PROCESS.load(Ordering::Acquire);
        if orig != 0 {
            // SAFETY: original `GetExitCodeProcess` pointer saved from IAT.
            let f: GetExitCodeProcessFn = unsafe { std::mem::transmute(orig) };
            return unsafe { f(proc, code) };
        }
        // SAFETY: direct Win32 fallback.
        unsafe { GetExitCodeProcess(proc, code) }
    }

    unsafe extern "system" fn hook_close_handle(handle: *mut c_void) -> i32 {
        if ACTIVE_COUNT.load(Ordering::Acquire) > 0 {
            let key = handle as usize;
            let mut map = sessions().lock().unwrap_or_else(|e| e.into_inner());
            if let Some(sess) = map.remove(&key) {
                sess.stop.store(true, Ordering::Release);
                ACTIVE_COUNT.store(map.len(), Ordering::Release);
            }
        }
        let orig = ORIG_CLOSE_HANDLE.load(Ordering::Acquire);
        if orig != 0 {
            // SAFETY: original `CloseHandle` pointer saved from IAT.
            let f: CloseHandleFn = unsafe { std::mem::transmute(orig) };
            return unsafe { f(handle) };
        }
        // SAFETY: direct Win32 fallback.
        unsafe { CloseHandle(handle) }
    }

    fn patch_slot(base: usize, rva: usize, orig_store: &AtomicUsize, replacement: usize) -> bool {
        let slot = (base + rva) as *mut usize;
        let mut old_prot = 0u32;
        // SAFETY: `slot` is an aligned 8-byte IAT entry inside the mapped plugin DLL.
        unsafe {
            if VirtualProtect(
                slot.cast(),
                size_of::<usize>(),
                PAGE_READWRITE,
                &raw mut old_prot,
            ) == 0
            {
                return false;
            }
            let current = *slot;
            if current != replacement {
                let _ =
                    orig_store.compare_exchange(0, current, Ordering::AcqRel, Ordering::Acquire);
                *slot = replacement;
            }
            let mut ignored = 0u32;
            let _ = VirtualProtect(slot.cast(), size_of::<usize>(), old_prot, &raw mut ignored);
        }
        true
    }

    /// Patches `CreateProcessW` / `TerminateProcess` / `GetExitCodeProcess` /
    /// `CloseHandle` ONLY in the given loaded plugin module's PE IAT.
    pub fn install_iat_hooks(hmod: *mut c_void) -> usize {
        if hmod.is_null() {
            return 0;
        }
        let base = hmod as usize;
        // Read SizeOfImage from PE32+ optional header (offset 56 inside optional header).
        // SAFETY: `hmod` is a live module handle returned by `LoadLibraryExW`.
        let hdr = unsafe { std::slice::from_raw_parts(base as *const u8, 0x1000) };
        let Some(pe) = read_u32_le(hdr, 0x3C).map(|v| v as usize) else {
            return 0;
        };
        if hdr.get(pe..pe + 4) != Some(b"PE\0\0") || read_u16_le(hdr, pe + 24) != Some(0x020B) {
            return 0;
        }
        let Some(img_size) = read_u32_le(hdr, pe + 24 + 56).map(|v| v as usize) else {
            return 0;
        };
        if img_size < 0x1000 || img_size > 256 * 1024 * 1024 {
            return 0;
        }
        // SAFETY: `base..base + img_size` is the mapped image of the loaded DLL.
        let image = unsafe { std::slice::from_raw_parts(base as *const u8, img_size) };
        let Ok(slots) = find_process_iat_slots(image) else {
            return 0;
        };

        let mut patched = 0usize;
        for slot in slots {
            let ok = match slot.func.as_str() {
                "CreateProcessW" => patch_slot(
                    base,
                    slot.iat_rva,
                    &ORIG_CREATE_PROCESS_W,
                    hook_create_process_w as *const () as usize,
                ),
                "TerminateProcess" => patch_slot(
                    base,
                    slot.iat_rva,
                    &ORIG_TERMINATE_PROCESS,
                    hook_terminate_process as *const () as usize,
                ),
                "GetExitCodeProcess" => patch_slot(
                    base,
                    slot.iat_rva,
                    &ORIG_GET_EXIT_CODE_PROCESS,
                    hook_get_exit_code_process as *const () as usize,
                ),
                "CloseHandle" => patch_slot(
                    base,
                    slot.iat_rva,
                    &ORIG_CLOSE_HANDLE,
                    hook_close_handle as *const () as usize,
                ),
                _ => false,
            };
            if ok {
                patched += 1;
            }
        }
        tracing::info!(patched, "mod_api_v4_nui_iat_hooks_installed");
        patched
    }

    /// Stops all active virtual NUI helper sessions and destroys the shared stage.
    pub fn shutdown() {
        if let Some(lock) = SESSIONS.get() {
            let map = lock.lock().unwrap_or_else(|e| e.into_inner());
            for (&h, sess) in map.iter() {
                sess.stop.store(true, Ordering::Release);
                if !sess.exited.swap(true, Ordering::AcqRel) {
                    sess.exit_code.store(0, Ordering::Release);
                }
                // SAFETY: `h` is a live event handle stored in `map`.
                unsafe {
                    let _ = SetEvent(h as *mut c_void);
                }
            }
        }
        let mut stage = winmac_gpu::nui_stage::global()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        stage.destroy();
    }
}

#[cfg(windows)]
pub use win_runtime::{install_iat_hooks, shutdown};

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::VecDeque;

    #[derive(Default)]
    struct TestStageBackend {
        started: usize,
        evals: Vec<String>,
        focus: Vec<(bool, bool)>,
        visible: Vec<bool>,
        rx: VecDeque<String>,
        destroyed: usize,
    }

    impl StageBackend for TestStageBackend {
        fn site_begin(&mut self, _host: &str, _csp: &str, _jquery: bool) -> bool {
            true
        }
        fn site_put_file(&mut self, _host: &str, _path: &str, _data: &[u8]) -> bool {
            true
        }
        fn site_remove(&mut self, _host: Option<&str>) -> bool {
            true
        }
        fn stage_start(&mut self, _url: &str, _bridge_js: &str, _start_hidden: bool) -> bool {
            self.started += 1;
            true
        }
        fn set_visible(&mut self, visible: bool) -> bool {
            self.visible.push(visible);
            true
        }
        fn set_focus(&mut self, cursor: bool, keyboard: bool) -> bool {
            self.focus.push((cursor, keyboard));
            true
        }
        fn eval_js(&mut self, js: &str) -> bool {
            self.evals.push(js.to_owned());
            true
        }
        fn poll_message(&mut self, buf: &mut [u8]) -> Option<usize> {
            let msg = self.rx.pop_front()?;
            let n = msg.len().min(buf.len());
            buf[..n].copy_from_slice(&msg.as_bytes()[..n]);
            Some(n)
        }
        fn destroy(&mut self) -> bool {
            self.destroyed += 1;
            true
        }
    }

    #[test]
    fn json_parser_roundtrips_escapes_surrogates_and_numbers() {
        let src = r#"{"op":"msg","id":9007199254740991,"ok":true,"n":null,"f":-3.25e1,"s":"hi\n\"\\/\u0041\uD83D\uDE00","arr":[1,false,{}]}"#;
        let v = parse_json(src).expect("valid json");
        assert_eq!(v.get("op").and_then(JsonValue::as_str), Some("msg"));
        assert_eq!(
            v.get("id").and_then(JsonValue::as_u64),
            Some(9_007_199_254_740_991)
        );
        assert_eq!(v.get("ok").and_then(JsonValue::as_bool), Some(true));
        assert_eq!(v.get("s").and_then(JsonValue::as_str), Some("hi\n\"\\/A😀"));
        let re = parse_json(&v.to_json_string()).expect("re-parse");
        assert_eq!(v, re);
        assert!(parse_json("{bad").is_err());
    }

    #[test]
    fn base64_and_wire_framing_roundtrip() {
        assert_eq!(decode_base64("SGVsbG8h").unwrap(), b"Hello!");
        assert_eq!(decode_base64("YQ==").unwrap(), b"a");
        assert_eq!(decode_base64("YWI=").unwrap(), b"ab");
        assert!(decode_base64("!!!").is_err());

        let mut wire = Vec::new();
        write_raw_frame(&mut wire, br#"{"op":"ping","n":42}"#, MAX_EVENT).unwrap();
        assert!(read_frame(&mut wire.as_slice(), 4).is_err());
        let decoded = read_frame(&mut wire.as_slice(), MAX_FRAME).unwrap();
        assert_eq!(decoded.get("op").and_then(JsonValue::as_str), Some("ping"));
        assert_eq!(decoded.get("n").and_then(JsonValue::as_u64), Some(42));
    }

    #[test]
    fn detects_sixm_nui_host_and_probe_flag() {
        assert!(is_sixm_nui_host_command(
            Some(r"C:\Temp\sixm-nui-abc\sixm-nui-host.exe"),
            None
        ));
        assert!(is_sixm_nui_host_command(
            None,
            Some(r#""Z:\tmp\SIXM-NUI-HOST.EXE" --game-pid 1234 --probe"#)
        ));
        assert!(has_probe_flag(Some(
            r#""Z:\tmp\sixm-nui-host.exe" --game-pid 1234 --probe"#
        )));
        assert!(!has_probe_flag(Some(
            r#""Z:\tmp\sixm-nui-host.exe" --game-pid 1234"#
        )));
        assert!(!is_sixm_nui_host_command(
            Some("cmd.exe"),
            Some("cmd.exe /c dir")
        ));
    }

    #[test]
    fn end_to_end_fastermp_wire_protocol_flow_is_lazy_and_clean() {
        let mut stage = NuiStage::new(TestStageBackend::default());
        let mut dispatch = SessionDispatch::default();
        let mut out_frames: Vec<String> = Vec::new();
        let push_frame = |out: &mut Vec<String>, bytes: &[u8]| -> io::Result<()> {
            out.push(String::from_utf8_lossy(bytes).into_owned());
            Ok(())
        };

        // 1. Handshake announces native non-captured stage WITHOUT creating WKWebView.
        dispatch
            .emit_handshake(&mut |b| push_frame(&mut out_frames, b))
            .unwrap();
        assert_eq!(
            out_frames,
            vec![r#"{"op":"stage","ok":true,"gen":1,"capture":false}"#]
        );
        assert!(!stage.is_webview_live());
        out_frames.clear();

        // 2. Mount KiwiRP welcome page -> lazily instantiates stage.
        let mount_cmd = parse_json(
            r#"{"op":"mount","name":"welcome","gen":1,"entry":"index.html","files":{"index.html":"PGgxPktpd2lSUDwvaDE+"},"hidden":false,"pinned":false}"#,
        )
        .unwrap();
        dispatch
            .handle_command(&mount_cmd, &mut stage, &mut |b| {
                push_frame(&mut out_frames, b)
            })
            .unwrap();
        assert!(stage.is_webview_live());
        assert_eq!(dispatch.mounted_count(), 1);
        assert!(out_frames.is_empty());

        // 3. Stage becomes ready, resource sends ready + NUI callback.
        stage
            .backend_mut_for_test()
            .rx
            .push_back(r#"{"op":"stage_ready","gen":1}"#.into());
        stage
            .backend_mut_for_test()
            .rx
            .push_back(r#"{"op":"ready","name":"welcome","gen":1}"#.into());
        stage.backend_mut_for_test().rx.push_back(
            r#"{"op":"call","name":"welcome","gen":1,"id":1,"route":"close","data":{"ok":true}}"#
                .into(),
        );
        dispatch
            .pump_events(&mut stage, &mut |b| push_frame(&mut out_frames, b))
            .unwrap();
        assert_eq!(out_frames.len(), 2);
        assert!(out_frames[0].contains("\"op\":\"ready\""));
        assert!(out_frames[1].contains("\"route\":\"close\""));
        out_frames.clear();

        // 4. Send msg, reply, focus, visibility, rect, then teardown.
        for raw in [
            r#"{"op":"msg","name":"welcome","data":{"action":"open"}}"#,
            r#"{"op":"reply","name":"welcome","gen":1,"id":1,"data":{"closed":true}}"#,
            r#"{"op":"focus","name":"welcome","key":true,"cursor":true}"#,
            r#"{"op":"rect","name":"welcome","value":[0.1,0.1,0.8,0.8],"pinned":true}"#,
            r#"{"op":"visibility","name":"welcome","value":false}"#,
        ] {
            let cmd = parse_json(raw).unwrap();
            dispatch
                .handle_command(&cmd, &mut stage, &mut |b| push_frame(&mut out_frames, b))
                .unwrap();
        }
        dispatch.teardown(&mut stage);
        assert!(!stage.is_webview_live());
        assert_eq!(dispatch.mounted_count(), 0);
    }

    #[test]
    fn finds_process_iat_slots_in_synthetic_pe32plus_image() {
        let mut img = vec![0u8; 0x1000];
        img[0..2].copy_from_slice(b"MZ");
        img[0x3C..0x40].copy_from_slice(&0x80u32.to_le_bytes());
        let pe = 0x80usize;
        img[pe..pe + 4].copy_from_slice(b"PE\0\0");
        let opt = pe + 24;
        img[opt..opt + 2].copy_from_slice(&0x020Bu16.to_le_bytes());
        // Import directory DataDirectory[1] at RVA 0x400, size 40 (1 descriptor + null).
        img[opt + 112 + 8..opt + 112 + 12].copy_from_slice(&0x400u32.to_le_bytes());
        img[opt + 112 + 12..opt + 112 + 16].copy_from_slice(&40u32.to_le_bytes());

        // Descriptor 0: INT at 0x500, Name at 0x600 ("KERNEL32.dll"), IAT at 0x580.
        img[0x400..0x404].copy_from_slice(&0x500u32.to_le_bytes());
        img[0x40C..0x410].copy_from_slice(&0x600u32.to_le_bytes());
        img[0x410..0x414].copy_from_slice(&0x580u32.to_le_bytes());
        img[0x600..0x60D].copy_from_slice(b"KERNEL32.dll\0");

        let names = [
            (0x700usize, b"CreateProcessW\0".as_slice()),
            (0x720, b"GetExitCodeProcess\0"),
            (0x740, b"TerminateProcess\0"),
            (0x760, b"CloseHandle\0"),
            (0x780, b"Sleep\0"),
        ];
        for (i, (off, name)) in names.iter().enumerate() {
            img[0x500 + i * 8..0x500 + (i + 1) * 8].copy_from_slice(&(*off as u64).to_le_bytes());
            img[*off + 2..*off + 2 + name.len()].copy_from_slice(name);
        }

        let slots = find_process_iat_slots(&img).expect("valid PE32+");
        assert_eq!(
            slots,
            vec![
                IatSlot {
                    dll: "KERNEL32.dll".into(),
                    func: "CreateProcessW".into(),
                    iat_rva: 0x580,
                },
                IatSlot {
                    dll: "KERNEL32.dll".into(),
                    func: "GetExitCodeProcess".into(),
                    iat_rva: 0x588,
                },
                IatSlot {
                    dll: "KERNEL32.dll".into(),
                    func: "TerminateProcess".into(),
                    iat_rva: 0x590,
                },
                IatSlot {
                    dll: "KERNEL32.dll".into(),
                    func: "CloseHandle".into(),
                    iat_rva: 0x598,
                },
            ]
        );
    }
}

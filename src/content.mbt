// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// JSON Schema §8 content vocabulary: `contentEncoding` (`base64`, `base64url`,
// `quoted-printable`), `contentMediaType` (`application/json`), recursive
// `contentSchema` validation, and the open `ContentDecoder` seam.

///|
/// A custom decoder for `contentEncoding` strings plugged in from outside this
/// library.
pub(open) trait ContentDecoder {
  /// Decode `text` into raw bytes, or return `None` if `text` is malformed.
  fn decode(Self, text : String) -> Bytes?
}

///|
/// Custom `contentEncoding` decoders keyed by lowercase encoding name.
struct ContentRegistry {
  held : Map[String, &ContentDecoder]
}

///|
/// An empty content decoder registry (built-in `base64`, `base64url`, and
/// `quoted-printable` remain available automatically).
pub fn ContentRegistry::new() -> ContentRegistry {
  { held: Map::Map([]), }
}

///|
/// Empty default content decoder registry preset.
pub let content_registry : ContentRegistry = ContentRegistry::new()

///|
/// Register a custom [`ContentDecoder`] under `encoding` (matched
/// case-insensitively).
pub fn ContentRegistry::register(
  self : ContentRegistry,
  encoding : String,
  decoder : &ContentDecoder,
) -> Unit {
  self.held[lower(encoding)] = decoder
}

///|
/// Look up a custom [`ContentDecoder`] by `encoding` name.
pub fn ContentRegistry::get(
  self : ContentRegistry,
  encoding : String,
) -> &ContentDecoder? {
  self.held.get(lower(encoding))
}

///|
/// Decode `text` using a custom or built-in `contentEncoding`.
fn Schema::decode_encoding(
  self : Schema,
  encoding : String,
  text : String,
) -> Bytes?? {
  let key = lower(encoding)
  match self.decoders.get(key) {
    Some(decoder) => Some(decoder.decode(text))
    None =>
      match key {
        "base64" => Some(decode_base64(text, false))
        "base64url" => Some(decode_base64(text, true))
        "quoted-printable" => Some(decode_quoted_printable(text))
        _ => None
      }
  }
}

///|
/// Evaluate §8 `contentEncoding`, `contentMediaType`, and `contentSchema` on a
/// string instance when `self.asserts_content` is enabled.
fn Schema::check_content(
  self : Schema,
  members : Map[String, Json],
  keyword : String,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  kpath : String,
  sink : Array[OutputUnit]?,
) -> Bool {
  guard self.asserts_content else { return true }
  guard value is String(text) else { return true }
  match keyword {
    "contentEncoding" =>
      match schema {
        String(enc) =>
          match self.decode_encoding(enc, text) {
            Some(Some(_)) | None => true
            Some(None) => note(sink, at, kpath, "invalid " + enc + " encoding")
          }
        _ => true
      }
    "contentMediaType" =>
      match schema {
        String(media) =>
          match self.decode_payload_text(members, text) {
            PayloadOk(payload) =>
              if is_json_media_type(media) {
                let parsed = Some(@json.loads(payload[:])) catch { _ => None }
                match parsed {
                  Some(_) => true
                  None => note(sink, at, kpath, "invalid " + media + " content")
                }
              } else {
                true
              }
            PayloadBadUtf8 =>
              note(sink, at, kpath, "invalid " + media + " content")
            PayloadSkipped => true
          }
        _ => true
      }
    "contentSchema" => {
      guard members.get("contentMediaType") is Some(String(media)) else {
        return true
      }
      guard is_json_media_type(media) else { return true }
      match self.decode_payload_text(members, text) {
        PayloadOk(payload) => {
          let parsed = @json.loads(payload[:]) catch { _ => return true }
          self.check(schema, here, parsed, at, kpath, sink, Marks::new())
        }
        PayloadBadUtf8 | PayloadSkipped => true
      }
    }
    _ => true
  }
}

///|
/// Boolean check for all §8 content keywords on `members` against a string
/// `text`, used by `moonschema/aot` to guarantee parity.
pub fn Schema::check_content_node(
  self : Schema,
  members : Map[String, Json],
  text : String,
) -> Bool {
  guard self.asserts_content else { return true }
  let val = Json::string(text)
  for kw in ["contentEncoding", "contentMediaType", "contentSchema"] {
    match members.get(kw) {
      Some(s) =>
        if !self.check_content(members, kw, s, self.base, val, "", "", None) {
          return false
        }
      None => ()
    }
  }
  true
}

///|
priv enum PayloadState {
  PayloadOk(String)
  PayloadBadUtf8
  PayloadSkipped
}

///|
fn Schema::decode_payload_text(
  self : Schema,
  members : Map[String, Json],
  text : String,
) -> PayloadState {
  match members.get("contentEncoding") {
    Some(String(enc)) =>
      match self.decode_encoding(enc, text) {
        Some(Some(bytes)) =>
          match decode_utf8(bytes) {
            Some(decoded) => PayloadOk(decoded)
            None => PayloadBadUtf8
          }
        Some(None) | None => PayloadSkipped
      }
    _ => PayloadOk(text)
  }
}

///|
fn is_json_media_type(media : String) -> Bool {
  let clean = strip_media_params(media)
  clean == "application/json" || clean.has_suffix("+json")
}

///|
fn strip_media_params(media : String) -> String {
  let view = media[:]
  let mut end = view.length()
  for i = 0; i < view.length(); i = i + 1 {
    if view[i] == ';' {
      end = i
      break
    }
  }
  let mut start = 0
  while start < end && (view[start] == ' ' || view[start] == '\t') {
    start = start + 1
  }
  while end > start && (view[end - 1] == ' ' || view[end - 1] == '\t') {
    end = end - 1
  }
  lower(view[start:end].to_owned())
}

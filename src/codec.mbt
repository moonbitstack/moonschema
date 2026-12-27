// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Pure RFC decoders backing §8 `contentEncoding` and `contentMediaType`:
// Base64 (RFC 4648 §4), Base64url (RFC 4648 §5), Quoted-Printable (RFC 2045
// §6.7), and strict UTF-8 decoding.

///|
/// Strict RFC 4648 Base64 (§4) and Base64url (§5) decoder.
fn decode_base64(text : String, url_safe : Bool) -> Bytes? {
  let view = text[:]
  let n = view.length()
  if n == 0 {
    return Some(Bytes::from_array([]))
  }
  let mut pad = 0
  let mut body_len = n
  while body_len > 0 && view[body_len - 1] == '=' {
    pad = pad + 1
    body_len = body_len - 1
  }
  if pad > 2 || (!url_safe && n % 4 != 0) || (url_safe && pad > 0 && n % 4 != 0) {
    return None
  }
  let rem = body_len % 4
  if rem == 1 || (pad == 1 && rem != 3) || (pad == 2 && rem != 2) {
    return None
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i + 4 <= body_len {
    let a = b64_val(view[i].to_int(), url_safe)
    let b = b64_val(view[i + 1].to_int(), url_safe)
    let c = b64_val(view[i + 2].to_int(), url_safe)
    let d = b64_val(view[i + 3].to_int(), url_safe)
    if a < 0 || b < 0 || c < 0 || d < 0 {
      return None
    }
    let triple = (a << 18) | (b << 12) | (c << 6) | d
    out.push(((triple >> 16) & 0xFF).to_byte())
    out.push(((triple >> 8) & 0xFF).to_byte())
    out.push((triple & 0xFF).to_byte())
    i = i + 4
  }
  if rem == 2 {
    let a = b64_val(view[i].to_int(), url_safe)
    let b = b64_val(view[i + 1].to_int(), url_safe)
    if a < 0 || b < 0 || (b & 0x0F) != 0 {
      return None
    }
    out.push(((a << 2) | (b >> 4)).to_byte())
  } else if rem == 3 {
    let a = b64_val(view[i].to_int(), url_safe)
    let b = b64_val(view[i + 1].to_int(), url_safe)
    let c = b64_val(view[i + 2].to_int(), url_safe)
    if a < 0 || b < 0 || c < 0 || (c & 0x03) != 0 {
      return None
    }
    out.push(((a << 2) | (b >> 4)).to_byte())
    out.push((((b & 0x0F) << 4) | (c >> 2)).to_byte())
  }
  Some(Bytes::from_array(out))
}

///|
fn b64_val(code : Int32, url_safe : Bool) -> Int32 {
  if code >= 0x41 && code <= 0x5A {
    code - 0x41
  } else if code >= 0x61 && code <= 0x7A {
    code - 0x61 + 26
  } else if code >= 0x30 && code <= 0x39 {
    code - 0x30 + 52
  } else if !url_safe && code == 0x2B {
    62
  } else if !url_safe && code == 0x2F {
    63
  } else if url_safe && code == 0x2D {
    62
  } else if url_safe && code == 0x5F {
    63
  } else {
    -1
  }
}

///|
/// RFC 2045 §6.7 Quoted-Printable decoder.
fn decode_quoted_printable(text : String) -> Bytes? {
  let view = text[:]
  let n = view.length()
  let out : Array[Byte] = []
  let mut i = 0
  while i < n {
    let code = view[i].to_int()
    if code == 0x3D {
      if i + 2 < n && view[i + 1] == '\r' && view[i + 2] == '\n' {
        i = i + 3
        continue
      }
      if i + 1 < n && view[i + 1] == '\n' {
        i = i + 2
        continue
      }
      guard i + 2 < n else { return None }
      let hi = hex_value(view[i + 1].to_int())
      let lo = hex_value(view[i + 2].to_int())
      guard hi >= 0 && lo >= 0 else { return None }
      out.push(((hi << 4) | lo).to_byte())
      i = i + 3
    } else if (code >= 0x20 && code <= 0x7E) ||
      code == 0x09 ||
      code == 0x0A ||
      code == 0x0D {
      out.push(code.to_byte())
      i = i + 1
    } else {
      return None
    }
  }
  Some(Bytes::from_array(out))
}

///|
/// Strict UTF-8 decoder rejecting overlongs, surrogates, and truncated sequences.
fn decode_utf8(bytes : Bytes) -> String? {
  let n = bytes.length()
  let out = StringBuilder()
  let mut i = 0
  while i < n {
    let b0 = bytes[i].to_int()
    if b0 < 0x80 {
      out.write_char(b0.unsafe_to_char())
      i = i + 1
    } else if b0 >= 0xC2 && b0 <= 0xDF {
      guard i + 1 < n else { return None }
      let b1 = bytes[i + 1].to_int()
      guard (b1 & 0xC0) == 0x80 else { return None }
      out.write_char((((b0 & 0x1F) << 6) | (b1 & 0x3F)).unsafe_to_char())
      i = i + 2
    } else if b0 >= 0xE0 && b0 <= 0xEF {
      guard i + 2 < n else { return None }
      let b1 = bytes[i + 1].to_int()
      let b2 = bytes[i + 2].to_int()
      guard (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 else { return None }
      let cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F)
      guard cp >= 0x800 && !(cp >= 0xD800 && cp <= 0xDFFF) else { return None }
      out.write_char(cp.unsafe_to_char())
      i = i + 3
    } else if b0 >= 0xF0 && b0 <= 0xF4 {
      guard i + 3 < n else { return None }
      let b1 = bytes[i + 1].to_int()
      let b2 = bytes[i + 2].to_int()
      let b3 = bytes[i + 3].to_int()
      guard (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 else {
        return None
      }
      let cp = ((b0 & 0x07) << 18) |
        ((b1 & 0x3F) << 12) |
        ((b2 & 0x3F) << 6) |
        (b3 & 0x3F)
      guard cp >= 0x10000 && cp <= 0x10FFFF else { return None }
      out.write_char(cp.unsafe_to_char())
      i = i + 4
    } else {
      return None
    }
  }
  Some(out.to_string())
}

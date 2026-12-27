// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The mailbox formats (`email` and `idn-email`), RFC 5321 and RFC 6531.

///|
/// An RFC 5321 mailbox: `local@domain`, where the local part is a dot-separated
/// run of atoms or one quoted string, and the domain is a host name or an
/// address literal.
///
/// `reach` is the difference between `email` and `idn-email`: RFC 6531 widened
/// the local part to UTF-8 and left everything else alone.
fn is_email(text : String, reach : Reach) -> Bool {
  let view = text[:]
  let n = view.length()
  let at = match local_end(view, reach) {
    Some(found) => found
    None => return false
  }
  guard at < n && view[at] == '@' else { return false }
  let domain = view[at + 1:].to_owned()
  guard domain.length() > 0 else { return false }
  if domain[0] == '[' {
    guard domain[domain.length() - 1] == ']' else { return false }
    return is_address_literal(domain[1:domain.length() - 1].to_owned())
  }
  if reach is Ascii {
    is_hostname(domain)
  } else {
    is_idn_hostname(domain)
  }
}

///|
/// Where the local part ends, which is the `@` that separates it from the
/// domain — and not one inside a quoted string.
fn local_end(text : StringView, reach : Reach) -> Int32? {
  let n = text.length()
  guard n > 0 else { return None }
  if text[0] == '"' {
    return quoted_end(text, reach)
  }
  // A dot-atom: atoms joined by single dots, and no dot at either end.
  let mut i = 0
  while i < n {
    let start = i
    while i < n && is_atext(text[i].to_int(), reach) {
      i = i + 1
    }
    guard i > start else { return None }
    if i < n && text[i] == '.' {
      i = i + 1
      guard i < n else { return None }
    } else {
      break
    }
  }
  Some(i)
}

///|
/// The `@` that ends a quoted local part, the closing quote being part of it.
fn quoted_end(text : StringView, reach : Reach) -> Int32? {
  let n = text.length()
  let mut i = 1
  while i < n {
    let c = text[i]
    if c == '"' {
      return Some(i + 1)
    }
    if c == '\\' {
      // A quoted pair: the backslash and whatever it protects.
      guard i + 1 < n else { return None }
      guard quoted_pair_ok(text[i + 1].to_int(), reach) else { return None }
      i = i + 2
      continue
    }
    guard qtext_ok(c.to_int(), reach) else { return None }
    i = i + 1
  }
  None
}

///|
/// An RFC 5321 atom character, widened to UTF-8 by RFC 6531 when the format is
/// the international one.
fn is_atext(code : Int32, reach : Reach) -> Bool {
  if code > 0x7F {
    return reach is International
  }
  let alnum = (code >= 0x30 && code <= 0x39) ||
    (code >= 0x41 && code <= 0x5A) ||
    (code >= 0x61 && code <= 0x7A)
  if alnum {
    return true
  }
  match code {
    0x21
    | 0x23
    | 0x24
    | 0x25
    | 0x26
    | 0x27
    | 0x2A
    | 0x2B
    | 0x2D
    | 0x2F
    | 0x3D
    | 0x3F
    | 0x5E
    | 0x5F
    | 0x60
    | 0x7B
    | 0x7C
    | 0x7D
    | 0x7E => true
    _ => false
  }
}

///|
/// What may stand inside a quoted string: printable ASCII except the quote and
/// the backslash, which are the two the quoting exists for.
fn qtext_ok(code : Int32, reach : Reach) -> Bool {
  if code > 0x7F {
    return reach is International
  }
  (code >= 0x20 && code <= 0x21) ||
  (code >= 0x23 && code <= 0x5B) ||
  (code >= 0x5D && code <= 0x7E)
}

///|
fn quoted_pair_ok(code : Int32, reach : Reach) -> Bool {
  if code > 0x7F {
    return reach is International
  }
  (code >= 0x20 && code <= 0x7E) || code == 0x09
}

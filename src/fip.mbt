// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The IP address literal formats (`ipv4` and `ipv6`) and shared character
// helpers used by network and URI format validators.

///|
/// Which of the two spellings a format names: the ASCII one every resolver in
/// the world reads, or the international one that carries its own script.
priv enum Reach {
  Ascii
  International
}

///|
/// Whether a code point is in a table of inclusive ranges, by bisection.
fn in_ranges(ranges : Array[Int32], code : Int32) -> Bool {
  let mut low = 0
  let mut high = ranges.length() / 2 - 1
  while low <= high {
    let middle = (low + high) / 2
    let start = ranges[middle * 2]
    let end = ranges[middle * 2 + 1]
    if code < start {
      high = middle - 1
    } else if code > end {
      low = middle + 1
    } else {
      return true
    }
  }
  false
}

///|
fn in_span(code : Int32, low : Int32, high : Int32) -> Bool {
  code >= low && code <= high
}

///|
fn hex_value(code : Int32) -> Int32 {
  if code >= 0x30 && code <= 0x39 {
    code - 0x30
  } else if code >= 0x41 && code <= 0x46 {
    code - 0x41 + 10
  } else if code >= 0x61 && code <= 0x66 {
    code - 0x61 + 10
  } else {
    -1
  }
}

///|
/// An RFC 2673 dotted quad, as RFC 3986 §3.2.2 narrowed it: four decimal
/// octets, each 0 to 255, and no leading zero — a `010` is an octal spelling
/// some parsers honour, so it is not read here at all.
fn is_ipv4(text : String) -> Bool {
  let view = text[:]
  let mut i = 0
  for part = 0; part < 4; part = part + 1 {
    let start = i
    let mut value = 0
    while i < view.length() && digit_at(view, i) >= 0 {
      value = value * 10 + digit_at(view, i)
      i = i + 1
    }
    let width = i - start
    guard width > 0 && width <= 3 else { return false }
    guard value <= 255 else { return false }
    guard width == 1 || view[start] != '0' else { return false }
    if part < 3 {
      guard i < view.length() && view[i] == '.' else { return false }
      i = i + 1
    }
  }
  i == view.length()
}

///|
/// An RFC 4291 address: up to eight groups of one to four hexadecimal digits,
/// and at most one `::` standing for the groups left out.
fn is_ipv6(text : String) -> Bool {
  let view = text[:]
  let n = view.length()
  guard n > 0 else { return false }
  let mut i = 0
  let mut groups = 0
  let mut gap = false
  // A leading `::` is the elision, and `::` alone is the address of zeros.
  if view[0] == ':' {
    guard n > 1 && view[1] == ':' else { return false }
    gap = true
    i = 2
    if i == n {
      return true
    }
  }
  while i < n {
    let start = i
    let mut width = 0
    while i < n && hex_value(view[i].to_int()) >= 0 {
      i = i + 1
      width = width + 1
    }
    guard width > 0 else { return false }
    if i < n && view[i] == '.' {
      // What was read as hexadecimal is the first octet of an embedded IPv4
      // address, which stands for the last two groups.
      guard is_ipv4(view[start:].to_owned()) else { return false }
      groups = groups + 2
      i = n
      break
    }
    guard width <= 4 else { return false }
    groups = groups + 1
    if i == n {
      break
    }
    guard view[i] == ':' else { return false }
    if i + 1 < n && view[i + 1] == ':' {
      guard !gap else { return false }
      gap = true
      i = i + 2
      if i == n {
        break
      }
    } else {
      i = i + 1
      guard i < n else { return false }
    }
  }
  // The elision stands for at least one group, so it cannot be there when all
  // eight are written out.
  if gap {
    groups < 8
  } else {
    groups == 8
  }
}

///|
/// The inside of an RFC 5321 address literal: an IPv4 address, or `IPv6:` and
/// one. Nothing else, which is what rules out `[1.2.3]` and the narrative forms
/// the standard once allowed.
fn is_address_literal(inner : String) -> Bool {
  if inner.length() >= 5 && lower(inner[0:5].to_owned()) == "ipv6:" {
    return is_ipv6(inner[5:].to_owned())
  }
  is_ipv4(inner)
}

///|
fn lower(text : String) -> String {
  let out = StringBuilder()
  for c in text {
    let code = c.to_int()
    if code >= 0x41 && code <= 0x5A {
      out.write_char((code + 0x20).unsafe_to_char())
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

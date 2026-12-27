// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Scalar assertions: `type`, `enum`/`const` equality, numeric bounds and
// `multipleOf`, string length (`CodePoints` / `Graphemes` / `Utf8Bytes`), and
// ECMA-262 regular expression matching.

///|
/// `type`, which is one name or a list of them.
fn Schema::check_type(
  self : Schema,
  schema : Json,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
) -> Bool {
  ignore(self)
  match schema {
    String(name) =>
      if is_type(value, name) {
        true
      } else {
        note(sink, at, spath, "not of type " + name)
      }
    Array(names) => {
      for name in names {
        if name is String(text) && is_type(value, text) {
          return true
        }
      }
      note(sink, at, spath, "not of any allowed type")
    }
    _ => true
  }
}

///|
/// `maximum` and `minimum`, and the flag draft-04 wrote beside them.
///
/// Before draft-06, `exclusiveMaximum` was a boolean that made `maximum`
/// exclusive; from draft-06 it is a number and stands on its own.
fn Schema::check_bound(
  self : Schema,
  members : Map[String, Json],
  schema : Json,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  upper : Bool,
) -> Bool {
  guard schema is Number(limit, ..) && value is Number(number, ..) else {
    return true
  }
  let exclusive = self.draft == Draft4 &&
    members.get(if upper { "exclusiveMaximum" } else { "exclusiveMinimum" })
    is Some(True)
  let ok = if upper {
    if exclusive {
      number < limit
    } else {
      number <= limit
    }
  } else if exclusive {
    number > limit
  } else {
    number >= limit
  }
  if ok {
    true
  } else {
    note(
      sink,
      at,
      spath,
      if upper {
        "above the maximum"
      } else {
        "below the minimum"
      },
    )
  }
}

///|
/// `maxLength` and `minLength`, measured under `self.config.length_mode`.
fn Schema::check_length(
  self : Schema,
  schema : Json,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  upper : Bool,
) -> Bool {
  guard schema is Number(limit, ..) && value is String(text) else {
    return true
  }
  let len = measure_length(text, self.config.length_mode)
  if upper {
    if len <= limit.to_int() {
      true
    } else {
      note(sink, at, spath, "longer than allowed")
    }
  } else if len >= limit.to_int() {
    true
  } else {
    note(sink, at, spath, "shorter than allowed")
  }
}

///|
/// The name the specification gives this instance's type.
fn kind(value : Json) -> String {
  match value {
    Null => "null"
    True | False => "boolean"
    Number(_, ..) => "number"
    String(_) => "string"
    Array(_) => "array"
    Object(_) => "object"
  }
}

///|
/// Whether an instance is of the named type.
///
/// `integer` is a number with nothing after the decimal point, which is what
/// JSON leaves it as: `1.0` and `1` are the same number.
fn is_type(value : Json, name : String) -> Bool {
  match name {
    "integer" =>
      match value {
        Number(number, ..) =>
          number == number.floor() && number.is_inf() == false
        _ => false
      }
    _ => kind(value) == name
  }
}

///|
/// Whether two instances are the same JSON value (mathematical numeric equality
/// and order-independent object comparison), evaluated iteratively without stack
/// recursion.
fn same(left : Json, right : Json) -> Bool {
  let stack : Array[(Json, Json)] = [(left, right)]
  while stack.pop() is Some((l, r)) {
    match (l, r) {
      (Null, Null) => ()
      (True, True) => ()
      (False, False) => ()
      (Number(a, ..), Number(b, ..)) => if a != b { return false }
      (String(a), String(b)) => if a != b { return false }
      (Array(a), Array(b)) => {
        if a.length() != b.length() {
          return false
        }
        for i = 0; i < a.length(); i = i + 1 {
          stack.push((a[i], b[i]))
        }
      }
      (Object(a), Object(b)) => {
        if a.length() != b.length() {
          return false
        }
        for name, value in a {
          match b.get(name) {
            Some(other) => stack.push((value, other))
            None => return false
          }
        }
      }
      _ => return false
    }
  }
  true
}

///|
/// Whether `number` is a multiple of `divisor`.
///
/// The comparison allows the error a binary float carries: `0.0075` divided by
/// `0.0001` is `74.999999999999986`, and calling that not a multiple of the
/// other would be an artefact of the arithmetic rather than a fact about the
/// numbers.
fn multiple_of(number : Double, divisor : Double) -> Bool {
  if divisor == 0.0 {
    return false
  }
  let quotient = number / divisor
  if quotient.is_inf() {
    return false
  }
  let nearest = quotient.round()
  let scale = if quotient.abs() > 1.0 { quotient.abs() } else { 1.0 }
  (quotient - nearest).abs() <= 1.0e-9 * scale
}

///|
/// Measure `text` in the configured [`LengthMode`].
pub fn measure_length(text : String, mode : LengthMode) -> Int32 {
  match mode {
    CodePoints => code_points(text)
    Graphemes => grapheme_count(text)
    Utf8Bytes => utf8_bytes(text)
  }
}

///|
/// How many code points a string is, which is what a length is counted in by
/// default: an emoji is one character however many UTF-16 code units it takes.
fn code_points(text : String) -> Int32 {
  let mut count = 0
  for _ in text {
    count = count + 1
  }
  count
}

///|
/// Count Unicode UAX #29 extended grapheme clusters via `@moonucd/segment`.
fn grapheme_count(text : String) -> Int32 {
  let mut count = 0
  for _ in @segment.graphemes_iter(text[:]) {
    count = count + 1
  }
  count
}

///|
/// Count UTF-8 encoded byte length of `text`.
fn utf8_bytes(text : String) -> Int32 {
  let mut total = 0
  for c in text {
    let cp = c.to_int()
    if cp <= 0x7F {
      total = total + 1
    } else if cp <= 0x7FF {
      total = total + 2
    } else if cp <= 0xFFFF {
      total = total + 3
    } else {
      total = total + 4
    }
  }
  total
}

///|
/// Whether `text` holds a match for the ECMA-262 regular expression.
///
/// `pattern` searches rather than anchors (§6.3.3), so a match anywhere is a
/// match. A pattern the engine cannot read matches nothing: a schema's own
/// mistake should refuse instances rather than admit every one of them.
fn Schema::matches(self : Schema, expression : String, text : String) -> Bool {
  let read = match self.patterns.get(expression) {
    Some(read) => read
    None => {
      let read : @moonregex.Pattern? = Some(
        @moonregex.compile(
          expression,
          flags=@moonregex.unicode,
          dialect=@moonregex.ecma262,
        ),
      ) catch {
        _ => None
      }
      if self.config.max_regex_cache <= 0 ||
        self.patterns.length() < self.config.max_regex_cache {
        self.patterns[expression] = read
      }
      read
    }
  }
  match read {
    Some(regex) => (regex.search(text) catch { _ => None }) is Some(_)
    None => false
  }
}

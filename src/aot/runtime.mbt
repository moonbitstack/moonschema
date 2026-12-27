// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Self-contained pure MoonBit runtime helper templates embedded on demand by
// `CompiledSchema::to_mbt`.

///|
const HELPER_INT : String =
  #|fn __ms_is_int(n : Double) -> Bool {
  #|  n == n.floor() && !n.is_inf()
  #|}

///|
const HELPER_LEN : String =
  #|fn __ms_len(s : String) -> Int32 {
  #|  let mut c = 0
  #|  for _ in s {
  #|    c = c + 1
  #|  }
  #|  c
  #|}

///|
const HELPER_MUL : String =
  #|fn __ms_mul(n : Double, d : Double) -> Bool {
  #|  if d == 0.0 {
  #|    return false
  #|  }
  #|  let q = n / d
  #|  if q.is_inf() {
  #|    return false
  #|  }
  #|  let s = if q.abs() > 1.0 { q.abs() } else { 1.0 }
  #|  (q - q.round()).abs() <= 1.0e-9 * s
  #|}

///|
const HELPER_REGEX : String =
  #|fn __ms_regex(expr : String, text : String) -> Bool {
  #|  let pat = @moonregex.compile(expr, flags=@moonregex.unicode, dialect=@moonregex.ecma262) catch {
  #|    _ => return false
  #|  }
  #|  let found = pat.search(text) catch { _ => None }
  #|  found is Some(_)
  #|}

///|
const HELPER_SAME : String =
  #|fn __ms_same(a : Json, b : Json) -> Bool {
  #|  match (a, b) {
  #|    (Null, Null) | (True, True) | (False, False) => true
  #|    (Number(x, ..), Number(y, ..)) => x == y
  #|    (String(x), String(y)) => x == y
  #|    (Array(x), Array(y)) => {
  #|      if x.length() != y.length() {
  #|        return false
  #|      }
  #|      for i = 0; i < x.length(); i = i + 1 {
  #|        if !__ms_same(x[i], y[i]) {
  #|          return false
  #|        }
  #|      }
  #|      true
  #|    }
  #|    (Object(x), Object(y)) => {
  #|      if x.length() != y.length() {
  #|        return false
  #|      }
  #|      for k, v in x {
  #|        match y.get(k) {
  #|          Some(w) => if !__ms_same(v, w) { return false }
  #|          None => return false
  #|        }
  #|      }
  #|      true
  #|    }
  #|    _ => false
  #|  }
  #|}

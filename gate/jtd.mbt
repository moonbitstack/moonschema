// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// RFC 8927 JSON Type Definition (JTD) conformance gate: invalid schema
// rejection, exact `{ instancePath, schemaPath }` validation errors, and
// lossless `to_json_schema()` parity against `@moonschema.Schema`.

///|
let jtd_vectors : String = "jtd/vectors.json"

///|
fn measure_jtd() -> Tally {
  let tally = { passed: 0, failed: 0, first: [] }
  let text = @fs.read_file_to_string(jtd_vectors) catch {
    _ => {
      tally.failed = 1
      tally.first.push("no such file: " + jtd_vectors)
      return tally
    }
  }
  let doc = @json.loads(text) catch {
    _ => {
      tally.failed = 1
      tally.first.push(jtd_vectors + ": unreadable")
      return tally
    }
  }
  guard doc is Object(root) else {
    tally.failed = 1
    tally.first.push(jtd_vectors + ": not an object")
    return tally
  }
  let stated_invalid = match root.get("stated_invalid") {
    Some(Number(n, ..)) => n.to_int()
    _ => -1
  }
  let stated_valid = match root.get("stated_validation") {
    Some(Number(n, ..)) => n.to_int()
    _ => -1
  }
  let invalid_list = match root.get("invalid_schemas") {
    Some(Array(xs)) => xs
    _ => []
  }
  let val_list = match root.get("validation") {
    Some(Array(xs)) => xs
    _ => []
  }
  if invalid_list.length() != stated_invalid ||
    val_list.length() != stated_valid {
    tally.failed = tally.failed + 1
    tally.first.push("jtd vector count mismatch")
    return tally
  }
  for entry in invalid_list {
    guard entry is Object(one) else {
      tally.failed = tally.failed + 1
      continue
    }
    let name = text_of(one.get("name"))
    let schema = match one.get("schema") {
      Some(s) => s
      None => Json::null()
    }
    let rejected = try {
      @jtd.JtdSchema::new(schema) |> ignore
      false
    } catch {
      @jtd.InvalidSchema(..) => true
    }
    if rejected {
      tally.passed = tally.passed + 1
    } else {
      tally.failed = tally.failed + 1
      if tally.first.length() < 80 {
        tally.first.push("invalid_schema / " + name + ": unexpectedly accepted")
      }
    }
  }
  for entry in val_list {
    guard entry is Object(one) else {
      tally.failed = tally.failed + 1
      continue
    }
    let name = text_of(one.get("name"))
    let raw_schema = match one.get("schema") {
      Some(s) => s
      None => continue
    }
    let instance = match one.get("instance") {
      Some(v) => v
      None => Json::null()
    }
    let want_errs = match one.get("errors") {
      Some(Array(es)) => es
      _ => []
    }
    let compiled = @jtd.JtdSchema::new(raw_schema) catch {
      err => {
        tally.failed = tally.failed + 1
        if tally.first.length() < 80 {
          tally.first.push("jtd / " + name + ": schema refused: " + err.to_string())
        }
        continue
      }
    }
    let got_errs = compiled.validate(instance)
    let got_keys = got_errs.map(err_key)
    got_keys.sort()
    let want_keys = want_errs.map(json_err_key)
    want_keys.sort()
    let errs_match = got_keys == want_keys
    // Also verify lossless `to_json_schema()` boolean parity!
    let js_parity = try {
      let js = @moonschema.Schema::new(compiled.to_json_schema(), format=true)
      js.valid(instance) == (want_errs.length() == 0)
    } catch {
      _ => false
    }
    if errs_match && js_parity {
      tally.passed = tally.passed + 1
    } else {
      tally.failed = tally.failed + 1
      if tally.first.length() < 80 {
        tally.first.push(
          "jtd / " +
          name +
          ": errs_match=" +
          errs_match.to_string() +
          " js_parity=" +
          js_parity.to_string() +
          " got=" +
          got_keys.join(",") +
          " want=" +
          want_keys.join(","),
        )
      }
    }
  }
  tally
}

///|
fn err_key(e : @jtd.JtdError) -> String {
  e.instance_pointer() + "|" + e.schema_pointer()
}

///|
fn json_err_key(v : Json) -> String {
  guard v is Object(m) else { return "" }
  let ip = match m.get("instancePath") {
    Some(Array(xs)) => join_ptr(xs)
    _ => ""
  }
  let sp = match m.get("schemaPath") {
    Some(Array(xs)) => join_ptr(xs)
    _ => ""
  }
  ip + "|" + sp
}

///|
fn join_ptr(tokens : Array[Json]) -> String {
  let out = StringBuilder()
  for t in tokens {
    if t is String(s) {
      out.write_char('/')
      for c in s {
        match c {
          '~' => out.write_string("~0")
          '/' => out.write_string("~1")
          _ => out.write_char(c)
        }
      }
    }
  }
  out.to_string()
}

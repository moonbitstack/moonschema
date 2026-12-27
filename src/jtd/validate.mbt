// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Linear-time RFC 8927 JTD validation and `{ instance_path, schema_path }`
// error reporting.

///|
/// One RFC 8927 §3.2 validation error indicator.
#derive(Eq, Debug)
pub(all) struct JtdError {
  /// Unescaped path tokens pointing into the instance.
  instance_path : Array[String]
  /// Unescaped path tokens pointing into the schema.
  schema_path : Array[String]
}

///|
pub extend JtdError with Eq::{equal, not_equal}

///|
pub extend JtdError with Debug::{to_repr}

///|
/// Format `instance_path` as an RFC 6901 JSON Pointer string.
pub fn JtdError::instance_pointer(self : JtdError) -> String {
  tokens_to_pointer(self.instance_path)
}

///|
/// Format `schema_path` as an RFC 6901 JSON Pointer string.
pub fn JtdError::schema_pointer(self : JtdError) -> String {
  tokens_to_pointer(self.schema_path)
}

///|
pub impl Show for JtdError with fn output(self, logger) {
  logger.write_string(
    "JtdError(instance=" +
    self.instance_pointer() +
    ", schema=" +
    self.schema_pointer() +
    ")",
  )
}

///|
pub extend JtdError with Show::{output, to_string}

///|
pub impl ToJson for JtdError with fn to_json(self) {
  let out : Map[String, Json] = Map::Map([])
  out["instancePath"] = Json::array(
    self.instance_path.map(fn(s) { Json::string(s) }),
  )
  out["schemaPath"] = Json::array(
    self.schema_path.map(fn(s) { Json::string(s) }),
  )
  Json::object(out)
}

///|
pub extend JtdError with ToJson::{to_json}

///|
fn tokens_to_pointer(tokens : Array[String]) -> String {
  let mut out = ""
  for token in tokens {
    out = jtd_step(out, token)
  }
  out
}

///|
priv struct JtdState {
  schema : JtdSchema
  ipath : Array[String]
  spath : Array[String]
  max_depth : Int32
  max_errors : Int32
  errors : Array[JtdError]
}

///|
fn JtdState::full(self : JtdState) -> Bool {
  self.max_errors > 0 && self.errors.length() >= self.max_errors
}

///|
fn JtdState::push_err(self : JtdState) -> Unit {
  self.errors.push({
    instance_path: self.ipath.copy(),
    schema_path: self.spath.copy(),
  })
}

///|
/// Validate `instance` against this JTD schema and return all RFC 8927
/// `{ instance_path, schema_path }` errors (empty when valid).
pub fn JtdSchema::validate(
  self : JtdSchema,
  instance : Json,
  max_depth~ : Int32 = 512,
  max_errors~ : Int32 = 0,
) -> Array[JtdError] {
  let st : JtdState = {
    schema: self,
    ipath: [],
    spath: [],
    max_depth,
    max_errors,
    errors: [],
  }
  st.eval(self.root, instance, None, 0)
  st.errors
}

///|
/// Whether `instance` conforms to this JTD schema (stops on the first error).
pub fn JtdSchema::valid(
  self : JtdSchema,
  instance : Json,
  max_depth~ : Int32 = 512,
) -> Bool {
  self.validate(instance, max_depth~, max_errors=1).length() == 0
}

///|
fn JtdState::eval(
  self : JtdState,
  node : JtdNode,
  value : Json,
  parent_tag : String?,
  depth : Int32,
) -> Unit {
  if self.full() {
    return
  }
  if self.max_depth > 0 && depth > self.max_depth {
    self.push_err()
    return
  }
  if node.nullable && value is Null {
    return
  }
  match node.form {
    Empty => ()
    Ref(name) =>
      match self.schema.definitions.get(name) {
        Some(target) => {
          let sub : JtdState = {
            schema: self.schema,
            ipath: self.ipath,
            spath: ["definitions", name],
            max_depth: self.max_depth,
            max_errors: self.max_errors,
            errors: self.errors,
          }
          sub.eval(target, value, None, depth + 1)
        }
        None => {
          self.spath.push("ref")
          self.push_err()
          self.spath.pop() |> ignore
        }
      }
    Type(t) =>
      if !check_jtd_type(t, value) {
        self.spath.push("type")
        self.push_err()
        self.spath.pop() |> ignore
      }
    Enum(allowed) => {
      let ok = match value {
        String(s) => allowed.search_by(x => x == s) is Some(_)
        _ => false
      }
      if !ok {
        self.spath.push("enum")
        self.push_err()
        self.spath.pop() |> ignore
      }
    }
    Elements(sub) => {
      self.spath.push("elements")
      match value {
        Array(items) =>
          for i = 0; i < items.length(); i = i + 1 {
            if self.full() {
              break
            }
            self.ipath.push(i.to_string())
            self.eval(sub, items[i], None, depth + 1)
            self.ipath.pop() |> ignore
          }
        _ => self.push_err()
      }
      self.spath.pop() |> ignore
    }
    Properties(required~, optional~, additional~, has_required~) =>
      self.eval_props(
        required, optional, additional, has_required, value, parent_tag, depth,
      )
    Values(sub) => {
      self.spath.push("values")
      match value {
        Object(inst) =>
          for k, v in inst {
            if self.full() {
              break
            }
            self.ipath.push(k)
            self.eval(sub, v, None, depth + 1)
            self.ipath.pop() |> ignore
          }
        _ => self.push_err()
      }
      self.spath.pop() |> ignore
    }
    Discriminator(tag~, mapping~) => self.eval_disc(tag, mapping, value, depth)
  }
}

///|
fn JtdState::eval_props(
  self : JtdState,
  required : Map[String, JtdNode],
  optional : Map[String, JtdNode],
  additional : Bool,
  has_required : Bool,
  value : Json,
  parent_tag : String?,
  depth : Int32,
) -> Unit {
  guard value is Object(inst) else {
    self.spath.push(
      if has_required {
        "properties"
      } else {
        "optionalProperties"
      },
    )
    self.push_err()
    self.spath.pop() |> ignore
    return
  }
  for k, sub in required {
    if self.full() {
      break
    }
    self.spath.push("properties")
    self.spath.push(k)
    match inst.get(k) {
      Some(v) => {
        self.ipath.push(k)
        self.eval(sub, v, None, depth + 1)
        self.ipath.pop() |> ignore
      }
      None => self.push_err()
    }
    self.spath.pop() |> ignore
    self.spath.pop() |> ignore
  }
  for k, sub in optional {
    if self.full() {
      break
    }
    if inst.get(k) is Some(v) {
      self.spath.push("optionalProperties")
      self.spath.push(k)
      self.ipath.push(k)
      self.eval(sub, v, None, depth + 1)
      self.ipath.pop() |> ignore
      self.spath.pop() |> ignore
      self.spath.pop() |> ignore
    }
  }
  if !additional {
    for k, _ in inst {
      if self.full() {
        break
      }
      let is_tag = match parent_tag {
        Some(t) => k == t
        None => false
      }
      if !is_tag && required.get(k) is None && optional.get(k) is None {
        self.ipath.push(k)
        self.push_err()
        self.ipath.pop() |> ignore
      }
    }
  }
}

///|
fn JtdState::eval_disc(
  self : JtdState,
  tag : String,
  mapping : Map[String, JtdNode],
  value : Json,
  depth : Int32,
) -> Unit {
  guard value is Object(inst) else {
    self.spath.push("discriminator")
    self.push_err()
    self.spath.pop() |> ignore
    return
  }
  match inst.get(tag) {
    None => {
      self.spath.push("discriminator")
      self.push_err()
      self.spath.pop() |> ignore
    }
    Some(String(choice)) =>
      match mapping.get(choice) {
        Some(sub) => {
          self.spath.push("mapping")
          self.spath.push(choice)
          self.eval(sub, value, Some(tag), depth + 1)
          self.spath.pop() |> ignore
          self.spath.pop() |> ignore
        }
        None => {
          self.ipath.push(tag)
          self.spath.push("mapping")
          self.push_err()
          self.spath.pop() |> ignore
          self.ipath.pop() |> ignore
        }
      }
    Some(_) => {
      self.ipath.push(tag)
      self.spath.push("discriminator")
      self.push_err()
      self.spath.pop() |> ignore
      self.ipath.pop() |> ignore
    }
  }
}

///|
fn check_jtd_type(kind : JtdType, value : Json) -> Bool {
  match kind {
    Boolean => value is (True | False)
    String => value is String(_)
    Float32 | Float64 => value is Number(_, ..)
    Timestamp =>
      match value {
        String(text) => is_rfc3339_timestamp(text)
        _ => false
      }
    Int8 => int_in_range(value, -128.0, 127.0)
    Uint8 => int_in_range(value, 0.0, 255.0)
    Int16 => int_in_range(value, -32768.0, 32767.0)
    Uint16 => int_in_range(value, 0.0, 65535.0)
    Int32 => int_in_range(value, -2147483648.0, 2147483647.0)
    Uint32 => int_in_range(value, 0.0, 4294967295.0)
  }
}

///|
fn int_in_range(value : Json, lo : Double, hi : Double) -> Bool {
  match value {
    Number(n, ..) =>
      !n.is_inf() && !n.is_nan() && n == n.floor() && n >= lo && n <= hi
    _ => false
  }
}

// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Lossless conversion from RFC 8927 JTD to Draft 2020-12 JSON Schema, plus
// RFC 3339 timestamp validation used by JTD `type: "timestamp"`.

///|
/// Losslessly convert this JTD schema into a Draft 2020-12 JSON Schema `Json`
/// document.
pub fn JtdSchema::to_json_schema(self : JtdSchema) -> Json {
  let root_obj = match node_to_json_schema(self.root, None) {
    Object(m) => m
    other => {
      let m : Map[String, Json] = Map::Map([])
      m["allOf"] = Json::array([other])
      m
    }
  }
  root_obj["$schema"] = Json::string(
    "https://json-schema.org/draft/2020-12/schema",
  )
  if self.definitions.length() > 0 {
    let defs : Map[String, Json] = Map::Map([])
    for name, node in self.definitions {
      defs[name] = node_to_json_schema(node, None)
    }
    root_obj["$defs"] = Json::object(defs)
  }
  Json::object(root_obj)
}

///|
fn wrap_nullable(schema : Json, nullable : Bool) -> Json {
  if !nullable {
    return schema
  }
  let null_obj : Map[String, Json] = Map::Map([])
  null_obj["type"] = Json::string("null")
  let wrap : Map[String, Json] = Map::Map([])
  wrap["anyOf"] = Json::array([Json::object(null_obj), schema])
  Json::object(wrap)
}

///|
fn node_to_json_schema(node : JtdNode, disc_tag : (String, String)?) -> Json {
  let obj : Map[String, Json] = Map::Map([])
  match node.form {
    Empty => Json::object(obj)
    Ref(name) => {
      obj["$ref"] = Json::string("#/$defs" + jtd_step("", name))
      wrap_nullable(Json::object(obj), node.nullable)
    }
    Type(t) => {
      let (ty, bounds) : (String, (Double, Double)?) = match t {
        Boolean => ("boolean", None)
        String => ("string", None)
        Timestamp => ("string", None)
        Float32 | Float64 => ("number", None)
        Int8 => ("integer", Some((-128.0, 127.0)))
        Uint8 => ("integer", Some((0.0, 255.0)))
        Int16 => ("integer", Some((-32768.0, 32767.0)))
        Uint16 => ("integer", Some((0.0, 65535.0)))
        Int32 => ("integer", Some((-2147483648.0, 2147483647.0)))
        Uint32 => ("integer", Some((0.0, 4294967295.0)))
      }
      obj["type"] = if node.nullable {
        Json::array([Json::string(ty), Json::string("null")])
      } else {
        Json::string(ty)
      }
      if t == Timestamp {
        obj["format"] = Json::string("date-time")
      }
      if bounds is Some((lo, hi)) {
        obj["minimum"] = Json::number(lo)
        obj["maximum"] = Json::number(hi)
      }
      Json::object(obj)
    }
    Enum(vals) => {
      let arr = vals.map(fn(s) { Json::string(s) })
      if node.nullable {
        arr.push(Json::null())
      }
      obj["enum"] = Json::array(arr)
      Json::object(obj)
    }
    Elements(sub) => {
      obj["type"] = if node.nullable {
        Json::array([Json::string("array"), Json::string("null")])
      } else {
        Json::string("array")
      }
      obj["items"] = node_to_json_schema(sub, None)
      Json::object(obj)
    }
    Properties(required~, optional~, additional~, ..) => {
      obj["type"] = if node.nullable {
        Json::array([Json::string("object"), Json::string("null")])
      } else {
        Json::string("object")
      }
      let props : Map[String, Json] = Map::Map([])
      let req_arr : Array[Json] = []
      if disc_tag is Some((tag, val)) {
        let tag_schema : Map[String, Json] = Map::Map([])
        tag_schema["const"] = Json::string(val)
        props[tag] = Json::object(tag_schema)
        req_arr.push(Json::string(tag))
      }
      for k, sub in required {
        props[k] = node_to_json_schema(sub, None)
        req_arr.push(Json::string(k))
      }
      for k, sub in optional {
        props[k] = node_to_json_schema(sub, None)
      }
      if props.length() > 0 {
        obj["properties"] = Json::object(props)
      }
      if req_arr.length() > 0 {
        obj["required"] = Json::array(req_arr)
      }
      if !additional {
        obj["additionalProperties"] = Json::boolean(false)
      }
      Json::object(obj)
    }
    Values(sub) => {
      obj["type"] = if node.nullable {
        Json::array([Json::string("object"), Json::string("null")])
      } else {
        Json::string("object")
      }
      obj["additionalProperties"] = node_to_json_schema(sub, None)
      Json::object(obj)
    }
    Discriminator(tag~, mapping~) => {
      let branches : Array[Json] = []
      for key, sub in mapping {
        branches.push(node_to_json_schema(sub, Some((tag, key))))
      }
      obj["type"] = Json::string("object")
      obj["required"] = Json::array([Json::string(tag)])
      obj["oneOf"] = Json::array(branches)
      wrap_nullable(Json::object(obj), node.nullable)
    }
  }
}

///|
fn is_rfc3339_timestamp(text : String) -> Bool {
  let v = text[:]
  guard v.length() >= 20 else { return false }
  guard v[4] == '-' &&
    v[7] == '-' &&
    (v[10] == 'T' || v[10] == 't') &&
    v[13] == ':' &&
    v[16] == ':' else {
    return false
  }
  guard digits(v, 0, 4) is Some(year) &&
    digits(v, 5, 2) is Some(month) &&
    digits(v, 8, 2) is Some(day) &&
    digits(v, 11, 2) is Some(hour) &&
    digits(v, 14, 2) is Some(minute) &&
    digits(v, 17, 2) is Some(second) else {
    return false
  }
  let _ = @moondate.Date::new(year, month, day) catch { _ => return false }
  guard hour <= 23 && minute <= 59 && second <= 60 else { return false }
  let mut i = 19
  if i < v.length() && v[i] == '.' {
    i = i + 1
    let start = i
    while i < v.length() && v[i].to_int() >= 0x30 && v[i].to_int() <= 0x39 {
      i = i + 1
    }
    guard i > start else { return false }
  }
  guard i < v.length() else { return false }
  let offset = if v[i] == 'Z' || v[i] == 'z' {
    i = i + 1
    0
  } else if v[i] == '+' || v[i] == '-' {
    let neg = v[i] == '-'
    guard digits(v, i + 1, 2) is Some(oh) &&
      i + 3 < v.length() &&
      v[i + 3] == ':' &&
      digits(v, i + 4, 2) is Some(om) &&
      oh <= 23 &&
      om <= 59 else {
      return false
    }
    i = i + 6
    let span = oh * 3600 + om * 60
    if neg {
      -span
    } else {
      span
    }
  } else {
    return false
  }
  guard i == v.length() else { return false }
  if second == 60 {
    let utc = hour * 3600 + minute * 60 + 59 - offset
    let day_s = 24 * 3600
    let folded = (utc % day_s + day_s) % day_s
    folded / 60 == 23 * 60 + 59
  } else {
    true
  }
}

///|
fn digits(view : StringView, from : Int32, count : Int32) -> Int32? {
  guard from + count <= view.length() else { return None }
  let mut val = 0
  for i = 0; i < count; i = i + 1 {
    let c = view[from + i].to_int()
    if c < 0x30 || c > 0x39 {
      return None
    }
    val = val * 10 + (c - 0x30)
  }
  Some(val)
}

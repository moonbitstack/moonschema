// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Strict RFC 8927 §2.2 parser enforcing 8-form mutual exclusion and schema rules.

///|
fn parse_type_name(name : String) -> JtdType? {
  match name {
    "boolean" => Some(Boolean)
    "float32" => Some(Float32)
    "float64" => Some(Float64)
    "int8" => Some(Int8)
    "uint8" => Some(Uint8)
    "int16" => Some(Int16)
    "uint16" => Some(Uint16)
    "int32" => Some(Int32)
    "uint32" => Some(Uint32)
    "string" => Some(String)
    "timestamp" => Some(Timestamp)
    _ => None
  }
}

///|
fn jtd_step(path : String, token : String) -> String {
  let out = StringBuilder()
  out.write_string(path)
  out.write_char('/')
  for c in token {
    match c {
      '~' => out.write_string("~0")
      '/' => out.write_string("~1")
      _ => out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn parse_node(
  node : Json,
  is_root : Bool,
  path : String,
  depth : Int32,
  max_depth : Int32,
  defs : Map[String, JtdNode],
  refs : Array[(String, String)],
) -> JtdNode raise JtdRefused {
  if max_depth > 0 && depth > max_depth {
    raise InvalidSchema(at=path, why="maximum schema depth exceeded")
  }
  guard node is Object(members) else {
    raise InvalidSchema(at=path, why="schema must be an object")
  }
  let mut mask = 0
  let mut has_disc = false
  let mut has_map = false
  let mut has_add = false
  let mut has_props_any = false
  let mut nullable = false
  let mut metadata : Map[String, Json]? = None
  for k, v in members {
    match k {
      "definitions" => {
        if !is_root {
          raise InvalidSchema(
            at=jtd_step(path, k),
            why="definitions only allowed at root",
          )
        }
        guard v is Object(entries) else {
          raise InvalidSchema(
            at=jtd_step(path, k),
            why="definitions must be an object",
          )
        }
        for name, sub in entries {
          let dp = jtd_step(jtd_step(path, "definitions"), name)
          defs[name] = parse_node(
            sub,
            false,
            dp,
            depth + 1,
            max_depth,
            defs,
            refs,
          )
        }
      }
      "metadata" =>
        match v {
          Object(meta) => metadata = Some(meta)
          _ =>
            raise InvalidSchema(
              at=jtd_step(path, k),
              why="metadata must be an object",
            )
        }
      "nullable" =>
        match v {
          True => nullable = true
          False => nullable = false
          _ =>
            raise InvalidSchema(
              at=jtd_step(path, k),
              why="nullable must be a boolean",
            )
        }
      "ref" => mask = mask | 1
      "type" => mask = mask | 2
      "enum" => mask = mask | 4
      "elements" => mask = mask | 8
      "properties" | "optionalProperties" => {
        mask = mask | 16
        has_props_any = true
      }
      "additionalProperties" => {
        mask = mask | 16
        has_add = true
      }
      "values" => mask = mask | 32
      "discriminator" => {
        mask = mask | 64
        has_disc = true
      }
      "mapping" => {
        mask = mask | 64
        has_map = true
      }
      _ =>
        raise InvalidSchema(
          at=jtd_step(path, k),
          why="unknown JTD keyword: " + k,
        )
    }
  }
  if mask != 0 && (mask & (mask - 1)) != 0 {
    raise InvalidSchema(at=path, why="schema mixes mutually exclusive forms")
  }
  if has_add && !has_props_any {
    raise InvalidSchema(
      at=jtd_step(path, "additionalProperties"),
      why="additionalProperties requires properties or optionalProperties",
    )
  }
  if has_disc != has_map {
    raise InvalidSchema(
      at=path,
      why="discriminator and mapping must appear together",
    )
  }
  let form = parse_form(mask, members, path, depth, max_depth, defs, refs)
  { form, nullable, metadata, }
}

///|
fn parse_form(
  mask : Int32,
  members : Map[String, Json],
  path : String,
  depth : Int32,
  max_depth : Int32,
  defs : Map[String, JtdNode],
  refs : Array[(String, String)],
) -> JtdForm raise JtdRefused {
  match mask {
    0 => Empty
    1 =>
      match members.get("ref") {
        Some(String(name)) => {
          refs.push((jtd_step(path, "ref"), name))
          Ref(name)
        }
        _ =>
          raise InvalidSchema(
            at=jtd_step(path, "ref"),
            why="ref must be a string",
          )
      }
    2 =>
      match members.get("type") {
        Some(String(name)) =>
          match parse_type_name(name) {
            Some(t) => Type(t)
            None =>
              raise InvalidSchema(
                at=jtd_step(path, "type"),
                why="unknown JTD type: " + name,
              )
          }
        _ =>
          raise InvalidSchema(
            at=jtd_step(path, "type"),
            why="type must be a string",
          )
      }
    4 => parse_enum_form(members, path)
    8 =>
      match members.get("elements") {
        Some(sub) =>
          Elements(
            parse_node(
              sub,
              false,
              jtd_step(path, "elements"),
              depth + 1,
              max_depth,
              defs,
              refs,
            ),
          )
        None => Empty
      }
    16 => parse_props_form(members, path, depth, max_depth, defs, refs)
    32 =>
      match members.get("values") {
        Some(sub) =>
          Values(
            parse_node(
              sub,
              false,
              jtd_step(path, "values"),
              depth + 1,
              max_depth,
              defs,
              refs,
            ),
          )
        None => Empty
      }
    64 => parse_disc_form(members, path, depth, max_depth, defs, refs)
    _ => raise InvalidSchema(at=path, why="invalid JTD form")
  }
}

///|
fn parse_enum_form(
  members : Map[String, Json],
  path : String,
) -> JtdForm raise JtdRefused {
  let ep = jtd_step(path, "enum")
  guard members.get("enum") is Some(Array(items)) else {
    raise InvalidSchema(at=ep, why="enum must be an array")
  }
  if items.length() == 0 {
    raise InvalidSchema(at=ep, why="enum must be non-empty")
  }
  let seen : Set[String] = Set::Set([])
  let out : Array[String] = []
  for item in items {
    guard item is String(s) else {
      raise InvalidSchema(at=ep, why="enum values must be strings")
    }
    if seen.contains(s) {
      raise InvalidSchema(at=ep, why="duplicate enum value: " + s)
    }
    seen.insert(s)
    out.push(s)
  }
  Enum(out)
}

///|
fn parse_props_form(
  members : Map[String, Json],
  path : String,
  depth : Int32,
  max_depth : Int32,
  defs : Map[String, JtdNode],
  refs : Array[(String, String)],
) -> JtdForm raise JtdRefused {
  let req : Map[String, JtdNode] = Map::Map([])
  let opt : Map[String, JtdNode] = Map::Map([])
  let mut has_required = false
  if members.get("properties") is Some(pv) {
    has_required = true
    guard pv is Object(map) else {
      raise InvalidSchema(
        at=jtd_step(path, "properties"),
        why="properties must be an object",
      )
    }
    for k, sub in map {
      let kp = jtd_step(jtd_step(path, "properties"), k)
      req[k] = parse_node(sub, false, kp, depth + 1, max_depth, defs, refs)
    }
  }
  if members.get("optionalProperties") is Some(ov) {
    guard ov is Object(map) else {
      raise InvalidSchema(
        at=jtd_step(path, "optionalProperties"),
        why="optionalProperties must be an object",
      )
    }
    for k, sub in map {
      let kp = jtd_step(jtd_step(path, "optionalProperties"), k)
      if req.get(k) is Some(_) {
        raise InvalidSchema(
          at=kp,
          why="property appears in both properties and optionalProperties: " + k,
        )
      }
      opt[k] = parse_node(sub, false, kp, depth + 1, max_depth, defs, refs)
    }
  }
  let additional = match members.get("additionalProperties") {
    None | Some(False) => false
    Some(True) => true
    _ =>
      raise InvalidSchema(
        at=jtd_step(path, "additionalProperties"),
        why="additionalProperties must be a boolean",
      )
  }
  Properties(required=req, optional=opt, additional~, has_required~)
}

///|
fn parse_disc_form(
  members : Map[String, Json],
  path : String,
  depth : Int32,
  max_depth : Int32,
  defs : Map[String, JtdNode],
  refs : Array[(String, String)],
) -> JtdForm raise JtdRefused {
  let tag = match members.get("discriminator") {
    Some(String(s)) => s
    _ =>
      raise InvalidSchema(
        at=jtd_step(path, "discriminator"),
        why="discriminator must be a string",
      )
  }
  let raw_map = match members.get("mapping") {
    Some(Object(m)) => m
    _ =>
      raise InvalidSchema(
        at=jtd_step(path, "mapping"),
        why="mapping must be an object",
      )
  }
  let mapping : Map[String, JtdNode] = Map::Map([])
  for k, sub in raw_map {
    let mp = jtd_step(jtd_step(path, "mapping"), k)
    let parsed = parse_node(sub, false, mp, depth + 1, max_depth, defs, refs)
    if parsed.nullable {
      raise InvalidSchema(at=mp, why="mapping schema must not be nullable")
    }
    match parsed.form {
      Properties(required~, optional~, ..) =>
        if required.get(tag) is Some(_) || optional.get(tag) is Some(_) {
          raise InvalidSchema(
            at=mp,
            why="mapping schema must not redefine discriminator property: " +
              tag,
          )
        }
      _ =>
        raise InvalidSchema(
          at=mp,
          why="mapping value must be of the properties form",
        )
    }
    mapping[k] = parsed
  }
  Discriminator(tag~, mapping~)
}

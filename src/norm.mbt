// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Algebraic boolean and identity simplification (`Schema::normalize`).

///|
/// Return a semantically equivalent [`Schema`] simplified by boolean and
/// identity laws (`allOf`/`anyOf`/`oneOf`/`not`/`if`-`then`-`else` folding,
/// empty `{}` -> `true`, and `required`/`enum` deduplication).
pub fn Schema::normalize(self : Schema) -> Schema {
  let simplified = normalize_node(self.root, self.draft)
  let next : Schema = {
    root: simplified,
    draft: self.draft,
    asserts: self.asserts,
    asserts_format: self.asserts_format,
    asserts_content: self.asserts_content,
    config: self.config,
    base: self.base,
    ids: Map::Map([]),
    outer: Map::Map([]),
    dynamic: Map::Map([]),
    patterns: Map::Map([]),
    scope: [],
    extra: self.extra,
    resolver: self.resolver,
    resolved_miss: Set::Set([]),
    formats: self.formats,
    decoders: self.decoders,
    remotes: self.remotes,
    budget: Budget::new(self.config),
  }
  next.index(simplified, next.base, next.base, "", 0) catch {
    _ => ()
  }
  for uri, remote in self.remotes {
    let remote_base = split_fragment(uri).0
    next.ids[remote_base] = remote
    next.outer[remote_base] = remote_base
    next.index(remote, remote_base, remote_base, "", 0) catch {
      _ => ()
    }
  }
  next
}

///|
fn has_addressing(members : Map[String, Json]) -> Bool {
  members.get("$id") is Some(_) ||
  members.get("id") is Some(_) ||
  members.get("$anchor") is Some(_) ||
  members.get("$dynamicAnchor") is Some(_) ||
  members.get("$recursiveAnchor") is Some(_) ||
  members.get("$defs") is Some(_) ||
  members.get("definitions") is Some(_) ||
  members.get("$schema") is Some(_)
}

///|
fn normalize_node(node : Json, draft : Draft) -> Json {
  guard node is Object(members) else { return node }
  if members.length() == 0 {
    return Json::boolean(true)
  }
  let out : Map[String, Json] = Map::Map([])
  let addr = has_addressing(members)
  for k, v in members {
    match k {
      "allOf" =>
        if v is Array(branches) {
          match norm_all_of(branches, draft, addr) {
            Some(arr) => if arr.length() > 0 { out["allOf"] = Json::array(arr) }
            None => return Json::boolean(false)
          }
        } else {
          out[k] = v
        }
      "anyOf" =>
        if v is Array(branches) {
          match norm_any_of(branches, draft, addr) {
            AnyTrue => ()
            AnyFalse => return Json::boolean(false)
            AnyKeep(arr) => out["anyOf"] = Json::array(arr)
          }
        } else {
          out[k] = v
        }
      "oneOf" =>
        if v is Array(branches) {
          match norm_one_of(branches, draft, addr) {
            Some(arr) => out["oneOf"] = Json::array(arr)
            None => return Json::boolean(false)
          }
        } else {
          out[k] = v
        }
      "not" => {
        let inner = normalize_node(v, draft)
        match inner {
          True =>
            if !addr {
              return Json::boolean(false)
            } else {
              out["not"] = inner
            }
          False => ()
          _ => out["not"] = inner
        }
      }
      "if" | "then" | "else" => out[k] = normalize_node(v, draft)
      "properties"
      | "patternProperties"
      | "$defs"
      | "definitions"
      | "dependentSchemas" =>
        if v is Object(map) {
          let nm : Map[String, Json] = Map::Map([])
          for pk, pv in map {
            nm[pk] = normalize_node(pv, draft)
          }
          out[k] = Json::object(nm)
        } else {
          out[k] = v
        }
      "additionalProperties"
      | "additionalItems"
      | "contains"
      | "propertyNames"
      | "unevaluatedItems"
      | "unevaluatedProperties"
      | "contentSchema" => out[k] = normalize_node(v, draft)
      "items" | "prefixItems" =>
        match v {
          Array(arr) =>
            out[k] = Json::array(arr.map(x => normalize_node(x, draft)))
          _ => out[k] = normalize_node(v, draft)
        }
      "required" =>
        if v is Array(names) {
          let seen : Set[String] = Set::Set([])
          let dedup : Array[Json] = []
          for n in names {
            match n {
              String(s) =>
                if !seen.contains(s) {
                  seen.insert(s)
                  dedup.push(n)
                }
              _ => dedup.push(n)
            }
          }
          out["required"] = Json::array(dedup)
        } else {
          out[k] = v
        }
      "enum" =>
        if v is Array(vals) {
          let dedup : Array[Json] = []
          for item in vals {
            if dedup.search_by(x => same(x, item)) is None {
              dedup.push(item)
            }
          }
          out["enum"] = Json::array(dedup)
        } else {
          out[k] = v
        }
      _ => out[k] = v
    }
  }
  fold_conditional(out)
}

///|
fn norm_all_of(
  branches : Array[Json],
  draft : Draft,
  addr : Bool,
) -> Array[Json]? {
  let flat : Array[Json] = []
  for b in branches {
    let nb = normalize_node(b, draft)
    match nb {
      True => ()
      False => if !addr { return None } else { flat.push(nb) }
      Object(inner) =>
        if inner.length() == 1 && inner.get("allOf") is Some(Array(sub)) {
          for s in sub {
            flat.push(s)
          }
        } else {
          flat.push(nb)
        }
      _ => flat.push(nb)
    }
  }
  Some(flat)
}

///|
priv enum AnyNorm {
  AnyTrue
  AnyFalse
  AnyKeep(Array[Json])
}

///|
fn norm_any_of(branches : Array[Json], draft : Draft, addr : Bool) -> AnyNorm {
  let flat : Array[Json] = []
  for b in branches {
    let nb = normalize_node(b, draft)
    match nb {
      False => ()
      True => return AnyTrue
      Object(inner) =>
        if inner.length() == 1 && inner.get("anyOf") is Some(Array(sub)) {
          for s in sub {
            flat.push(s)
          }
        } else {
          flat.push(nb)
        }
      _ => flat.push(nb)
    }
  }
  if flat.length() == 0 && !addr {
    AnyFalse
  } else {
    AnyKeep(flat)
  }
}

///|
fn norm_one_of(
  branches : Array[Json],
  draft : Draft,
  addr : Bool,
) -> Array[Json]? {
  let kept : Array[Json] = []
  let mut trues = 0
  for b in branches {
    let nb = normalize_node(b, draft)
    match nb {
      False => ()
      True => {
        trues = trues + 1
        kept.push(nb)
      }
      _ => kept.push(nb)
    }
  }
  if (kept.length() == 0 || trues >= 2) && !addr {
    None
  } else {
    Some(kept)
  }
}

///|
fn push_all_of(out : Map[String, Json], branch : Json) -> Unit {
  match out.get("allOf") {
    Some(Array(existing)) => {
      let next = existing.copy()
      next.push(branch)
      out["allOf"] = Json::array(next)
    }
    _ => out["allOf"] = Json::array([branch])
  }
}

///|
fn fold_conditional(out : Map[String, Json]) -> Json {
  match out.get("if") {
    None => {
      out.remove("then")
      out.remove("else")
    }
    Some(True) => {
      out.remove("if")
      out.remove("else")
      if out.get("then") is Some(th) {
        out.remove("then")
        if out.length() == 0 {
          return th
        }
        push_all_of(out, th)
      }
    }
    Some(False) => {
      out.remove("if")
      out.remove("then")
      if out.get("else") is Some(el) {
        out.remove("else")
        if out.length() == 0 {
          return el
        }
        push_all_of(out, el)
      }
    }
    _ => ()
  }
  if out.length() == 0 {
    return Json::boolean(true)
  }
  if out.length() == 1 {
    if out.get("allOf") is Some(Array(xs)) && xs.length() == 1 {
      return xs[0]
    }
    if out.get("anyOf") is Some(Array(xs)) && xs.length() == 1 {
      return xs[0]
    }
    if out.get("oneOf") is Some(Array(xs)) && xs.length() == 1 {
      return xs[0]
    }
    if out.get("not") is Some(Object(inner)) &&
      inner.length() == 1 &&
      !has_addressing(inner) &&
      inner.get("not") is Some(double_neg) {
      return double_neg
    }
  }
  Json::object(out)
}

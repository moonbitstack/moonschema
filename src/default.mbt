// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Pure functional default materialisation (`Schema::apply_defaults`).

///|
/// Return a new `Json` tree with missing object properties and prefix items
/// filled from `default` declarations on winning evaluation branches.
///
/// Pure and non-mutating: the input `instance` is never altered in place.
/// Unmatched `oneOf`/`anyOf`/`if` branches never leak defaults into the output.
pub fn Schema::apply_defaults(self : Schema, instance : Json) -> Json {
  self.reset_walk()
  self.fill_defaults(self.root, self.base, instance, 0, 0)
}

///|
fn Schema::fill_defaults(
  self : Schema,
  node : Json,
  base : String,
  value : Json,
  depth : Int32,
  ref_hops : Int32,
) -> Json {
  if self.config.max_depth > 0 && depth >= self.config.max_depth {
    return value
  }
  guard node is Object(members) else { return value }
  let here = match
    members.get(if self.draft == Draft4 { "id" } else { "$id" }) {
    Some(String(id)) => split_fragment(resolve(base, id)).0
    _ => base
  }
  let entered = here != base
  if entered {
    self.scope.push(here)
  }
  defer (if entered { self.scope.pop() |> ignore })
  let mut cur = value
  let alone = !self.draft.vocabularies()
  if alone && members.get("$ref") is Some(String(reference)) {
    return self.fill_ref(reference, base, cur, depth, ref_hops)
  }
  if members.get("$ref") is Some(String(reference)) {
    cur = self.fill_ref(reference, here, cur, depth, ref_hops)
  }
  if members.get("$dynamicRef") is Some(String(reference)) {
    cur = self.fill_dynamic_ref(reference, here, cur, depth, ref_hops)
  }
  if members.get("$recursiveRef") is Some(String(reference)) {
    cur = self.fill_dynamic_ref(reference, here, cur, depth, ref_hops)
  }
  cur = self.fill_object(members, here, cur, depth, ref_hops)
  cur = self.fill_array(members, here, cur, depth, ref_hops)
  if members.get("allOf") is Some(Array(branches)) {
    for branch in branches {
      cur = self.fill_defaults(branch, here, cur, depth + 1, ref_hops)
    }
  }
  if members.get("anyOf") is Some(Array(branches)) {
    for branch in branches {
      if self.probe_valid(branch, here, cur) {
        cur = self.fill_defaults(branch, here, cur, depth + 1, ref_hops)
      }
    }
  }
  if members.get("oneOf") is Some(Array(branches)) {
    let hits : Array[Json] = []
    for branch in branches {
      if self.probe_valid(branch, here, cur) {
        hits.push(branch)
      }
    }
    if hits.length() == 1 {
      cur = self.fill_defaults(hits[0], here, cur, depth + 1, ref_hops)
    } else if hits.length() == 0 {
      let candidates : Array[Json] = []
      for branch in branches {
        let filled = self.fill_defaults(branch, here, cur, depth + 1, ref_hops)
        if self.probe_valid(branch, here, filled) {
          candidates.push(filled)
        }
      }
      if candidates.length() == 1 {
        cur = candidates[0]
      }
    }
  }
  if members.get("if") is Some(cond) {
    let taken = self.probe_valid(cond, here, cur)
    if taken {
      cur = self.fill_defaults(cond, here, cur, depth + 1, ref_hops)
    }
    let arm = if taken { "then" } else { "else" }
    if members.get(arm) is Some(consequent) {
      cur = self.fill_defaults(consequent, here, cur, depth + 1, ref_hops)
    }
  }
  let dep_key = if self.draft.vocabularies() {
    "dependentSchemas"
  } else {
    "dependencies"
  }
  if members.get(dep_key) is Some(Object(deps)) && cur is Object(inst) {
    for name, req in deps {
      if inst.get(name) is Some(_) && req is Object(_) {
        cur = self.fill_defaults(req, here, cur, depth + 1, ref_hops)
      }
    }
  }
  if self.draft == V1 &&
    members.get("propertyDependencies") is Some(Object(pdeps)) &&
    cur is Object(inst) {
    for name, by_val in pdeps {
      guard by_val is Object(choices) else { continue }
      if inst.get(name) is Some(String(held)) && choices.get(held) is Some(sub) {
        cur = self.fill_defaults(sub, here, cur, depth + 1, ref_hops)
      }
    }
  }
  cur
}

///|
fn Schema::probe_valid(
  self : Schema,
  node : Json,
  base : String,
  value : Json,
) -> Bool {
  let saved = self.budget
  self.budget = Budget::new(self.config)
  let ok = self.check(node, base, value, "", "", None, Marks::new())
  self.budget = saved
  ok
}

///|
fn Schema::fill_ref(
  self : Schema,
  reference : String,
  base : String,
  value : Json,
  depth : Int32,
  ref_hops : Int32,
) -> Json {
  if self.config.max_ref_hops > 0 && ref_hops >= self.config.max_ref_hops {
    return value
  }
  match self.follow(base, reference) {
    Some((target, outside)) => {
      let resource = split_fragment(resolve(base, reference)).0
      let entered = resource != "" && resource != base
      if entered {
        self.scope.push(resource)
      }
      defer (if entered { self.scope.pop() |> ignore })
      self.fill_defaults(target, outside, value, depth + 1, ref_hops + 1)
    }
    None => value
  }
}

///|
fn Schema::fill_dynamic_ref(
  self : Schema,
  reference : String,
  base : String,
  value : Json,
  depth : Int32,
  ref_hops : Int32,
) -> Json {
  if self.config.max_ref_hops > 0 && ref_hops >= self.config.max_ref_hops {
    return value
  }
  let name = if reference == "#" { "" } else { split_fragment(reference).1 }
  let target = if self.draft == V1 {
    self.outermost(name)
  } else {
    let landed = self.follow(base, reference)
    let dynamic = match landed {
      Some((Object(members), _)) =>
        if name == "" {
          members.get("$recursiveAnchor") is Some(True)
        } else {
          match members.get("$dynamicAnchor") {
            Some(String(found)) => found == name
            _ => false
          }
        }
      _ => false
    }
    if dynamic {
      match self.outermost(name) {
        Some(found) => Some(found)
        None => landed
      }
    } else {
      landed
    }
  }
  match target {
    Some((found, outside)) =>
      self.fill_defaults(found, outside, value, depth + 1, ref_hops + 1)
    None => value
  }
}

///|
fn Schema::fill_object(
  self : Schema,
  members : Map[String, Json],
  here : String,
  value : Json,
  depth : Int32,
  ref_hops : Int32,
) -> Json {
  guard value is Object(instance) else { return value }
  if !(members.get("properties") is Some(Object(_)) ||
    members.get("patternProperties") is Some(Object(_)) ||
    members.get("additionalProperties") is Some(Object(_))) {
    return value
  }
  let out : Map[String, Json] = Map::Map([])
  for k, v in instance {
    out[k] = v
  }
  if members.get("properties") is Some(Object(schemas)) {
    for name, sub in schemas {
      match out.get(name) {
        Some(existing) =>
          out[name] = self.fill_defaults(
            sub,
            here,
            existing,
            depth + 1,
            ref_hops,
          )
        None =>
          if default_of(sub) is Some(def_val) {
            out[name] = self.fill_defaults(
              sub,
              here,
              clone_json(def_val),
              depth + 1,
              ref_hops,
            )
          }
      }
    }
  }
  if members.get("patternProperties") is Some(Object(pschemas)) {
    for expr, sub in pschemas {
      for name, held in out {
        if self.matches(expr, name) {
          out[name] = self.fill_defaults(sub, here, held, depth + 1, ref_hops)
        }
      }
    }
  }
  if members.get("additionalProperties") is Some(sub) && sub is Object(_) {
    let named = match members.get("properties") {
      Some(Object(s)) => s
      _ => Map::Map([])
    }
    let patterns = match members.get("patternProperties") {
      Some(Object(s)) => s
      _ => Map::Map([])
    }
    for name, held in out {
      if named.get(name) is Some(_) {
        continue
      }
      let mut covered = false
      for expr, _ in patterns {
        if self.matches(expr, name) {
          covered = true
          break
        }
      }
      if !covered {
        out[name] = self.fill_defaults(sub, here, held, depth + 1, ref_hops)
      }
    }
  }
  Json::object(out)
}

///|
fn Schema::fill_array(
  self : Schema,
  members : Map[String, Json],
  here : String,
  value : Json,
  depth : Int32,
  ref_hops : Int32,
) -> Json {
  guard value is Array(items) else { return value }
  let modern = self.draft.prefix_items()
  let prefix : Array[Json]? = if modern {
    match members.get("prefixItems") {
      Some(Array(schemas)) => Some(schemas)
      _ => None
    }
  } else {
    match members.get("items") {
      Some(Array(schemas)) => Some(schemas)
      _ => None
    }
  }
  let rest_schema : Json? = if modern {
    members.get("items")
  } else {
    match members.get("items") {
      Some(Array(_)) => members.get("additionalItems")
      other => other
    }
  }
  if prefix is None && rest_schema is None {
    return value
  }
  let out : Array[Json] = items.copy()
  let mut prefix_len = 0
  if prefix is Some(schemas) {
    prefix_len = schemas.length()
    for i = 0; i < schemas.length(); i = i + 1 {
      if i < out.length() {
        out[i] = self.fill_defaults(
          schemas[i],
          here,
          out[i],
          depth + 1,
          ref_hops,
        )
      } else if default_of(schemas[i]) is Some(def_val) {
        out.push(
          self.fill_defaults(
            schemas[i],
            here,
            clone_json(def_val),
            depth + 1,
            ref_hops,
          ),
        )
      } else {
        break
      }
    }
  }
  if rest_schema is Some(sub) && sub is Object(_) {
    for i = prefix_len; i < out.length(); i = i + 1 {
      out[i] = self.fill_defaults(sub, here, out[i], depth + 1, ref_hops)
    }
  }
  Json::array(out)
}

///|
fn default_of(node : Json) -> Json? {
  match node {
    Object(members) => members.get("default")
    _ => None
  }
}

///|
fn clone_json(value : Json) -> Json {
  match value {
    Array(items) => Json::array(items.map(clone_json))
    Object(members) => {
      let out : Map[String, Json] = Map::Map([])
      for k, v in members {
        out[k] = clone_json(v)
      }
      Json::object(out)
    }
    other => other
  }
}

// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Lazy short-circuiting fault iterator (`Schema::iter_faults`).

///|
priv enum Frame {
  Eval(Json, String, Json, String, String)
  PopScope
  PopDepth
  PopRef
  Arr(Array[Json]?, Json, String, Array[Json], Int32, String, String, String)
  Obj(Array[(String, Json, Json)], Int32, String, String, String, Bool)
  AllOf(Array[Json], Int32, String, Json, String, String)
}

///|
priv struct Cursor {
  schema : Schema
  stack : Array[Frame]
  pending : Array[Fault]
}

///|
/// Lazily stream [`Fault`]s produced while validating `instance`.
///
/// Stops immediately once `max_errors` faults have been emitted (or as soon as
/// the caller stops pulling from the returned `Iter`). On large arrays or
/// objects where an early element fails, `max_errors=1` (or `.take(1)`) runs in
/// O(1) without touching subsequent elements.
pub fn Schema::iter_faults(
  self : Schema,
  instance : Json,
  max_errors? : Int32,
) -> Iter[Fault] {
  let limit = match max_errors {
    Some(n) => n
    None => self.config.max_errors
  }
  self.reset_walk()
  let cur : Cursor = {
    schema: self,
    stack: [Eval(self.root, self.base, instance, "", "")],
    pending: [],
  }
  let mut pending_idx = 0
  let mut emitted = 0
  Iter(() => {
    if limit > 0 && emitted >= limit {
      return None
    }
    while true {
      if pending_idx < cur.pending.length() {
        let fault = cur.pending[pending_idx]
        pending_idx = pending_idx + 1
        emitted = emitted + 1
        return Some(fault)
      }
      cur.pending.clear()
      pending_idx = 0
      guard cur.stack.pop() is Some(frame) else { return None }
      cur.step_frame(frame)
    }
    None
  })
}

///|
fn Cursor::step_frame(self : Cursor, frame : Frame) -> Unit {
  match frame {
    PopScope => self.schema.scope.pop() |> ignore
    PopDepth => self.schema.budget.leave_depth()
    PopRef => self.schema.budget.leave_ref()
    Arr(each, rest, base, items, idx, at, spath, kw) =>
      match each {
        Some(schemas) =>
          if idx < schemas.length() && idx < items.length() {
            if idx + 1 < schemas.length() && idx + 1 < items.length() {
              self.stack.push(
                Arr(each, rest, base, items, idx + 1, at, spath, kw),
              )
            }
            let s = step(step(spath, kw), idx.to_string())
            let a = step(at, idx.to_string())
            self.stack.push(Eval(schemas[idx], base, items[idx], a, s))
          }
        None =>
          if idx < items.length() {
            if idx + 1 < items.length() {
              self.stack.push(
                Arr(None, rest, base, items, idx + 1, at, spath, kw),
              )
            }
            let a = step(at, idx.to_string())
            self.stack.push(Eval(rest, base, items[idx], a, step(spath, kw)))
          }
      }
    Obj(items, idx, base, at, kpath, key_in_path) =>
      if idx < items.length() {
        let (name, sub, held) = items[idx]
        if idx + 1 < items.length() {
          self.stack.push(Obj(items, idx + 1, base, at, kpath, key_in_path))
        }
        let s = if key_in_path { step(kpath, name) } else { kpath }
        self.stack.push(Eval(sub, base, held, step(at, name), s))
      }
    AllOf(branches, idx, base, value, at, kpath) =>
      if idx < branches.length() {
        if idx + 1 < branches.length() {
          self.stack.push(AllOf(branches, idx + 1, base, value, at, kpath))
        }
        let s = step(kpath, idx.to_string())
        self.stack.push(Eval(branches[idx], base, value, at, s))
      }
    Eval(node, base, value, at, spath) =>
      self.eval_node(node, base, value, at, spath)
  }
}

///|
fn Cursor::eval_node(
  self : Cursor,
  node : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
) -> Unit {
  if !self.schema.budget.enter_depth(at) {
    self.push_fault(at, spath, "maximum depth exceeded")
    return
  }
  match node {
    True => self.schema.budget.leave_depth()
    False => {
      self.schema.budget.leave_depth()
      self.push_fault(at, spath, "no instance validates against false")
    }
    Object(members) => {
      let full = members.get("unevaluatedItems") is Some(_) ||
        members.get("unevaluatedProperties") is Some(_) ||
        members.get("$dynamicRef") is Some(_) ||
        members.get("$recursiveRef") is Some(_)
      if full {
        self.schema.budget.leave_depth()
        let units : Array[OutputUnit] = []
        self.schema.check(
          node,
          base,
          value,
          at,
          spath,
          Some(units),
          Marks::new(),
        )
        |> ignore
        gather_reasons(units, self.pending)
        return
      }
      let id_kw = if self.schema.draft == Draft4 { "id" } else { "$id" }
      let here = match members.get(id_kw) {
        Some(String(id)) => split_fragment(resolve(base, id)).0
        _ => base
      }
      self.stack.push(PopDepth)
      if here != base {
        self.schema.scope.push(here)
        self.stack.push(PopScope)
      }
      if !self.schema.draft.vocabularies() &&
        members.get("$ref") is Some(String(r)) {
        self.push_ref(r, base, value, at, step(spath, "$ref"), self.stack)
        return
      }
      let kids : Array[Frame] = []
      let units : Array[OutputUnit] = []
      for kw, sub in members {
        if (!self.schema.asserts && asserted(kw)) || !reported(kw) {
          continue
        }
        let kpath = step(spath, kw)
        if !self.enqueue(members, kw, sub, here, value, at, spath, kpath, kids) {
          self.check_one(members, kw, sub, here, value, at, spath, units)
        }
      }
      gather_reasons(units, self.pending)
      for i = kids.length() - 1; i >= 0; i = i - 1 {
        self.stack.push(kids[i])
      }
    }
    _ => self.schema.budget.leave_depth()
  }
}

///|
fn Cursor::enqueue(
  self : Cursor,
  members : Map[String, Json],
  kw : String,
  sub : Json,
  here : String,
  value : Json,
  at : String,
  spath : String,
  kpath : String,
  out : Array[Frame],
) -> Bool {
  match kw {
    "$ref" => {
      if sub is String(r) {
        self.push_ref(r, here, value, at, kpath, out)
      }
      true
    }
    "allOf" => {
      if sub is Array(bs) && bs.length() > 0 {
        out.push(AllOf(bs, 0, here, value, at, kpath))
      }
      true
    }
    "prefixItems" => {
      if self.schema.draft.prefix_items() &&
        sub is Array(s) &&
        value is Array(items) &&
        s.length() > 0 &&
        items.length() > 0 {
        out.push(Arr(Some(s), Json::null(), here, items, 0, at, spath, kw))
      }
      true
    }
    "items" => {
      if value is Array(items) && items.length() > 0 {
        if self.schema.draft.prefix_items() {
          let p = match members.get("prefixItems") {
            Some(Array(ps)) => ps.length()
            _ => 0
          }
          if p < items.length() {
            out.push(Arr(None, sub, here, items, p, at, spath, kw))
          }
        } else if sub is Array(s) {
          if s.length() > 0 {
            out.push(Arr(Some(s), Json::null(), here, items, 0, at, spath, kw))
          }
        } else {
          out.push(Arr(None, sub, here, items, 0, at, spath, kw))
        }
      }
      true
    }
    "additionalItems" => {
      if !self.schema.draft.prefix_items() &&
        value is Array(items) &&
        members.get("items") is Some(Array(p)) &&
        p.length() < items.length() {
        out.push(Arr(None, sub, here, items, p.length(), at, spath, kw))
      }
      true
    }
    "properties" => {
      if sub is Object(schemas) && value is Object(inst) {
        let items : Array[(String, Json, Json)] = []
        for k, v in schemas {
          if inst.get(k) is Some(held) {
            items.push((k, v, held))
          }
        }
        if items.length() > 0 {
          out.push(Obj(items, 0, here, at, kpath, true))
        }
      }
      true
    }
    "additionalProperties" => {
      if value is Object(inst) && inst.length() > 0 {
        let named = match members.get("properties") {
          Some(Object(s)) => s
          _ => Map::Map([])
        }
        let pats = match members.get("patternProperties") {
          Some(Object(s)) => s
          _ => Map::Map([])
        }
        let items : Array[(String, Json, Json)] = []
        for k, v in inst {
          if named.get(k) is Some(_) {
            continue
          }
          let mut cov = false
          for expr, _ in pats {
            if self.schema.matches(expr, k) {
              cov = true
              break
            }
          }
          if !cov {
            items.push((k, sub, v))
          }
        }
        if items.length() > 0 {
          out.push(Obj(items, 0, here, at, kpath, false))
        }
      }
      true
    }
    _ => false
  }
}

///|
fn Cursor::check_one(
  self : Cursor,
  members : Map[String, Json],
  kw : String,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  spath : String,
  units : Array[OutputUnit],
) -> Unit {
  let sub : Map[String, Json] = Map::Map([])
  sub[kw] = schema
  let extras : Array[String] = match kw {
    "maximum" | "minimum" => ["exclusiveMaximum", "exclusiveMinimum"]
    "contains" => ["minContains", "maxContains"]
    "if" => ["then", "else"]
    "contentMediaType" | "contentSchema" =>
      ["contentEncoding", "contentMediaType"]
    _ => []
  }
  for ek in extras {
    if members.get(ek) is Some(v) {
      sub[ek] = v
    }
  }
  self.schema.check(
    Json::object(sub),
    here,
    value,
    at,
    spath,
    Some(units),
    Marks::new(),
  )
  |> ignore
}

///|
fn Cursor::push_ref(
  self : Cursor,
  reference : String,
  base : String,
  value : Json,
  at : String,
  kpath : String,
  out : Array[Frame],
) -> Unit {
  if !self.schema.budget.enter_ref(at, reference) {
    self.push_fault(at, kpath, "maximum $ref hops exceeded")
    return
  }
  match self.schema.follow(base, reference) {
    Some((target, outside)) => {
      let resource = split_fragment(resolve(base, reference)).0
      out.push(PopRef)
      if resource != "" && resource != base {
        self.schema.scope.push(resource)
        out.push(PopScope)
      }
      out.push(Eval(target, outside, value, at, kpath))
    }
    None => {
      self.schema.budget.leave_ref()
      self.push_fault(at, kpath, "reference resolves to nothing")
    }
  }
}

///|
fn Cursor::push_fault(
  self : Cursor,
  at : String,
  spath : String,
  message : String,
) -> Unit {
  self.pending.push({
    at,
    schema_at: spath,
    keyword: last_step(spath),
    message,
  })
}

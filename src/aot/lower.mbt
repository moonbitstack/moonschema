// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Keyword lowering from schema `Map[String, Json]` into flat `NodePlan`.

///|
fn Builder::lower_arrays(
  self : Builder,
  members : Map[String, Json],
  here : String,
  vocab : Bool,
) -> (Array[Int32], Int32, Int32, Int32, Int32, Int32) {
  let prefix_slots : Array[Int32] = []
  let mut items_slot = -1
  let mut items_from = 0
  if draft_prefix_items(self.draft) {
    if members.get("prefixItems") is Some(Array(ps)) {
      for sub in ps {
        prefix_slots.push(self.compile_node(sub, here))
      }
    }
    if members.get("items") is Some(sub) {
      items_slot = self.compile_node(sub, here)
      items_from = prefix_slots.length()
    }
  } else {
    match members.get("items") {
      Some(Array(ps)) => {
        for sub in ps {
          prefix_slots.push(self.compile_node(sub, here))
        }
        if members.get("additionalItems") is Some(sub) {
          items_slot = self.compile_node(sub, here)
          items_from = prefix_slots.length()
        }
      }
      Some(sub) => items_slot = self.compile_node(sub, here)
      None => ()
    }
  }
  let mut contains_slot = -1
  let mut min_contains = 1
  let mut max_contains = -1
  if self.draft != Draft4 && members.get("contains") is Some(sub) {
    contains_slot = self.compile_node(sub, here)
    if vocab {
      if members.get("minContains") is Some(Number(n, ..)) {
        min_contains = n.to_int()
      }
      if members.get("maxContains") is Some(Number(n, ..)) {
        max_contains = n.to_int()
      }
    }
  }
  (
    prefix_slots, items_slot, items_from, contains_slot, min_contains, max_contains,
  )
}

///|
fn Builder::lower_deps(
  self : Builder,
  members : Map[String, Json],
  here : String,
  vocab : Bool,
) -> (
  Array[(String, Array[String])],
  Array[(String, Int32)],
  Array[(String, Array[(String, Int32)])],
) {
  let dep_req : Array[(String, Array[String])] = []
  let dep_schemas : Array[(String, Int32)] = []
  if !vocab {
    if members.get("dependencies") is Some(Object(entries)) {
      for k, req in entries {
        match req {
          Array(names) => {
            let list : Array[String] = []
            for n in names {
              if n is String(s) {
                list.push(s)
              }
            }
            dep_req.push((k, list))
          }
          _ => dep_schemas.push((k, self.compile_node(req, here)))
        }
      }
    }
  } else {
    if self.asserts && members.get("dependentRequired") is Some(Object(entries)) {
      for k, req in entries {
        if req is Array(names) {
          let list : Array[String] = []
          for n in names {
            if n is String(s) {
              list.push(s)
            }
          }
          dep_req.push((k, list))
        }
      }
    }
    if members.get("dependentSchemas") is Some(Object(entries)) {
      for k, sub in entries {
        dep_schemas.push((k, self.compile_node(sub, here)))
      }
    }
  }
  let prop_deps : Array[(String, Array[(String, Int32)])] = []
  if self.draft == V1 &&
    members.get("propertyDependencies") is Some(Object(pdeps)) {
    for k, by_val in pdeps {
      if by_val is Object(choices) {
        let arr : Array[(String, Int32)] = []
        for cv, sub in choices {
          arr.push((cv, self.compile_node(sub, here)))
        }
        prop_deps.push((k, arr))
      }
    }
  }
  (dep_req, dep_schemas, prop_deps)
}

///|
fn Builder::build_plan(
  self : Builder,
  members : Map[String, Json],
  here : String,
  enters_scope : Bool,
  vocab : Bool,
) -> NodePlan {
  let mut ref_slot = -1
  let mut ref_resource = ""
  let mut ref_raw = ""
  if members.get("$ref") is Some(String(r)) {
    let (s, res) = self.compile_ref(here, r)
    ref_slot = s
    ref_resource = res
    ref_raw = r
  }
  let dyn_ref = self.lower_dyn_ref(members, here)
  let type_mask = if self.asserts && members.get("type") is Some(tv) {
    parse_type_mask(tv)
  } else {
    MASK_ANY
  }
  let const_idx = if self.asserts && members.get("const") is Some(cv) {
    let idx = self.consts.length()
    self.consts.push(cv)
    idx
  } else {
    -1
  }
  let enum_idx = if self.asserts && members.get("enum") is Some(Array(ev)) {
    let idx = self.enums.length()
    self.enums.push(ev)
    idx
  } else {
    -1
  }
  let mut has_min = false
  let mut min_val = 0.0
  let mut has_excl_min = false
  let mut excl_min = 0.0
  let mut has_max = false
  let mut max_val = 0.0
  let mut has_excl_max = false
  let mut excl_max = 0.0
  let mut has_multiple = false
  let mut multiple_of = 0.0
  let mut min_len = -1
  let mut max_len = -1
  let mut pattern_slot = -1
  let mut min_items = -1
  let mut max_items = -1
  let mut unique_items = false
  let mut min_props = -1
  let mut max_props = -1
  let required : Array[String] = []
  if self.asserts {
    if members.get("minimum") is Some(Number(n, ..)) {
      if self.draft == Draft4 && members.get("exclusiveMinimum") is Some(True) {
        has_excl_min = true
        excl_min = n
      } else {
        has_min = true
        min_val = n
      }
    }
    if members.get("exclusiveMinimum") is Some(Number(n, ..)) {
      has_excl_min = true
      excl_min = n
    }
    if members.get("maximum") is Some(Number(n, ..)) {
      if self.draft == Draft4 && members.get("exclusiveMaximum") is Some(True) {
        has_excl_max = true
        excl_max = n
      } else {
        has_max = true
        max_val = n
      }
    }
    if members.get("exclusiveMaximum") is Some(Number(n, ..)) {
      has_excl_max = true
      excl_max = n
    }
    if members.get("multipleOf") is Some(Number(n, ..)) {
      has_multiple = true
      multiple_of = n
    }
    if members.get("minLength") is Some(Number(n, ..)) {
      min_len = n.to_int()
    }
    if members.get("maxLength") is Some(Number(n, ..)) {
      max_len = n.to_int()
    }
    if members.get("pattern") is Some(String(expr)) {
      pattern_slot = self.intern_regex(expr)
    }
    if members.get("minItems") is Some(Number(n, ..)) {
      min_items = n.to_int()
    }
    if members.get("maxItems") is Some(Number(n, ..)) {
      max_items = n.to_int()
    }
    if members.get("uniqueItems") is Some(True) {
      unique_items = true
    }
    if members.get("minProperties") is Some(Number(n, ..)) {
      min_props = n.to_int()
    }
    if members.get("maxProperties") is Some(Number(n, ..)) {
      max_props = n.to_int()
    }
    if members.get("required") is Some(Array(names)) {
      for n in names {
        if n is String(s) {
          required.push(s)
        }
      }
    }
  }
  let format_name : String? = if self.asserts_format &&
    members.get("format") is Some(String(name)) {
    Some(name)
  } else {
    None
  }
  let (
    prefix_slots,
    items_slot,
    items_from,
    contains_slot,
    min_contains,
    max_contains,
  ) = self.lower_arrays(members, here, vocab)
  let props : Array[(String, Int32)] = []
  let named_props : Set[String] = Set::Set([])
  if members.get("properties") is Some(Object(ps)) {
    for k, sub in ps {
      named_props.insert(k)
      props.push((k, self.compile_node(sub, here)))
    }
  }
  let pattern_props : Array[(Int32, Int32)] = []
  if members.get("patternProperties") is Some(Object(pps)) {
    for expr, sub in pps {
      pattern_props.push(
        (self.intern_regex(expr), self.compile_node(sub, here)),
      )
    }
  }
  let add_props_slot = match members.get("additionalProperties") {
    Some(sub) => self.compile_node(sub, here)
    None => -1
  }
  let prop_names_slot = match members.get("propertyNames") {
    Some(sub) => self.compile_node(sub, here)
    None => -1
  }
  let (dep_req, dep_schemas, prop_deps) = self.lower_deps(members, here, vocab)
  let all_of = self.lower_slots(members, "allOf", here)
  let any_of = self.lower_slots(members, "anyOf", here)
  let one_of = self.lower_slots(members, "oneOf", here)
  let not_slot = match members.get("not") {
    Some(sub) => self.compile_node(sub, here)
    None => -1
  }
  let mut if_slot = -1
  let mut then_slot = -1
  let mut else_slot = -1
  if members.get("if") is Some(sub) {
    if_slot = self.compile_node(sub, here)
    if members.get("then") is Some(th) {
      then_slot = self.compile_node(th, here)
    }
    if members.get("else") is Some(el) {
      else_slot = self.compile_node(el, here)
    }
  }
  let mut uneval_items_slot = -1
  let mut uneval_props_slot = -1
  if vocab {
    if members.get("unevaluatedItems") is Some(sub) {
      self.uses_marks = true
      uneval_items_slot = self.compile_node(sub, here)
    }
    if members.get("unevaluatedProperties") is Some(sub) {
      self.uses_marks = true
      uneval_props_slot = self.compile_node(sub, here)
    }
  }
  let content_members : Map[String, Json]? = if self.asserts_content &&
    (
      members.get("contentEncoding") is Some(_) ||
      members.get("contentMediaType") is Some(_) ||
      members.get("contentSchema") is Some(_)
    ) {
    Some(members)
  } else {
    None
  }
  let extra : Array[(String, Json)] = []
  for kw, sub in members {
    if self.schema.has_extra_keyword(kw) {
      extra.push((kw, sub))
    }
  }
  {
    here,
    enters_scope,
    ref_alone: false,
    ref_slot,
    ref_resource,
    ref_raw,
    dyn_ref,
    type_mask,
    const_idx,
    enum_idx,
    has_min,
    min_val,
    has_excl_min,
    excl_min,
    has_max,
    max_val,
    has_excl_max,
    excl_max,
    has_multiple,
    multiple_of,
    min_len,
    max_len,
    pattern_slot,
    format_name,
    min_items,
    max_items,
    unique_items,
    prefix_slots,
    items_slot,
    items_from,
    contains_slot,
    min_contains,
    max_contains,
    min_props,
    max_props,
    required,
    props,
    pattern_props,
    add_props_slot,
    named_props,
    prop_names_slot,
    dep_req,
    dep_schemas,
    prop_deps,
    all_of,
    any_of,
    one_of,
    not_slot,
    if_slot,
    then_slot,
    else_slot,
    uneval_items_slot,
    uneval_props_slot,
    content_members,
    extra,
  }
}

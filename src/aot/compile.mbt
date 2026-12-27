// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Compiles a `@moonschema.Schema` into flat bytecode slots (`CompiledSchema`).

///|
priv struct Builder {
  schema : @moonschema.Schema
  draft : @moonschema.Draft
  asserts : Bool
  asserts_format : Bool
  asserts_content : Bool
  nodes : Array[NodeKind]
  regexes : Array[@moonregex.Pattern?]
  regex_sources : Array[String]
  regex_cache : Map[String, Int32]
  consts : Array[Json]
  enums : Array[Array[Json]]
  ref_cache : Map[String, Int32]
  dynamic_slots : Map[String, Map[String, Int32]]
  mut uses_marks : Bool
  mut uses_scope : Bool
}

///|
/// Compile a [`@moonschema.Schema`] into a flat-bytecode [`CompiledSchema`].
pub fn compile(
  schema : @moonschema.Schema,
  config? : @moonschema.SchemaConfig,
) -> CompiledSchema {
  CompiledSchema::compile(schema, config?)
}

///|
/// Compile a [`@moonschema.Schema`] into a flat-bytecode [`CompiledSchema`].
pub fn CompiledSchema::compile(
  schema : @moonschema.Schema,
  config? : @moonschema.SchemaConfig,
) -> CompiledSchema {
  let effective_cfg = match config {
    Some(c) => c
    None => schema.config()
  }
  let b : Builder = {
    schema,
    draft: schema.draft(),
    asserts: schema.asserts_validation(),
    asserts_format: schema.asserts_format(),
    asserts_content: schema.asserts_content(),
    nodes: [],
    regexes: [],
    regex_sources: [],
    regex_cache: Map::Map([]),
    consts: [],
    enums: [],
    ref_cache: Map::Map([]),
    dynamic_slots: Map::Map([]),
    uses_marks: false,
    uses_scope: schema.has_dynamic(),
  }
  let root_slot = b.compile_node(schema.document(), schema.base_uri())
  for entry in schema.dynamic_anchors() {
    let (resource, name, target) = entry
    let key = resource + "#\u{0001}dyn:" + name + "\u{0000}" + resource
    let slot = b.compile_cached(key, target, resource)
    match b.dynamic_slots.get(resource) {
      Some(map) => map[name] = slot
      None => {
        let map : Map[String, Int32] = Map::Map([])
        map[name] = slot
        b.dynamic_slots[resource] = map
      }
    }
  }
  {
    source: schema,
    config: effective_cfg,
    root_slot,
    nodes: b.nodes,
    regexes: b.regexes,
    regex_sources: b.regex_sources,
    consts: b.consts,
    enums: b.enums,
    dynamic_slots: b.dynamic_slots,
    uses_marks: b.uses_marks,
    uses_scope: b.uses_scope,
    base: schema.base_uri(),
  }
}

///|
fn Builder::intern_regex(self : Builder, expr : String) -> Int32 {
  match self.regex_cache.get(expr) {
    Some(slot) => slot
    None => {
      let slot = self.regexes.length()
      let pat : @moonregex.Pattern? = Some(
        @moonregex.compile(
          expr,
          flags=@moonregex.unicode,
          dialect=@moonregex.ecma262,
        ),
      ) catch {
        _ => None
      }
      self.regexes.push(pat)
      self.regex_sources.push(expr)
      self.regex_cache[expr] = slot
      slot
    }
  }
}

///|
fn Builder::compile_cached(
  self : Builder,
  key : String,
  node : Json,
  outside : String,
) -> Int32 {
  match self.ref_cache.get(key) {
    Some(slot) => slot
    None => {
      let slot = self.nodes.length()
      self.nodes.push(AlwaysTrue)
      self.ref_cache[key] = slot
      self.nodes[slot] = self.build_kind(node, outside)
      slot
    }
  }
}

///|
fn Builder::compile_node(self : Builder, node : Json, base : String) -> Int32 {
  let slot = self.nodes.length()
  self.nodes.push(AlwaysTrue)
  self.nodes[slot] = self.build_kind(node, base)
  slot
}

///|
fn split_frag(uri : String) -> (String, String) {
  let v = uri[:]
  for i = 0; i < v.length(); i = i + 1 {
    if v[i] == '#' {
      return (v[0:i].to_owned(), v[i + 1:].to_owned())
    }
  }
  (uri, "")
}

///|
fn draft_vocabularies(draft : @moonschema.Draft) -> Bool {
  match draft {
    Draft4 | Draft6 | Draft7 => false
    Draft2019 | Draft2020 | V1 => true
  }
}

///|
fn draft_prefix_items(draft : @moonschema.Draft) -> Bool {
  match draft {
    Draft4 | Draft6 | Draft7 | Draft2019 => false
    Draft2020 | V1 => true
  }
}

///|
fn Builder::compile_ref(
  self : Builder,
  base : String,
  reference : String,
) -> (Int32, String) {
  let resolved = self.schema.resolve_uri(base, reference)
  let resource = split_frag(resolved).0
  match self.schema.resolve_ref(base, reference) {
    Some((target, outside)) => {
      let key = resolved + "\u{0000}" + outside
      (self.compile_cached(key, target, outside), resource)
    }
    None => (-2, resource)
  }
}

///|
fn Builder::build_kind(self : Builder, node : Json, base : String) -> NodeKind {
  match node {
    True => AlwaysTrue
    False => AlwaysFalse
    Object(members) => {
      let id_kw = if self.draft == Draft4 { "id" } else { "$id" }
      let here = match members.get(id_kw) {
        Some(String(id)) => split_frag(self.schema.resolve_uri(base, id)).0
        _ => base
      }
      let enters_scope = here != base
      let vocab = draft_vocabularies(self.draft)
      if !vocab && members.get("$ref") is Some(String(r)) {
        let (rslot, rres) = self.compile_ref(base, r)
        return Plan(make_empty_plan(here, enters_scope, true, rslot, rres, r))
      }
      Plan(self.build_plan(members, here, enters_scope, vocab))
    }
    _ => AlwaysTrue
  }
}

///|
fn make_empty_plan(
  here : String,
  enters_scope : Bool,
  ref_alone : Bool,
  ref_slot : Int32,
  ref_resource : String,
  ref_raw : String,
) -> NodePlan {
  {
    here,
    enters_scope,
    ref_alone,
    ref_slot,
    ref_resource,
    ref_raw,
    dyn_ref: None,
    type_mask: MASK_ANY,
    const_idx: -1,
    enum_idx: -1,
    has_min: false,
    min_val: 0.0,
    has_excl_min: false,
    excl_min: 0.0,
    has_max: false,
    max_val: 0.0,
    has_excl_max: false,
    excl_max: 0.0,
    has_multiple: false,
    multiple_of: 0.0,
    min_len: -1,
    max_len: -1,
    pattern_slot: -1,
    format_name: None,
    min_items: -1,
    max_items: -1,
    unique_items: false,
    prefix_slots: [],
    items_slot: -1,
    items_from: 0,
    contains_slot: -1,
    min_contains: 1,
    max_contains: -1,
    min_props: -1,
    max_props: -1,
    required: [],
    props: [],
    pattern_props: [],
    add_props_slot: -1,
    named_props: Set::Set([]),
    prop_names_slot: -1,
    dep_req: [],
    dep_schemas: [],
    prop_deps: [],
    all_of: [],
    any_of: [],
    one_of: [],
    not_slot: -1,
    if_slot: -1,
    then_slot: -1,
    else_slot: -1,
    uneval_items_slot: -1,
    uneval_props_slot: -1,
    content_members: None,
    extra: [],
  }
}

///|
fn Builder::lower_dyn_ref(
  self : Builder,
  members : Map[String, Json],
  here : String,
) -> DynRef? {
  let dyn_raw = match members.get("$dynamicRef") {
    Some(String(r)) => Some(r)
    _ =>
      match members.get("$recursiveRef") {
        Some(String(r)) => Some(r)
        _ => None
      }
  }
  guard dyn_raw is Some(r) else { return None }
  self.uses_scope = true
  let name = if r == "#" { "" } else { split_frag(r).1 }
  if self.draft == V1 {
    return Some({ name, fallback_slot: -2, dynamic: true, raw: r, })
  }
  let landed = self.schema.resolve_ref(here, r)
  let is_dyn = match landed {
    Some((Object(lm), _)) =>
      if name == "" {
        lm.get("$recursiveAnchor") is Some(True)
      } else {
        match lm.get("$dynamicAnchor") {
          Some(String(found)) => found == name
          _ => false
        }
      }
    _ => false
  }
  let fb_slot = match landed {
    Some((target, outside)) => {
      let key = self.schema.resolve_uri(here, r) + "\u{0000}" + outside
      self.compile_cached(key, target, outside)
    }
    None => -2
  }
  Some({ name, fallback_slot: fb_slot, dynamic: is_dyn, raw: r, })
}

///|
fn Builder::lower_slots(
  self : Builder,
  members : Map[String, Json],
  key : String,
  here : String,
) -> Array[Int32] {
  let out : Array[Int32] = []
  if members.get(key) is Some(Array(bs)) {
    for sub in bs {
      out.push(self.compile_node(sub, here))
    }
  }
  out
}

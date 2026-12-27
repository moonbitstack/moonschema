// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Flat bytecode IR for ahead-of-time JSON Schema validation: 7-bit type masks,
// precompiled regex slots, static `$ref` slot indices, and zero-`OutputUnit`
// execution metadata.

///|
const MASK_NULL : Int32 = 1

///|
const MASK_BOOL : Int32 = 2

///|
const MASK_INT : Int32 = 4

///|
const MASK_NUM : Int32 = 8

///|
const MASK_STR : Int32 = 16

///|
const MASK_ARR : Int32 = 32

///|
const MASK_OBJ : Int32 = 64

///|
const MASK_ANY : Int32 = 127

///|
fn value_mask(value : Json) -> Int32 {
  match value {
    Null => MASK_NULL
    True | False => MASK_BOOL
    Number(n, ..) =>
      if n == n.floor() && !n.is_inf() {
        MASK_INT | MASK_NUM
      } else {
        MASK_NUM
      }
    String(_) => MASK_STR
    Array(_) => MASK_ARR
    Object(_) => MASK_OBJ
  }
}

///|
fn type_bit(name : String) -> Int32 {
  match name {
    "null" => MASK_NULL
    "boolean" => MASK_BOOL
    "integer" => MASK_INT
    "number" => MASK_NUM
    "string" => MASK_STR
    "array" => MASK_ARR
    "object" => MASK_OBJ
    _ => 0
  }
}

///|
fn parse_type_mask(schema : Json) -> Int32 {
  match schema {
    String(name) => type_bit(name)
    Array(names) => {
      let mut mask = 0
      for n in names {
        if n is String(s) {
          mask = mask | type_bit(s)
        }
      }
      mask
    }
    _ => MASK_ANY
  }
}

///|
priv struct DynRef {
  name : String
  fallback_slot : Int32
  dynamic : Bool
  raw : String
}

///|
priv struct NodePlan {
  here : String
  enters_scope : Bool
  ref_alone : Bool
  ref_slot : Int32
  ref_resource : String
  ref_raw : String
  dyn_ref : DynRef?
  type_mask : Int32
  const_idx : Int32
  enum_idx : Int32
  has_min : Bool
  min_val : Double
  has_excl_min : Bool
  excl_min : Double
  has_max : Bool
  max_val : Double
  has_excl_max : Bool
  excl_max : Double
  has_multiple : Bool
  multiple_of : Double
  min_len : Int32
  max_len : Int32
  pattern_slot : Int32
  format_name : String?
  min_items : Int32
  max_items : Int32
  unique_items : Bool
  prefix_slots : Array[Int32]
  items_slot : Int32
  items_from : Int32
  contains_slot : Int32
  min_contains : Int32
  max_contains : Int32
  min_props : Int32
  max_props : Int32
  required : Array[String]
  props : Array[(String, Int32)]
  pattern_props : Array[(Int32, Int32)]
  add_props_slot : Int32
  named_props : Set[String]
  prop_names_slot : Int32
  dep_req : Array[(String, Array[String])]
  dep_schemas : Array[(String, Int32)]
  prop_deps : Array[(String, Array[(String, Int32)])]
  all_of : Array[Int32]
  any_of : Array[Int32]
  one_of : Array[Int32]
  not_slot : Int32
  if_slot : Int32
  then_slot : Int32
  else_slot : Int32
  uneval_items_slot : Int32
  uneval_props_slot : Int32
  content_members : Map[String, Json]?
  extra : Array[(String, Json)]
}

///|
priv enum NodeKind {
  AlwaysTrue
  AlwaysFalse
  Plan(NodePlan)
}

///|
/// A compiled flat-bytecode JSON Schema validator produced by [`compile`].
///
/// Precompiles every `$ref` into direct slot indices, every `pattern` and
/// `patternProperties` expression into precompiled `@moonregex.Pattern` slots,
/// and every `type` constraint into a 7-bit bitmask.
struct CompiledSchema {
  source : @moonschema.Schema
  config : @moonschema.SchemaConfig
  root_slot : Int32
  nodes : Array[NodeKind]
  regexes : Array[@moonregex.Pattern?]
  regex_sources : Array[String]
  consts : Array[Json]
  enums : Array[Array[Json]]
  dynamic_slots : Map[String, Map[String, Int32]]
  uses_marks : Bool
  uses_scope : Bool
  base : String
}

///|
/// Number of compiled flat node slots in this bytecode program.
pub fn CompiledSchema::node_count(self : CompiledSchema) -> Int32 {
  self.nodes.length()
}

///|
/// Underlying interpreted [`@moonschema.Schema`] backing this compiled plan.
pub fn CompiledSchema::schema(self : CompiledSchema) -> @moonschema.Schema {
  self.source
}

///|
/// Iterative JSON structural equality (mathematical number comparison).
fn aot_same(left : Json, right : Json) -> Bool {
  let stack : Array[(Json, Json)] = [(left, right)]
  while stack.pop() is Some((l, r)) {
    match (l, r) {
      (Null, Null) | (True, True) | (False, False) => ()
      (Number(a, ..), Number(b, ..)) => if a != b { return false }
      (String(a), String(b)) => if a != b { return false }
      (Array(a), Array(b)) => {
        if a.length() != b.length() {
          return false
        }
        for i = 0; i < a.length(); i = i + 1 {
          stack.push((a[i], b[i]))
        }
      }
      (Object(a), Object(b)) => {
        if a.length() != b.length() {
          return false
        }
        for k, v in a {
          match b.get(k) {
            Some(other) => stack.push((v, other))
            None => return false
          }
        }
      }
      _ => return false
    }
  }
  true
}

///|
fn aot_unique(items : Array[Json]) -> Bool {
  for i = 0; i < items.length(); i = i + 1 {
    for j = i + 1; j < items.length(); j = j + 1 {
      if aot_same(items[i], items[j]) {
        return false
      }
    }
  }
  true
}

///|
fn aot_multiple_of(number : Double, divisor : Double) -> Bool {
  if divisor == 0.0 {
    return false
  }
  let q = number / divisor
  if q.is_inf() {
    return false
  }
  let nearest = q.round()
  let scale = if q.abs() > 1.0 { q.abs() } else { 1.0 }
  (q - nearest).abs() <= 1.0e-9 * scale
}

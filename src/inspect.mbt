// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Read-only schema introspection accessors consumed by `moonschema/aot`.

///|
/// Root JSON document of this schema.
pub fn Schema::document(self : Schema) -> Json {
  self.root
}

///|
/// Effective JSON Schema draft version of this schema.
pub fn Schema::draft(self : Schema) -> Draft {
  self.draft
}

///|
/// Effective merged [`SchemaConfig`] of this schema.
pub fn Schema::config(self : Schema) -> SchemaConfig {
  self.config
}

///|
/// Canonical base URI of this schema document (empty when none was declared).
pub fn Schema::base_uri(self : Schema) -> String {
  self.base
}

///|
/// Whether the validation vocabulary is active on this schema.
pub fn Schema::asserts_validation(self : Schema) -> Bool {
  self.asserts
}

///|
/// Whether `format` assertions are active on this schema.
pub fn Schema::asserts_format(self : Schema) -> Bool {
  self.asserts_format
}

///|
/// Whether §8 `content*` assertions are active on this schema.
pub fn Schema::asserts_content(self : Schema) -> Bool {
  self.asserts_content
}

///|
/// Whether this schema has dynamic anchors registered.
pub fn Schema::has_dynamic(self : Schema) -> Bool {
  self.dynamic.length() > 0
}

///|
/// Resolve `reference` against `base` according to RFC 3986 §5.2.
pub fn Schema::resolve_uri(
  self : Schema,
  base : String,
  reference : String,
) -> String {
  ignore(self)
  resolve(base, reference)
}

///|
/// Resolve a `$ref` to `(target_node, outer_base)` without mutating scope.
pub fn Schema::resolve_ref(
  self : Schema,
  base : String,
  reference : String,
) -> (Json, String)? {
  self.follow(base, reference)
}

///|
/// Dynamic anchors indexed as `(resource_uri, anchor_name, target_node)`.
pub fn Schema::dynamic_anchors(self : Schema) -> Array[(String, String, Json)] {
  let out : Array[(String, String, Json)] = []
  for resource, anchors in self.dynamic {
    for name, node in anchors {
      out.push((resource, name, node))
    }
  }
  out
}

///|
/// Evaluate a custom vocabulary keyword (if registered) against `value`.
pub fn Schema::check_extra_keyword(
  self : Schema,
  keyword : String,
  schema : Json,
  value : Json,
  at : String,
  schema_at : String,
) -> Bool {
  match self.extra.get(keyword) {
    Some((judged, asserts)) =>
      if !asserts {
        true
      } else {
        match judged.judge(schema, value, { at, schema_at, }) {
          Refuse(_) => false
          Accept | Annotate(_) => true
        }
      }
    None => true
  }
}

///|
/// Whether `keyword` belongs to a custom vocabulary registered on this schema.
pub fn Schema::has_extra_keyword(self : Schema, keyword : String) -> Bool {
  self.extra.get(keyword) is Some(_)
}

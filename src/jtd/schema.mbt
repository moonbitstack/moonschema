// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// IETF RFC 8927 JSON Type Definition (JTD) schema types and entry point.

///|
/// The 11 primitive data types defined by RFC 8927 §2.2.2.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum JtdType {
  Boolean
  Float32
  Float64
  Int8
  Uint8
  Int16
  Uint16
  Int32
  Uint32
  String
  Timestamp
}

///|
pub extend JtdType with Eq::{equal, not_equal}

///|
pub extend JtdType with Compare::{compare, lt, le, ge, gt}

///|
pub extend JtdType with Hash::{hash, hash_combine}

///|
pub extend JtdType with Debug::{to_repr}

///|
pub impl Show for JtdType with fn output(self, logger) {
  logger.write_string(
    match self {
      Boolean => "boolean"
      Float32 => "float32"
      Float64 => "float64"
      Int8 => "int8"
      Uint8 => "uint8"
      Int16 => "int16"
      Uint16 => "uint16"
      Int32 => "int32"
      Uint32 => "uint32"
      String => "string"
      Timestamp => "timestamp"
    },
  )
}

///|
pub extend JtdType with Show::{output, to_string}

///|
/// Why a JTD schema document violates RFC 8927 §2.2.
#derive(Eq, Debug)
pub(all) suberror JtdRefused {
  InvalidSchema(at~ : String, why~ : String)
}

///|
pub extend JtdRefused with Eq::{equal, not_equal}

///|
pub extend JtdRefused with Debug::{to_repr}

///|
pub impl Show for JtdRefused with fn output(self, logger) {
  match self {
    InvalidSchema(at~, why~) =>
      logger.write_string(
        "invalid JTD schema at " +
        (if at == "" { "/" } else { at }) +
        ": " +
        why,
      )
  }
}

///|
pub extend JtdRefused with Show::{output, to_string}

///|
/// The eight mutually exclusive schema forms of RFC 8927 §2.2.
#derive(Eq, Debug)
pub(all) enum JtdForm {
  Empty
  Ref(String)
  Type(JtdType)
  Enum(Array[String])
  Elements(JtdNode)
  Properties(
    required~ : Map[String, JtdNode],
    optional~ : Map[String, JtdNode],
    additional~ : Bool,
    has_required~ : Bool,
  )
  Values(JtdNode)
  Discriminator(tag~ : String, mapping~ : Map[String, JtdNode])
}

///|
pub extend JtdForm with Eq::{equal, not_equal}

///|
pub extend JtdForm with Debug::{to_repr}

///|
/// One validated JTD schema node.
#derive(Eq, Debug)
pub(all) struct JtdNode {
  form : JtdForm
  nullable : Bool
  metadata : Map[String, Json]?
}

///|
pub extend JtdNode with Eq::{equal, not_equal}

///|
pub extend JtdNode with Debug::{to_repr}

///|
/// A compiled RFC 8927 JSON Type Definition root schema.
struct JtdSchema {
  root : JtdNode
  definitions : Map[String, JtdNode]
}

///|
/// Parse and strictly validate an RFC 8927 JTD schema document.
///
/// Rejects unknown keywords, mixed forms (enforced via 8-form bitmask mutual
/// exclusion), overlapping `properties`/`optionalProperties`, non-`Properties`
/// or `nullable: true` discriminator mappings, missing `ref` targets, and
/// non-root `definitions`.
pub fn JtdSchema::new(
  document : Json,
  max_depth~ : Int32 = 512,
) -> JtdSchema raise JtdRefused {
  let defs : Map[String, JtdNode] = Map::Map([])
  let refs : Array[(String, String)] = []
  let root = parse_node(document, true, "", 0, max_depth, defs, refs)
  for pair in refs {
    let (at, name) = pair
    if defs.get(name) is None {
      raise InvalidSchema(at~, why="undefined definition: " + name)
    }
  }
  { root, definitions: defs, }
}

///|
/// Return the parsed root [`JtdNode`] of this schema.
pub fn JtdSchema::root(self : JtdSchema) -> JtdNode {
  self.root
}

///|
/// Return the root `definitions` map of this schema.
pub fn JtdSchema::definitions(self : JtdSchema) -> Map[String, JtdNode] {
  self.definitions
}

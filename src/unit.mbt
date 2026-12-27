// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Output unit and report data structures (§12.3–§12.4) and their JSON encoding.

///|
/// One result of one keyword: the output unit of §12.3.
///
/// `keyword_at` is the *evaluation path*, which is a JSON Pointer that goes
/// through `$ref`; `absolute_at` is the *schema location*, which is the
/// resource's own URI and a pointer into it and never goes through one. The two
/// differ exactly when a reference was crossed, and a reader that has to fetch
/// the keyword needs the second.
#derive(Eq, Debug)
pub(all) struct OutputUnit {
  /// Whether this result is a pass.
  valid : Bool
  /// Where in the schema, following the walk that arrived.
  keyword_at : String
  /// The resource's canonical URI and a pointer into it, when it can be said.
  absolute_at : String?
  /// Where in the instance, as a JSON Pointer.
  at : String
  /// What went wrong, in one clause. A branch that only has children under it
  /// has nothing of its own to say.
  error : String?
  /// What the keyword contributed, when it produced an annotation.
  annotation : Json?
  /// The results this one encloses.
  children : Array[OutputUnit]
}

///|
pub extend OutputUnit with Eq::{equal, not_equal}

///|
pub extend OutputUnit with Debug::{to_repr}

///|
/// What a validation came to, in the shape the caller asked for.
///
/// `units` is the whole of it: empty for `flag`, flat for `basic`, a pruned tree
/// for `detailed`, and the tree the walk produced for `verbose`. [`Report::to_json`]
/// writes it as §12.4's object, which is what a caller sends over a wire.
#derive(Eq, Debug)
pub(all) struct Report {
  /// Whether the instance conformed.
  valid : Bool
  /// The results, nested as the format asks.
  units : Array[OutputUnit]
}

///|
pub extend Report with Eq::{equal, not_equal}

///|
pub extend Report with Debug::{to_repr}

///|
/// What a keyword contributes when it passes, which is its own value for the
/// keywords that §10 calls annotations and nothing for the rest.
fn annotation_of(keyword : String, value : Json) -> Json? {
  match keyword {
    "title"
    | "description"
    | "default"
    | "deprecated"
    | "readOnly"
    | "writeOnly"
    | "examples"
    | "format"
    | "contentEncoding"
    | "contentMediaType"
    | "contentSchema" => Some(value)
    _ => None
  }
}

///|
/// The report as the object §12.4 describes.
pub impl ToJson for Report with fn to_json(self) {
  let out : Map[String, Json] = Map::Map([])
  out["valid"] = Json::boolean(self.valid)
  // Nested results are `errors` when the validation failed and `annotations`
  // when it held: the plural, because a keyword may have both a result of its
  // own and results under it.
  if self.units.length() > 0 {
    let key = if self.valid { "annotations" } else { "errors" }
    out[key] = Json::array(self.units.map(fn(unit) { ToJson::to_json(unit) }))
  }
  Json::object(out)
}

///|
pub impl ToJson for OutputUnit with fn to_json(self) {
  let out : Map[String, Json] = Map::Map([])
  out["valid"] = Json::boolean(self.valid)
  out["keywordLocation"] = Json::string(self.keyword_at)
  match self.absolute_at {
    Some(location) => out["absoluteKeywordLocation"] = Json::string(location)
    None => ()
  }
  out["instanceLocation"] = Json::string(self.at)
  match self.error {
    Some(message) => out["error"] = Json::string(message)
    None => ()
  }
  match self.annotation {
    Some(value) => out["annotation"] = value
    None => ()
  }
  if self.children.length() > 0 {
    let key = if self.valid { "annotations" } else { "errors" }
    out[key] = Json::array(
      self.children.map(fn(child) { ToJson::to_json(child) }),
    )
  }
  Json::object(out)
}

///|
pub extend Report with ToJson::{to_json}

///|
pub extend OutputUnit with ToJson::{to_json}

///|
/// What a schema evaluated, which is what `unevaluatedProperties` and
/// `unevaluatedItems` ask their neighbours about (2019-09 §9.3.2.4).
priv struct Marks {
  props : Set[String]
  idx : Set[Int32]
  mut all_items : Bool
}

///|
fn Marks::new() -> Marks {
  { props: Set::Set([]), idx: Set::Set([]), all_items: false, }
}

///|
/// Take in what a sibling applicator evaluated, which only happens when that
/// applicator validated: a failed branch annotates nothing.
fn Marks::take(self : Marks, other : Marks) -> Unit {
  for name in other.props {
    self.props.insert(name)
  }
  for index in other.idx {
    self.idx.insert(index)
  }
  if other.all_items {
    self.all_items = true
  }
}

///|
/// Record a fault, and answer `false` so a caller can `return note(...)`.
fn note(
  sink : Array[OutputUnit]?,
  at : String,
  schema_at : String,
  message : String,
) -> Bool {
  match sink {
    Some(list) =>
      list.push({
        valid: false,
        keyword_at: schema_at,
        absolute_at: None,
        at,
        error: Some(message),
        annotation: None,
        children: [],
      })
    None => ()
  }
  false
}

///|
/// Whether a keyword produces a result of its own.
fn reported(keyword : String) -> Bool {
  match keyword {
    "$id"
    | "id"
    | "$schema"
    | "$defs"
    | "definitions"
    | "$comment"
    | "$vocabulary"
    | "$anchor"
    | "$dynamicAnchor"
    | "$recursiveAnchor"
    | "then"
    | "else" => false
    _ => true
  }
}

///|
/// A keyword's reasons, with the single reason that is the keyword's own folded
/// into it.
fn fold(
  reasons : Array[OutputUnit],
  kpath : String,
  at : String,
) -> (String?, Array[OutputUnit]) {
  let alone = reasons.length() == 1 &&
    reasons[0].keyword_at == kpath &&
    reasons[0].at == at &&
    reasons[0].children.length() == 0
  if alone {
    (reasons[0].error, [])
  } else {
    (None, reasons)
  }
}

///|
/// Whether a keyword belongs to the validation vocabulary (2020-12 §6).
fn asserted(keyword : String) -> Bool {
  match keyword {
    "type"
    | "enum"
    | "const"
    | "multipleOf"
    | "maximum"
    | "exclusiveMaximum"
    | "minimum"
    | "exclusiveMinimum"
    | "maxLength"
    | "minLength"
    | "pattern"
    | "maxItems"
    | "minItems"
    | "uniqueItems"
    | "maxContains"
    | "minContains"
    | "maxProperties"
    | "minProperties"
    | "required"
    | "dependentRequired" => true
    _ => false
  }
}

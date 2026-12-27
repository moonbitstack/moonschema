// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Cross-cutting validation policies and resource ceilings, merged through
// `@moonknob.Merge` (`Preset < SchemaConfig < Flat`).

///|
/// How `minLength` and `maxLength` measure a string.
///
/// `CodePoints` is the JSON Schema specification default (Unicode scalar
/// values). `Graphemes` counts Unicode UAX #29 extended grapheme clusters via
/// `@moonucd/segment`, and `Utf8Bytes` counts UTF-8 encoded byte length.
#derive(Eq, Compare, Hash, Debug, ToJson, FromJson)
pub(all) enum LengthMode {
  /// Unicode scalar values (code points), per JSON Schema §6.3.1–§6.3.2.
  CodePoints
  /// Unicode UAX #29 extended grapheme clusters.
  Graphemes
  /// UTF-8 encoded byte length.
  Utf8Bytes
}

///|
pub extend LengthMode with Eq::{equal, not_equal}

///|
pub extend LengthMode with Compare::{compare, lt, le, ge, gt}

///|
pub extend LengthMode with Hash::{hash, hash_combine}

///|
pub extend LengthMode with Debug::{to_repr}

///|
pub extend LengthMode with ToJson::{to_json}

///|
pub extend LengthMode with FromJson::{from_json}

///|
pub impl Default for LengthMode with fn default() -> LengthMode {
  CodePoints
}

///|
pub impl Show for LengthMode with fn output(self, logger) {
  logger.write_string(
    match self {
      CodePoints => "code-points"
      Graphemes => "graphemes"
      Utf8Bytes => "utf8-bytes"
    },
  )
}

///|
pub extend LengthMode with Show::{output, to_string}

///|
/// A runtime resource ceiling exceeded while validating an instance.
///
/// Distinct from [`Refused`] (which reports an unreadable schema): `Exceeded`
/// guards against hostile nesting, cyclic `$ref` chains, and unbounded error
/// collection.
#derive(Eq, Debug)
pub(all) suberror Exceeded {
  /// Evaluation nesting depth exceeded `limit`.
  Depth(limit~ : Int32, at~ : String)
  /// Reference resolution hops (`$ref`/`$dynamicRef`/`$recursiveRef`) exceeded `limit`.
  RefHops(limit~ : Int32, at~ : String, target~ : String)
  /// Collected error count exceeded `limit`.
  Errors(limit~ : Int32, at~ : String)
}

///|
pub extend Exceeded with Eq::{equal, not_equal}

///|
pub extend Exceeded with Debug::{to_repr}

///|
pub impl Show for Exceeded with fn output(self, logger) {
  logger.write_string(
    match self {
      Depth(limit~, at~) =>
        "max_depth (" +
        limit.to_string() +
        ") exceeded at " +
        (if at == "" { "/" } else { at })
      RefHops(limit~, at~, target~) =>
        "max_ref_hops (" +
        limit.to_string() +
        ") exceeded following " +
        target +
        " at " +
        (if at == "" { "/" } else { at })
      Errors(limit~, at~) =>
        "max_errors (" +
        limit.to_string() +
        ") exceeded at " +
        (if at == "" { "/" } else { at })
    },
  )
}

///|
pub extend Exceeded with Show::{output, to_string}

///|
/// Validation policy and resource ceilings, merged via `@moonknob.Merge`
/// (`Preset < SchemaConfig < Flat`).
#derive(Eq, Debug)
pub(all) struct SchemaConfig {
  /// Fallback JSON Schema version when a document omits `$schema`.
  draft : Draft
  /// Explicit override for `format` assertion; `None` lets the dialect decide.
  assert_format : Bool?
  /// String length unit used by `minLength` and `maxLength`.
  length_mode : LengthMode
  /// Maximum recursive evaluation depth before short-circuiting or raising `Exceeded::Depth`.
  max_depth : Int32
  /// Maximum `$ref`/`$dynamicRef`/`$recursiveRef` hops before short-circuiting or raising `Exceeded::RefHops`.
  max_ref_hops : Int32
  /// Maximum collected faults/errors before truncating or raising `Exceeded::Errors` (`0` = unlimited).
  max_errors : Int32
  /// Maximum compiled regex patterns cached per `Schema` (`0` = unlimited).
  max_regex_cache : Int32
  /// Whether §8 `contentEncoding`, `contentMediaType`, and `contentSchema` assert rather than only annotate.
  assert_content : Bool
}

///|
pub extend SchemaConfig with Eq::{equal, not_equal}

///|
pub extend SchemaConfig with Debug::{to_repr}

///|
/// Library preset for [`SchemaConfig`]: 2020-12 draft, dialect-governed
/// `format`, code-point string length, 512 depth ceiling, 128 `$ref` hop
/// ceiling, 4,096 error cap, 1,024 cached regex patterns, and annotation-only
/// content keywords.
pub let schema_config : SchemaConfig = {
  draft,
  assert_format: None,
  length_mode: CodePoints,
  max_depth: 512,
  max_ref_hops: 128,
  max_errors: 4096,
  max_regex_cache: 1024,
  assert_content: false,
}

///|
pub impl Default for SchemaConfig with fn default() -> SchemaConfig {
  schema_config
}

///|
pub impl @moonknob.Mergeable for SchemaConfig with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let key = fn(name : String) -> String {
    if prefix.length() == 0 {
      name
    } else {
      @moonknob.Merge::scoped_name(prefix, name)
    }
  }
  {
    draft: merge.pick(key("draft"), self.draft, Some(other.draft)),
    assert_format: merge.pick(
      key("assert_format"),
      self.assert_format,
      Some(other.assert_format),
    ),
    length_mode: merge.pick(
      key("length_mode"),
      self.length_mode,
      Some(other.length_mode),
    ),
    max_depth: merge.pick(
      key("max_depth"),
      self.max_depth,
      Some(other.max_depth),
    ),
    max_ref_hops: merge.pick(
      key("max_ref_hops"),
      self.max_ref_hops,
      Some(other.max_ref_hops),
    ),
    max_errors: merge.pick(
      key("max_errors"),
      self.max_errors,
      Some(other.max_errors),
    ),
    max_regex_cache: merge.pick(
      key("max_regex_cache"),
      self.max_regex_cache,
      Some(other.max_regex_cache),
    ),
    assert_content: merge.pick(
      key("assert_content"),
      self.assert_content,
      Some(other.assert_content),
    ),
  }
}

///|
/// Resolve a base [`SchemaConfig`] against flat parameter overrides through
/// `@moonknob.Merge` (`Preset < SchemaConfig < Flat`).
#callsite(autofill(loc))
pub fn SchemaConfig::resolve(
  config~ : SchemaConfig = schema_config,
  draft? : Draft,
  assert_format? : Bool?,
  length_mode? : LengthMode,
  max_depth? : Int32,
  max_ref_hops? : Int32,
  max_errors? : Int32,
  max_regex_cache? : Int32,
  assert_content? : Bool,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[SchemaConfig] = Ignore,
  loc~ : SourceLoc,
) -> SchemaConfig {
  let m = @moonknob.Merge::new(wins)
  let merged : SchemaConfig = {
    draft: m.pick("draft", config.draft, draft),
    assert_format: m.pick("assert_format", config.assert_format, assert_format),
    length_mode: m.pick("length_mode", config.length_mode, length_mode),
    max_depth: m.pick("max_depth", config.max_depth, max_depth),
    max_ref_hops: m.pick("max_ref_hops", config.max_ref_hops, max_ref_hops),
    max_errors: m.pick("max_errors", config.max_errors, max_errors),
    max_regex_cache: m.pick(
      "max_regex_cache",
      config.max_regex_cache,
      max_regex_cache,
    ),
    assert_content: m.pick(
      "assert_content",
      config.assert_content,
      assert_content,
    ),
  }
  m.settle(
    clash,
    config,
    merged,
    "moonschema: schema_config and arguments",
    loc~,
  )
}

///|
/// Mutable runtime budget counters tracked during one validation pass.
priv struct Budget {
  max_depth : Int32
  max_ref_hops : Int32
  max_errors : Int32
  mut depth : Int32
  mut ref_hops : Int32
  mut errors : Int32
  mut exceeded : Exceeded?
}

///|
fn Budget::new(config : SchemaConfig) -> Budget {
  {
    max_depth: config.max_depth,
    max_ref_hops: config.max_ref_hops,
    max_errors: config.max_errors,
    depth: 0,
    ref_hops: 0,
    errors: 0,
    exceeded: None,
  }
}

///|
fn Budget::enter_depth(self : Budget, at : String) -> Bool {
  if self.max_depth > 0 && self.depth >= self.max_depth {
    if self.exceeded is None {
      self.exceeded = Some(Depth(limit=self.max_depth, at~))
    }
    return false
  }
  self.depth = self.depth + 1
  true
}

///|
fn Budget::leave_depth(self : Budget) -> Unit {
  if self.depth > 0 {
    self.depth = self.depth - 1
  }
}

///|
fn Budget::enter_ref(self : Budget, at : String, target : String) -> Bool {
  if self.max_ref_hops > 0 && self.ref_hops >= self.max_ref_hops {
    if self.exceeded is None {
      self.exceeded = Some(RefHops(limit=self.max_ref_hops, at~, target~))
    }
    return false
  }
  self.ref_hops = self.ref_hops + 1
  true
}

///|
fn Budget::leave_ref(self : Budget) -> Unit {
  if self.ref_hops > 0 {
    self.ref_hops = self.ref_hops - 1
  }
}

///|
fn Budget::note_error(self : Budget, at : String) -> Bool {
  self.errors = self.errors + 1
  if self.max_errors > 0 && self.errors > self.max_errors {
    if self.exceeded is None {
      self.exceeded = Some(Errors(limit=self.max_errors, at~))
    }
    return false
  }
  true
}

///|
fn Budget::halted(self : Budget) -> Bool {
  self.exceeded is Some(_)
}

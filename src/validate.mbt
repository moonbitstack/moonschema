// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// The validator. A schema is read as the `Json` it is, and an instance is walked
// against it keyword by keyword — or compiled ahead of time via `moonschema/aot`.
//
// Every keyword of every version lives in one `check`, switched on the draft
// where the versions differ, because that is what the versions are: one language
// with a handful of differences, not five languages.

///|
/// Why a schema could not be read.
///
/// These are faults in the schema, not in the instance an instance that fails
/// validation produces [`Fault`]s instead.
#derive(Eq, Debug)
pub(all) suberror Refused {
  /// A `$schema` naming a version this does not know.
  Unknown(String)
  /// A reference that resolves to nothing, or a keyword whose value is not the
  /// shape the specification gives it.
  Broken(at~ : String, why~ : String)
}

///|
pub extend Refused with Eq::{equal, not_equal}

///|
pub extend Refused with Debug::{to_repr}

///|
pub impl Show for Refused with fn output(self, logger) {
  logger.write_string(
    match self {
      Unknown(uri) => "unknown $schema: " + uri
      Broken(at~, why~) => "broken schema at " + at + ": " + why
    },
  )
}

///|
pub extend Refused with Show::{output, to_string}

///|
/// One reason an instance failed, in the shape the basic output gives it
/// (2020-12 §12.4.2).
#derive(Eq, Debug)
pub(all) struct Fault {
  /// Where in the instance, as a JSON Pointer.
  at : String
  /// Where in the schema, as a JSON Pointer.
  schema_at : String
  /// The keyword that refused it.
  keyword : String
  /// What that keyword had to say.
  message : String
}

///|
pub extend Fault with Eq::{equal, not_equal}

///|
pub extend Fault with Debug::{to_repr}

///|
pub impl Show for Fault with fn output(self, logger) {
  logger.write_string(
    (if self.at == "" { "the instance" } else { self.at }) +
    ": " +
    self.message +
    " (" +
    self.keyword +
    " at " +
    (if self.schema_at == "" { "/" } else { self.schema_at }) +
    ")",
  )
}

///|
pub extend Fault with Show::{output, to_string}

///|
/// A schema document, read and ready to validate instances against.
///
/// The version is the one the document names in `$schema`, whatever `draft` said;
/// a document is more specific than a setting. `remotes` are the documents a
/// `$ref` may reach outside this one, by the URI each is registered under: this
/// library opens no sockets, so what is not fed to it does not exist.
struct Schema {
  root : Json
  draft : Draft
  /// Whether the validation vocabulary is in force, which is what decides
  /// whether `minimum` and its like assert or merely annotate.
  asserts : Bool
  /// Whether `format` asserts rather than annotates: on when the dialect's
  /// metaschema says so, or when the caller asked for it.
  asserts_format : Bool
  /// Whether §8 `contentEncoding`/`contentMediaType`/`contentSchema` assert.
  asserts_content : Bool
  /// Merged policy knobs and resource ceilings.
  config : SchemaConfig
  base : String
  /// Every `$id`, `$anchor` and `$dynamicAnchor` in reach, by absolute URI.
  ids : Map[String, Json]
  /// The `$dynamicAnchor` of each resource, by the resource's URI and then by
  /// the anchor's name. A `$recursiveAnchor` is the anchor whose name is empty.
  dynamic : Map[String, Map[String, Json]]
  /// The base in effect *outside* each node a reference can land on, by the
  /// same URI the reference resolves to.
  outer : Map[String, String]
  /// Each pattern as it was read, bounded by `config.max_regex_cache`.
  patterns : Map[String, @moonregex.Pattern?]
  /// The resources evaluation has entered, outermost first.
  scope : Array[String]
  /// The keywords a dialect outside this library brings, by name, and whether
  /// each asserts or only annotates.
  extra : Map[String, (&Keyword, Bool)]
  /// Optional lazy zero-I/O resolver for external `$ref` documents.
  resolver : &SchemaResolver?
  /// External URIs already queried against `resolver` that returned `None`.
  resolved_miss : Set[String]
  /// Custom `format` assertions registered outside this library.
  formats : FormatRegistry
  /// Custom `contentEncoding` decoders registered outside this library.
  decoders : ContentRegistry
  /// Original remotes supplied at construction (preserved across `normalize`).
  remotes : Map[String, Json]
  /// Runtime depth, `$ref`-hop, and error-count budget for the current walk.
  mut budget : Budget
}

///|
/// Read a schema document.
///
/// `draft` is the version to read it at when it does not name one; a `$schema`
/// it does name wins. `remotes` are the documents a `$ref` may reach, each under
/// the URI it is referred to by.
///
/// `registry` holds the vocabularies a document may ask for beyond the built-in
/// ones: a `$vocabulary` naming one of them puts its keywords in force, naming
/// one nobody holds with `true` refuses the document, and naming it with `false`
/// leaves its keywords as annotations.
///
/// `format` decides whether `format` asserts. Left out, the document answers for
/// itself: an annotation before v1 unless its dialect's metaschema declares the
/// assertion vocabulary, and an assertion throughout v1. Given, it is the
/// answer, because a call is more specific than a document's dialect, which is
/// more specific than a version's default.
///
/// ```moonbit check
/// test {
///   let schema = @moonschema.Schema::new(
///     @json.loads("{ \"type\": \"object\", \"required\": [\"id\"] }"),
///   )
///   assert_eq(schema.valid(@json.loads("{\"id\": 1}")), true)
///   assert_eq(schema.valid(@json.loads("{}")), false)
/// }
/// ```
///
/// `config` supplies policy knobs and resource ceilings merged through
/// `@moonknob.Merge` (`Preset < SchemaConfig < Flat`). `resolver` provides lazy
/// side-effect-free lookup for external `$ref` URIs beyond `remotes`. `formats`
/// and `decoders` plug in custom `format` checkers and `contentEncoding`
/// decoders; `content=true` enables §8 content vocabulary assertion.
pub fn Schema::new(
  document : Json,
  draft? : Draft,
  remotes~ : Map[String, Json] = Map::Map([]),
  format? : Bool,
  registry~ : Registry = registry,
  config? : SchemaConfig,
  resolver? : &SchemaResolver,
  formats~ : FormatRegistry = format_registry,
  decoders~ : ContentRegistry = content_registry,
  content? : Bool,
) -> Schema raise Refused {
  let base_cfg = match config {
    Some(c) => c
    None => schema_config
  }
  let format_override : Bool?? = match format {
    Some(wanted) => Some(Some(wanted))
    None => None
  }
  let merged_cfg = SchemaConfig::resolve(
    config=base_cfg,
    draft?,
    assert_format?=format_override,
    assert_content?=content,
  )
  let mut version = merged_cfg.draft
  let mut asserts = true
  let mut asserts_format = version.asserts_format()
  let declared : Map[String, Bool] = Map::Map([])
  match document {
    Object(members) =>
      match members.get("$schema") {
        Some(String(uri)) => {
          let dialect = Dialect::of(uri, remotes, resolver)
          version = dialect.draft
          asserts = dialect.asserts
          asserts_format = dialect.asserts_format
          for vocabulary, wanted in dialect.declared {
            declared[vocabulary] = wanted
          }
        }
        _ => ()
      }
    _ => ()
  }
  let extra : Map[String, (&Keyword, Bool)] = Map::Map([])
  for vocabulary, wanted in declared {
    match registry.get(vocabulary) {
      Some(held) =>
        for keyword in held.keywords() {
          extra[keyword.name()] = (keyword, wanted)
        }
      None =>
        if wanted && !ours(vocabulary) {
          raise Broken(at="", why="no such vocabulary: " + vocabulary)
        }
    }
  }
  let base = match document {
    Object(members) =>
      match members.get(if version == Draft4 { "id" } else { "$id" }) {
        Some(String(id)) => split_fragment(id).0
        _ => ""
      }
    _ => ""
  }
  let schema : Schema = {
    root: document,
    draft: version,
    asserts,
    asserts_format: match merged_cfg.assert_format {
      Some(wanted) => wanted
      None => asserts_format
    },
    asserts_content: merged_cfg.assert_content,
    config: merged_cfg,
    base,
    ids: Map::Map([]),
    outer: Map::Map([]),
    dynamic: Map::Map([]),
    patterns: Map::Map([]),
    scope: [],
    extra,
    resolver,
    resolved_miss: Set::Set([]),
    formats,
    decoders,
    remotes,
    budget: Budget::new(merged_cfg),
  }
  schema.index(document, base, base, "", 0)
  for uri, remote in remotes {
    let remote_base = split_fragment(uri).0
    schema.ids[remote_base] = remote
    schema.outer[remote_base] = remote_base
    schema.index(remote, remote_base, remote_base, "", 0)
  }
  schema
}

///|
fn Schema::reset_walk(self : Schema) -> Unit {
  self.scope.clear()
  self.scope.push(self.base)
  self.budget = Budget::new(self.config)
}

///|
/// Whether `instance` validates.
///
/// This is the flag output (§12.4.1): the cheapest answer, and the one a guard on
/// a request wants. [`Schema::faults`] says why not.
///
/// ```moonbit check
/// test {
///   let schema = @moonschema.Schema::new(@json.loads("{ \"type\": \"integer\" }"))
///   assert_eq(schema.valid(@json.loads("7")), true)
///   assert_eq(schema.valid(@json.loads("\"seven\"")), false)
/// }
/// ```
pub fn Schema::valid(self : Schema, instance : Json) -> Bool {
  self.reset_walk()
  self.check(self.root, self.base, instance, "", "", None, Marks::new())
}

///|
/// Like [`Schema::valid`], but raises [`Exceeded`] if `max_depth` or
/// `max_ref_hops` in [`SchemaConfig`] is breached.
pub fn Schema::check_valid(
  self : Schema,
  instance : Json,
) -> Bool raise Exceeded {
  let ok = self.valid(instance)
  match self.budget.exceeded {
    Some(err) => raise err
    None => ok
  }
}

///|
/// Every reason `instance` failed, or an empty array when it validated.
///
/// The reasons, and not the shape of the walk: each fault says where in the
/// instance it was, which keyword refused it, and where that keyword was.
/// [`Schema::report`] is the other reading of the same walk, in the four formats
/// §12 names.
///
/// ```moonbit check
/// test {
///   let schema = @moonschema.Schema::new(
///     @json.loads("{ \"type\": \"integer\", \"minimum\": 1 }"),
///   )
///   let faults = schema.faults(@json.loads("0"))
///   assert_eq(faults.length(), 1)
///   assert_eq(faults[0].at, "")
///   assert_eq(faults[0].keyword, "minimum")
///   assert_eq(faults[0].schema_at, "/minimum")
///   assert_eq(faults[0].message, "below the minimum")
/// }
/// ```
pub fn Schema::faults(self : Schema, instance : Json) -> Array[Fault] {
  let collected : Array[OutputUnit] = []
  self.reset_walk()
  self.check(
    self.root,
    self.base,
    instance,
    "",
    "",
    Some(collected),
    Marks::new(),
  )
  |> ignore
  let faults : Array[Fault] = []
  gather_reasons(collected, faults)
  faults
}

///|
/// Like [`Schema::faults`], but raises [`Exceeded`] if `max_depth`,
/// `max_ref_hops`, or `max_errors` in [`SchemaConfig`] is breached.
pub fn Schema::check_faults(
  self : Schema,
  instance : Json,
) -> Array[Fault] raise Exceeded {
  let faults = self.faults(instance)
  match self.budget.exceeded {
    Some(err) => raise err
    None => faults
  }
}

///|
/// The leaves of the tree that hold a reason, in order.
fn gather_reasons(units : Array[OutputUnit], out : Array[Fault]) -> Unit {
  for unit in units {
    match unit.error {
      Some(message) =>
        out.push({
          at: unit.at,
          schema_at: unit.keyword_at,
          keyword: last_step(unit.keyword_at),
          message,
        })
      None => ()
    }
    gather_reasons(unit.children, out)
  }
}

///|
/// The last step of a pointer, unescaped: the keyword a reason is about.
fn last_step(path : String) -> String {
  let text = path[:]
  let mut start = 0
  for i = 0; i < text.length(); i = i + 1 {
    if text[i] == '/' {
      start = i + 1
    }
  }
  unescape(text[start:].to_owned())
}

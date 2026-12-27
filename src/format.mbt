// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// `format`, the 19 built-in RFC assertions, and the open `FormatChecker` seam.
//
// A format is a name and a question about a string. There is one table of them
// and one call, because a format is a format: the keyword is the same in every
// version, and only whether it asserts changes.

///|
/// A custom `format` assertion plugged in from outside this library.
///
/// Register implementations on a [`FormatRegistry`] under a format name (for
/// example `"semver"` or `"ulid"`) and pass that registry to [`Schema::new`].
pub(open) trait FormatChecker {
  /// Whether `text` conforms to this format.
  fn check(Self, text : String) -> Bool
}

///|
/// Custom format assertions keyed by format name.
///
/// Registered formats extend the 19 built-in RFC formats and are also treated
/// as known format names under `v1`.
struct FormatRegistry {
  held : Map[String, &FormatChecker]
}

///|
/// An empty format registry containing no custom formats beyond the 19 built-ins.
pub fn FormatRegistry::new() -> FormatRegistry {
  { held: Map::Map([]), }
}

///|
/// Empty default format registry preset.
pub let format_registry : FormatRegistry = FormatRegistry::new()

///|
/// Register a custom [`FormatChecker`] under `name`.
pub fn FormatRegistry::register(
  self : FormatRegistry,
  name : String,
  checker : &FormatChecker,
) -> Unit {
  self.held[name] = checker
}

///|
/// Look up a custom [`FormatChecker`] by `name`.
pub fn FormatRegistry::get(
  self : FormatRegistry,
  name : String,
) -> &FormatChecker? {
  self.held.get(name)
}

///|
/// Whether `name` is registered in this custom format registry.
pub fn FormatRegistry::contains(self : FormatRegistry, name : String) -> Bool {
  self.held.get(name) is Some(_)
}

///|
/// Whether `text` is the format `name` names.
///
/// `None` when the name is one this library does not know, which is not the
/// same as a name it knows and the text failing: a caller has to be able to tell
/// "not this format" from "not a format at all".
fn judge_format(name : String, text : String, draft : Draft) -> Bool? {
  match name {
    "date" => Some(is_date(text))
    "time" => Some(is_time(text, if draft == V1 { Refused } else { Allowed }))
    "date-time" => Some(is_date_time(text))
    "duration" => Some(is_duration(text))
    "email" => Some(is_email(text, Ascii))
    "idn-email" => Some(is_email(text, International))
    "hostname" => Some(is_hostname(text))
    "idn-hostname" => Some(is_idn_hostname(text))
    "ipv4" => Some(is_ipv4(text))
    "ipv6" => Some(is_ipv6(text))
    "uri" => Some(is_uri(text, Ascii))
    "uri-reference" => Some(is_uri_reference(text, Ascii))
    "iri" => Some(is_uri(text, International))
    "iri-reference" => Some(is_uri_reference(text, International))
    "uri-template" => Some(is_uri_template(text))
    "uuid" => Some(is_uuid(text))
    "json-pointer" => Some(is_json_pointer(text))
    "relative-json-pointer" => Some(is_relative_json_pointer(text))
    "regex" => Some(is_regex(text))
    _ => None
  }
}

///|
/// Whether `format` names a format this library knows.
///
/// v1 requires a schema naming one it does not know to be refused rather than
/// read with the keyword ignored, which is what this answers for.
fn known_format(name : String) -> Bool {
  judge_format(name, "", Draft2020) is Some(_)
}

///|
/// Whether `name` is known to this schema (built-in or custom-registered).
fn Schema::knows_format(self : Schema, name : String) -> Bool {
  self.formats.contains(name) || known_format(name)
}

///|
/// Evaluate a named format against `text` using this schema's draft and custom
/// format registry. Unknown format names return `true`.
pub fn Schema::check_format_name(
  self : Schema,
  name : String,
  text : String,
) -> Bool {
  match self.formats.get(name) {
    Some(checker) => checker.check(text)
    None =>
      match judge_format(name, text, self.draft) {
        Some(ok) => ok
        None => true
      }
  }
}

///|
/// `format` as an assertion, which it is only when the caller or the document's
/// dialect asked for one.
fn Schema::check_format(
  self : Schema,
  schema : Json,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
) -> Bool {
  guard self.asserts_format else { return true }
  guard schema is String(name) && value is String(text) else { return true }
  match self.formats.get(name) {
    Some(checker) =>
      if checker.check(text) {
        true
      } else {
        note(sink, at, spath, "not a valid " + name)
      }
    None =>
      // A name nobody here knows asserts nothing: an unknown format is not a
      // failure of the instance, and only v1 makes it a failure of the schema.
      match judge_format(name, text, self.draft) {
        Some(true) => true
        Some(false) => note(sink, at, spath, "not a valid " + name)
        None => true
      }
  }
}

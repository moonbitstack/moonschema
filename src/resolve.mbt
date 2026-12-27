// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Reference indexing, `$id`/`$anchor`/`$dynamicAnchor` scoping, dialect
// discovery, and the open zero-I/O `SchemaResolver` seam.

///|
/// Pure, side-effect-free lookup for external schema documents referenced by
/// URI (`$ref`, `$dynamicRef`, or custom `$schema` metaschemas).
///
/// This library opens no sockets and reads no files; callers implement
/// `SchemaResolver` over an in-memory map, bundle, VFS, or preloaded cache.
pub(open) trait SchemaResolver {
  /// Resolve an absolute document URI (without fragment) to its JSON document.
  fn resolve(Self, uri : String) -> Json?
}

///|
/// In-memory [`SchemaResolver`] backed by a `Map[String, Json]`.
pub(all) struct MapResolver {
  /// External documents indexed by canonical URI.
  documents : Map[String, Json]
}

///|
/// Construct a [`MapResolver`] from a URI-to-document map.
pub fn MapResolver::new(documents : Map[String, Json]) -> MapResolver {
  { documents, }
}

///|
pub impl SchemaResolver for MapResolver with fn resolve(self, uri) {
  match self.documents.get(uri) {
    Some(found) => Some(found)
    None => self.documents.get(split_fragment(uri).0)
  }
}

///|
pub extend MapResolver with SchemaResolver::{resolve}

///|
/// Index every `$id`, `$anchor` and `$dynamicAnchor` the document holds, so a
/// `$ref` has somewhere to land.
fn Schema::index(
  self : Schema,
  node : Json,
  base : String,
  document : String,
  path : String,
  depth : Int32,
) -> Unit raise Refused {
  if self.config.max_depth > 0 && depth > self.config.max_depth {
    raise Broken(at=path, why="maximum schema depth exceeded")
  }
  guard node is Object(members) else { return }
  // Every node is addressable by a pointer into the document it is in, and the
  // base outside it is what a reference landing there resolves against.
  self.outer[document + "#" + path] = base
  let mut here = base
  let id_keyword = if self.draft == Draft4 { "id" } else { "$id" }
  match members.get(id_keyword) {
    Some(String(id)) => {
      let resolved = resolve(here, id)
      let (named, fragment) = split_fragment(resolved)
      if fragment != "" {
        self.ids[named + "#" + fragment] = node
        self.outer[named + "#" + fragment] = base
      } else {
        here = named
        self.ids[named] = node
        self.outer[named] = base
      }
    }
    _ => ()
  }
  match members.get("$anchor") {
    Some(String(anchor)) => {
      self.ids[here + "#" + anchor] = node
      self.outer[here + "#" + anchor] = base
    }
    _ => ()
  }
  match members.get("$dynamicAnchor") {
    Some(String(anchor)) => {
      self.ids[here + "#" + anchor] = node
      self.outer[here + "#" + anchor] = base
      self.anchor_dynamic(here, anchor, node)
    }
    _ => ()
  }
  match members.get("$recursiveAnchor") {
    Some(True) => self.anchor_dynamic(here, "", node)
    _ => ()
  }
  // v1 makes an unknown format a schema this cannot read: `format` asserts
  // there, and an assertion nobody can make is not one to skip over silently.
  if self.draft == V1 {
    match members.get("format") {
      Some(String(name)) =>
        if !self.knows_format(name) {
          raise Broken(at=step(path, "format"), why="no such format: " + name)
        }
      _ => ()
    }
  }
  let next_depth = depth + 1
  for keyword, value in members {
    match keyword {
      "additionalProperties"
      | "additionalItems"
      | "contains"
      | "propertyNames"
      | "not"
      | "if"
      | "then"
      | "else"
      | "unevaluatedItems"
      | "unevaluatedProperties"
      | "contentSchema"
      | "items" =>
        match value {
          Array(schemas) =>
            for i = 0; i < schemas.length(); i = i + 1 {
              self.index(
                schemas[i],
                here,
                document,
                step(step(path, keyword), i.to_string()),
                next_depth,
              )
            }
          _ =>
            self.index(value, here, document, step(path, keyword), next_depth)
        }
      "allOf" | "anyOf" | "oneOf" | "prefixItems" =>
        match value {
          Array(schemas) =>
            for i = 0; i < schemas.length(); i = i + 1 {
              self.index(
                schemas[i],
                here,
                document,
                step(step(path, keyword), i.to_string()),
                next_depth,
              )
            }
          _ => ()
        }
      "properties"
      | "patternProperties"
      | "$defs"
      | "definitions"
      | "dependentSchemas"
      | "dependencies" =>
        match value {
          Object(schemas) =>
            for name, schema in schemas {
              self.index(
                schema,
                here,
                document,
                step(step(path, keyword), name),
                next_depth,
              )
            }
          _ => ()
        }
      "propertyDependencies" =>
        match value {
          Object(by_value) =>
            for name, choices in by_value {
              match choices {
                Object(schemas) =>
                  for held, schema in schemas {
                    self.index(
                      schema,
                      here,
                      document,
                      step(step(step(path, keyword), name), held),
                      next_depth,
                    )
                  }
                _ => ()
              }
            }
          _ => ()
        }
      _ => ()
    }
  }
}

///|
/// Try lazily fetching `document` through `self.resolver` once and indexing it.
fn Schema::load_remote(self : Schema, document : String) -> Json? {
  if document == "" || self.resolved_miss.contains(document) {
    return None
  }
  match self.resolver {
    Some(r) =>
      match r.resolve(document) {
        Some(remote) => {
          self.ids[document] = remote
          self.outer[document] = document
          self.index(remote, document, document, "", 0) catch {
            _ => ()
          }
          Some(remote)
        }
        None => {
          self.resolved_miss.insert(document)
          None
        }
      }
    None => None
  }
}

///|
/// The subschema a reference names, or `None` when nothing is there.
fn Schema::follow(
  self : Schema,
  base : String,
  reference : String,
) -> (Json, String)? {
  let resolved = resolve(base, reference)
  let (document, fragment) = split_fragment(resolved)
  if fragment.has_prefix("/") || fragment == "" {
    let root = if document == self.base || document == "" {
      Some(self.root)
    } else {
      match self.ids.get(document) {
        Some(found) => Some(found)
        None => self.load_remote(document)
      }
    }
    match root {
      Some(found) =>
        match pointer(found, fragment) {
          Some(node) =>
            Some(
              (
                node,
                self.outside(resolved, document + "#" + fragment, document),
              ),
            )
          None => None
        }
      None =>
        match self.ids.get(resolved) {
          Some(node) =>
            Some(
              (
                node,
                self.outside(resolved, document + "#" + fragment, document),
              ),
            )
          None => None
        }
    }
  } else {
    let direct = match self.ids.get(resolved) {
      Some(found) => Some(found)
      None =>
        if document != "" && document != self.base {
          let _ = self.load_remote(document)
          self.ids.get(resolved)
        } else {
          None
        }
    }
    match direct {
      Some(found) =>
        Some(
          (found, self.outside(resolved, document + "#" + fragment, document)),
        )
      None =>
        match self.ids.get("#" + fragment) {
          Some(found) =>
            Some(
              (found, self.outside("#" + fragment, "#" + fragment, document)),
            )
          None => None
        }
    }
  }
}

///|
/// The base in effect outside the node an address names.
fn Schema::outside(
  self : Schema,
  named : String,
  pointed : String,
  fallback : String,
) -> String {
  match self.outer.get(named) {
    Some(base) => base
    None =>
      match self.outer.get(pointed) {
        Some(base) => base
        None => fallback
      }
  }
}

///|
/// Record a dynamic anchor under the resource it belongs to.
fn Schema::anchor_dynamic(
  self : Schema,
  resource : String,
  anchor : String,
  node : Json,
) -> Unit {
  match self.dynamic.get(resource) {
    Some(anchors) => anchors[anchor] = node
    None => {
      let anchors : Map[String, Json] = Map::Map([])
      anchors[anchor] = node
      self.dynamic[resource] = anchors
    }
  }
}

///|
/// The schema a dynamic anchor names, taken from the outermost resource in the
/// current dynamic scope that has one by that name (2020-12 §8.2.3.2, v1 §8.2.3.2).
fn Schema::outermost(self : Schema, anchor : String) -> (Json, String)? {
  for resource in self.scope {
    match self.dynamic.get(resource) {
      Some(anchors) =>
        match anchors.get(anchor) {
          Some(found) => return Some((found, resource))
          None => ()
        }
      None => ()
    }
  }
  None
}

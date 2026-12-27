// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Branch-sound annotation collection (`Schema::annotations`, JSON Schema §7.7).

///|
/// One annotation collected from a valid evaluation branch (JSON Schema §7.7).
#derive(Eq, Debug)
pub(all) struct Annotation {
  /// Where in the instance, as a JSON Pointer.
  at : String
  /// Evaluation path in the schema.
  keyword_at : String
  /// Canonical schema resource URI + pointer, when known.
  absolute_at : String?
  /// The keyword that produced this annotation.
  keyword : String
  /// The annotation JSON value.
  value : Json
}

///|
pub extend Annotation with Eq::{equal, not_equal}

///|
pub extend Annotation with Debug::{to_repr}

///|
/// Collect every surviving annotation from validating `instance` against this
/// schema.
///
/// Only annotations from branches that succeeded are kept: a failing `anyOf`
/// or `oneOf` branch contributes nothing, and an invalid instance yields `[]`.
pub fn Schema::annotations(self : Schema, instance : Json) -> Array[Annotation] {
  self.reset_walk()
  let out : Array[Annotation] = []
  let ok = self.collect_ann(
    self.root,
    self.base,
    instance,
    "",
    "",
    out,
    Marks::new(),
  )
  if !ok {
    return []
  }
  out
}

///|
fn Schema::collect_ann(
  self : Schema,
  node : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
  out : Array[Annotation],
  marks : Marks,
) -> Bool {
  if !self.budget.enter_depth(at) {
    return false
  }
  defer self.budget.leave_depth()
  guard node is Object(members) else { return node is True }
  let here = match
    members.get(if self.draft == Draft4 { "id" } else { "$id" }) {
    Some(String(id)) => split_fragment(resolve(base, id)).0
    _ => base
  }
  let entered = here != base
  if entered {
    self.scope.push(here)
  }
  defer (if entered { self.scope.pop() |> ignore })
  if !self.probe_valid(node, base, value) {
    return false
  }
  let alone = !self.draft.vocabularies()
  if alone && members.get("$ref") is Some(String(reference)) {
    match self.follow(base, reference) {
      Some((target, outside)) =>
        return self.collect_ann(
          target,
          outside,
          value,
          at,
          step(spath, "$ref"),
          out,
          marks,
        )
      None => return false
    }
  }
  let local_ann : Array[Annotation] = []
  let own = Marks::new()
  for keyword, schema in members {
    let kpath = step(spath, keyword)
    self.push_keyword_ann(keyword, schema, value, at, kpath, local_ann)
    self.descend_ann(
      members, keyword, schema, here, value, at, spath, kpath, local_ann, own,
    )
  }
  marks.take(own)
  for a in local_ann {
    out.push(a)
  }
  true
}

///|
fn Schema::push_keyword_ann(
  self : Schema,
  keyword : String,
  schema : Json,
  value : Json,
  at : String,
  kpath : String,
  out : Array[Annotation],
) -> Unit {
  match annotation_of(keyword, schema) {
    Some(val) =>
      out.push({
        at,
        keyword_at: kpath,
        absolute_at: self.absolute_of(kpath),
        keyword,
        value: val,
      })
    None => ()
  }
  match self.extra.get(keyword) {
    Some((judged, asserts)) =>
      if !asserts {
        out.push({
          at,
          keyword_at: kpath,
          absolute_at: self.absolute_of(kpath),
          keyword,
          value: schema,
        })
      } else {
        match judged.judge(schema, value, { at, schema_at: kpath, }) {
          Annotate(annotation~) =>
            out.push({
              at,
              keyword_at: kpath,
              absolute_at: self.absolute_of(kpath),
              keyword,
              value: annotation,
            })
          _ => ()
        }
      }
    None => ()
  }
}

///|
fn Schema::descend_ann(
  self : Schema,
  members : Map[String, Json],
  keyword : String,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  spath : String,
  kpath : String,
  out : Array[Annotation],
  own : Marks,
) -> Unit {
  match keyword {
    "$ref" =>
      if schema is String(reference) {
        match self.follow(here, reference) {
          Some((target, outside)) =>
            self.collect_ann(target, outside, value, at, kpath, out, own)
            |> ignore
          None => ()
        }
      }
    "allOf" =>
      if schema is Array(branches) {
        for i = 0; i < branches.length(); i = i + 1 {
          self.collect_ann(
            branches[i],
            here,
            value,
            at,
            step(kpath, i.to_string()),
            out,
            own,
          )
          |> ignore
        }
      }
    "anyOf" =>
      if schema is Array(branches) {
        for i = 0; i < branches.length(); i = i + 1 {
          let sub_ann : Array[Annotation] = []
          let branch = Marks::new()
          if self.collect_ann(
              branches[i],
              here,
              value,
              at,
              step(kpath, i.to_string()),
              sub_ann,
              branch,
            ) {
            own.take(branch)
            for a in sub_ann {
              out.push(a)
            }
          }
        }
      }
    "oneOf" =>
      if schema is Array(branches) {
        let mut count = 0
        let mut win_ann : Array[Annotation] = []
        let winner = Marks::new()
        for i = 0; i < branches.length(); i = i + 1 {
          let sub_ann : Array[Annotation] = []
          let branch = Marks::new()
          if self.collect_ann(
              branches[i],
              here,
              value,
              at,
              step(kpath, i.to_string()),
              sub_ann,
              branch,
            ) {
            count = count + 1
            if count == 1 {
              win_ann = sub_ann
              winner.take(branch)
            }
          }
        }
        if count == 1 {
          own.take(winner)
          for a in win_ann {
            out.push(a)
          }
        }
      }
    "if" => {
      let if_ann : Array[Annotation] = []
      let taken = self.collect_ann(schema, here, value, at, kpath, if_ann, own)
      if taken {
        for a in if_ann {
          out.push(a)
        }
      }
      let arm = if taken { "then" } else { "else" }
      match members.get(arm) {
        Some(consequent) =>
          self.collect_ann(
            consequent,
            here,
            value,
            at,
            step(spath, arm),
            out,
            own,
          )
          |> ignore
        None => ()
      }
    }
    "properties" =>
      if schema is Object(schemas) && value is Object(instance) {
        for name, sub in schemas {
          if instance.get(name) is Some(held) {
            self.collect_ann(
              sub,
              here,
              held,
              step(at, name),
              step(kpath, name),
              out,
              Marks::new(),
            )
            |> ignore
          }
        }
      }
    "prefixItems" =>
      if self.draft.prefix_items() &&
        schema is Array(schemas) &&
        value is Array(items) {
        for i = 0; i < schemas.length() && i < items.length(); i = i + 1 {
          self.collect_ann(
            schemas[i],
            here,
            items[i],
            step(at, i.to_string()),
            step(kpath, i.to_string()),
            out,
            Marks::new(),
          )
          |> ignore
        }
      }
    "items" =>
      if value is Array(items) {
        let modern = self.draft.prefix_items()
        let from = if modern {
          match members.get("prefixItems") {
            Some(Array(ps)) => ps.length()
            _ => 0
          }
        } else {
          0
        }
        match (modern, schema) {
          (false, Array(schemas)) =>
            for i = 0; i < schemas.length() && i < items.length(); i = i + 1 {
              self.collect_ann(
                schemas[i],
                here,
                items[i],
                step(at, i.to_string()),
                step(kpath, i.to_string()),
                out,
                Marks::new(),
              )
              |> ignore
            }
          _ =>
            for i = from; i < items.length(); i = i + 1 {
              self.collect_ann(
                schema,
                here,
                items[i],
                step(at, i.to_string()),
                kpath,
                out,
                Marks::new(),
              )
              |> ignore
            }
        }
      }
    _ => ()
  }
}

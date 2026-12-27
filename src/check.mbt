// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Main evaluation dispatch: one keyword at a time, routing references and
// applicators into `apply.mbt` and assertions into `scalar.mbt`, `array.mbt`,
// `object.mbt`, `format.mbt`, and `content.mbt`.

///|
/// Whether `value` validates against `node`, recording every reason in `sink`
/// when the caller asked for them.
///
/// `marks` is what this schema evaluated, which is what an `unevaluated*` keyword
/// in a *neighbouring* schema asks about. `base` is the URI a reference here
/// resolves against, which changes as `$id` changes it.
fn Schema::check(
  self : Schema,
  node : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  if !self.budget.enter_depth(at) {
    return note(sink, at, spath, "maximum depth exceeded")
  }
  defer self.budget.leave_depth()
  match node {
    True => return true
    False => return note(sink, at, spath, "no instance validates against false")
    Object(members) => {
      let here = match
        members.get(if self.draft == Draft4 { "id" } else { "$id" }) {
        Some(String(id)) => split_fragment(resolve(base, id)).0
        _ => base
      }
      // Entering a schema resource is what makes the dynamic scope grow, and
      // what a `$dynamicRef` inside it resolves against.
      let entered = here != base
      if entered {
        self.scope.push(here)
      }
      defer (if entered { self.scope.pop() |> ignore })
      let own = Marks::new()
      let mut ok = true
      // Before 2019-09 a `$ref` is the whole schema: everything beside it is
      // ignored, which is why a document from then puts nothing beside one.
      let alone = !self.draft.vocabularies()
      if alone && members.get("$ref") is Some(String(reference)) {
        return self.refer(
          reference,
          base,
          value,
          at,
          step(spath, "$ref"),
          sink,
          marks,
        )
      }
      for keyword, schema in members {
        if self.budget.halted() {
          ok = false
          break
        }
        if !self.asserts && asserted(keyword) {
          continue
        }
        if !reported(keyword) {
          continue
        }
        let kpath = step(spath, keyword)
        let reasons : Array[OutputUnit] = []
        let inner : Array[OutputUnit]? = if sink is None {
          None
        } else {
          Some(reasons)
        }
        let mut given : Json? = None
        let passed = match keyword {
          "$ref" =>
            match schema {
              String(reference) =>
                self.refer(reference, here, value, at, kpath, inner, own)
              _ => true
            }
          "$dynamicRef" | "$recursiveRef" =>
            match schema {
              String(reference) =>
                self.refer_dynamic(
                  reference, here, value, at, kpath, inner, own,
                )
              _ => true
            }
          "type" => self.check_type(schema, value, at, kpath, inner)
          "enum" =>
            match schema {
              Array(allowed) =>
                if allowed.search_by(one => same(one, value)) is Some(_) {
                  true
                } else {
                  note(inner, at, kpath, "not one of the allowed values")
                }
              _ => true
            }
          "const" =>
            if same(schema, value) {
              true
            } else {
              note(inner, at, kpath, "not the constant value")
            }
          "multipleOf" =>
            match (schema, value) {
              (Number(divisor, ..), Number(number, ..)) =>
                if multiple_of(number, divisor) {
                  true
                } else {
                  note(inner, at, kpath, "not a multiple")
                }
              _ => true
            }
          "maximum" =>
            self.check_bound(members, schema, value, at, kpath, inner, true)
          "minimum" =>
            self.check_bound(members, schema, value, at, kpath, inner, false)
          "exclusiveMaximum" =>
            match (schema, value) {
              (Number(limit, ..), Number(number, ..)) =>
                if number < limit {
                  true
                } else {
                  note(inner, at, kpath, "above the maximum")
                }
              _ => true
            }
          "exclusiveMinimum" =>
            match (schema, value) {
              (Number(limit, ..), Number(number, ..)) =>
                if number > limit {
                  true
                } else {
                  note(inner, at, kpath, "below the minimum")
                }
              _ => true
            }
          "maxLength" =>
            self.check_length(schema, value, at, kpath, inner, true)
          "minLength" =>
            self.check_length(schema, value, at, kpath, inner, false)
          "format" => self.check_format(schema, value, at, kpath, inner)
          "pattern" =>
            match (schema, value) {
              (String(expression), String(text)) =>
                if self.matches(expression, text) {
                  true
                } else {
                  note(inner, at, kpath, "does not match the pattern")
                }
              _ => true
            }
          "contentEncoding" | "contentMediaType" | "contentSchema" =>
            self.check_content(
              members, keyword, schema, here, value, at, kpath, inner,
            )
          "prefixItems" | "items" | "additionalItems" =>
            self.check_items(
              members, keyword, schema, here, value, at, spath, inner, own,
            )
          "contains" =>
            self.check_contains(
              members, schema, here, value, at, kpath, inner, own,
            )
          "maxItems" =>
            match (schema, value) {
              (Number(limit, ..), Array(items)) =>
                if items.length() <= limit.to_int() {
                  true
                } else {
                  note(inner, at, kpath, "more items than allowed")
                }
              _ => true
            }
          "minItems" =>
            match (schema, value) {
              (Number(limit, ..), Array(items)) =>
                if items.length() >= limit.to_int() {
                  true
                } else {
                  note(inner, at, kpath, "fewer items than allowed")
                }
              _ => true
            }
          "uniqueItems" =>
            match (schema, value) {
              (True, Array(items)) =>
                if unique(items) {
                  true
                } else {
                  note(inner, at, kpath, "two items are equal")
                }
              _ => true
            }
          "properties" | "patternProperties" | "additionalProperties" =>
            self.check_properties(
              members, keyword, schema, here, value, at, spath, inner, own,
            )
          "propertyNames" =>
            self.check_property_names(schema, here, value, at, kpath, inner)
          "required" => self.check_required(schema, value, at, kpath, inner)
          "maxProperties" =>
            match (schema, value) {
              (Number(limit, ..), Object(instance)) =>
                if instance.length() <= limit.to_int() {
                  true
                } else {
                  note(inner, at, kpath, "more properties than allowed")
                }
              _ => true
            }
          "minProperties" =>
            match (schema, value) {
              (Number(limit, ..), Object(instance)) =>
                if instance.length() >= limit.to_int() {
                  true
                } else {
                  note(inner, at, kpath, "fewer properties than allowed")
                }
              _ => true
            }
          "dependencies" | "dependentRequired" | "dependentSchemas" =>
            self.check_dependencies(
              keyword, schema, here, value, at, kpath, inner, own,
            )
          "propertyDependencies" =>
            self.check_property_dependencies(
              schema, here, value, at, kpath, inner, own,
            )
          "allOf" =>
            self.check_all_of(schema, here, value, at, kpath, inner, own)
          "anyOf" =>
            self.check_any_of(schema, here, value, at, kpath, inner, own)
          "oneOf" =>
            self.check_one_of(schema, here, value, at, kpath, inner, own)
          "not" => self.check_not(schema, here, value, at, kpath, inner)
          "if" =>
            self.check_if(
              members, schema, here, value, at, spath, kpath, inner, own,
            )
          "then" | "else" => true
          _ =>
            match self.extra.get(keyword) {
              Some((judged, asserts)) =>
                if !asserts {
                  given = Some(schema)
                  true
                } else {
                  match judged.judge(schema, value, { at, schema_at: kpath, }) {
                    Accept => true
                    Annotate(annotation~) => {
                      given = Some(annotation)
                      true
                    }
                    Refuse(why~) => note(inner, at, kpath, why)
                  }
                }
              None => true
            }
        }
        match sink {
          Some(list) => {
            if !passed {
              let _ = self.budget.note_error(at)
            }
            let (error, children) = fold(reasons, kpath, at)
            list.push({
              valid: passed,
              keyword_at: kpath,
              absolute_at: None,
              at,
              error,
              annotation: match annotation_of(keyword, schema) {
                Some(found) => Some(found)
                None => given
              },
              children,
            })
          }
          None => ()
        }
        if !passed {
          ok = false
          if sink is None || self.budget.halted() {
            break
          }
        }
      }
      if ok && self.draft.vocabularies() && !self.budget.halted() {
        ok = self.check_unevaluated(members, here, value, at, spath, sink, own)
      }
      if ok {
        marks.take(own)
      }
      ok
    }
    _ => true
  }
}

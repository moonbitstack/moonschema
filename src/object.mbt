// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Object keywords: `properties`, `patternProperties`, `additionalProperties`,
// `propertyNames`, `required`, `dependencies`, `dependentRequired`,
// `dependentSchemas`, and v1 `propertyDependencies`.

///|
/// `properties`, `patternProperties` and `additionalProperties`, which read the
/// same object and have to agree on which held each of them owns.
fn Schema::check_properties(
  self : Schema,
  members : Map[String, Json],
  keyword : String,
  schema : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  guard value is Object(instance) else { return true }
  let mut every = true
  match keyword {
    "properties" =>
      match schema {
        Object(schemas) =>
          for name, subschema in schemas {
            match instance.get(name) {
              Some(held) =>
                if self.check(
                    subschema,
                    base,
                    held,
                    step(at, name),
                    step(step(spath, keyword), name),
                    sink,
                    Marks::new(),
                  ) {
                  marks.props.insert(name)
                } else {
                  every = false
                  if sink is None || self.budget.halted() {
                    break
                  }
                }
              None => ()
            }
          }
        _ => ()
      }
    "patternProperties" =>
      match schema {
        Object(schemas) =>
          for expression, subschema in schemas {
            for name, held in instance {
              if self.matches(expression, name) {
                if self.check(
                    subschema,
                    base,
                    held,
                    step(at, name),
                    step(step(spath, keyword), expression),
                    sink,
                    Marks::new(),
                  ) {
                  marks.props.insert(name)
                } else {
                  every = false
                  if sink is None || self.budget.halted() {
                    break
                  }
                }
              }
            }
            if !every && (sink is None || self.budget.halted()) {
              break
            }
          }
        _ => ()
      }
    "additionalProperties" => {
      let named = match members.get("properties") {
        Some(Object(schemas)) => schemas
        _ => Map::Map([])
      }
      let patterns = match members.get("patternProperties") {
        Some(Object(schemas)) => schemas
        _ => Map::Map([])
      }
      for name, held in instance {
        if named.get(name) is Some(_) {
          continue
        }
        let mut covered = false
        for expression, _ in patterns {
          if self.matches(expression, name) {
            covered = true
            break
          }
        }
        if covered {
          continue
        }
        if self.check(
            schema,
            base,
            held,
            step(at, name),
            step(spath, keyword),
            sink,
            Marks::new(),
          ) {
          marks.props.insert(name)
        } else {
          every = false
          if sink is None || self.budget.halted() {
            break
          }
        }
      }
    }
    _ => ()
  }
  every
}

///|
/// `propertyNames`: every key of the object must validate as a JSON string.
fn Schema::check_property_names(
  self : Schema,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  kpath : String,
  inner : Array[OutputUnit]?,
) -> Bool {
  match value {
    Object(instance) => {
      let mut every = true
      for name, _ in instance {
        if !self.check(
            schema,
            here,
            Json::string(name),
            step(at, name),
            kpath,
            inner,
            Marks::new(),
          ) {
          every = false
          if inner is None || self.budget.halted() {
            break
          }
        }
      }
      every
    }
    _ => true
  }
}

///|
/// `required`: every named key must exist on an object instance.
fn Schema::check_required(
  self : Schema,
  schema : Json,
  value : Json,
  at : String,
  kpath : String,
  inner : Array[OutputUnit]?,
) -> Bool {
  ignore(self)
  match (schema, value) {
    (Array(names), Object(instance)) => {
      let mut every = true
      for name in names {
        match name {
          String(text) =>
            if instance.get(text) is None {
              every = note(inner, at, kpath, "missing " + text)
              if inner is None {
                break
              }
            }
          _ => ()
        }
      }
      every
    }
    _ => true
  }
}

///|
/// `dependencies` and the two keywords 2019-09 split it into.
fn Schema::check_dependencies(
  self : Schema,
  keyword : String,
  schema : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  guard value is Object(instance) && schema is Object(entries) else {
    return true
  }
  let split = self.draft.vocabularies()
  if (keyword == "dependencies" && split) ||
    (keyword != "dependencies" && !split) {
    return true
  }
  let mut every = true
  for name, requirement in entries {
    if instance.get(name) is None {
      continue
    }
    let ok = match requirement {
      Array(names) => {
        let mut all = true
        for needed in names {
          if needed is String(text) && instance.get(text) is None {
            all = note(sink, at, spath, "missing " + text)
          }
        }
        all
      }
      _ => {
        if keyword == "dependentRequired" {
          continue
        }
        let inner = Marks::new()
        let passed = self.check(
          requirement,
          base,
          value,
          at,
          step(spath, name),
          sink,
          inner,
        )
        if passed {
          marks.take(inner)
        }
        passed
      }
    }
    if !ok {
      every = false
      if sink is None || self.budget.halted() {
        break
      }
    }
  }
  every
}

///|
/// `propertyDependencies`, which v1 added: one property's *value* picks the
/// subschema the whole instance is then validated against.
fn Schema::check_property_dependencies(
  self : Schema,
  schema : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  if self.draft != V1 {
    return true
  }
  guard schema is Object(dependencies) else { return true }
  guard value is Object(instance) else { return true }
  let mut every = true
  for name, by_value in dependencies {
    guard by_value is Object(choices) else { continue }
    match instance.get(name) {
      Some(String(held)) =>
        match choices.get(held) {
          Some(subschema) => {
            let inner = Marks::new()
            if self.check(
                subschema,
                base,
                value,
                at,
                step(step(spath, name), held),
                sink,
                inner,
              ) {
              marks.take(inner)
            } else {
              every = false
              if sink is None || self.budget.halted() {
                break
              }
            }
          }
          None => ()
        }
      _ => ()
    }
  }
  every
}

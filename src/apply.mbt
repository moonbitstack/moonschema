// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Boolean applicators (`allOf`, `anyOf`, `oneOf`, `not`, `if`/`then`/`else`),
// reference resolution (`$ref`, `$dynamicRef`, `$recursiveRef`), and
// annotation-aware `unevaluatedItems` / `unevaluatedProperties`.

///|
/// `allOf`: every branch must validate; annotations from all branches merge.
fn Schema::check_all_of(
  self : Schema,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  kpath : String,
  inner : Array[OutputUnit]?,
  own : Marks,
) -> Bool {
  match schema {
    Array(branches) => {
      let mut every = true
      for i = 0; i < branches.length(); i = i + 1 {
        let branch = Marks::new()
        if self.check(
            branches[i],
            here,
            value,
            at,
            step(kpath, i.to_string()),
            inner,
            branch,
          ) {
          own.take(branch)
        } else {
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
/// `anyOf`: at least one branch must validate; only passing branches contribute
/// annotations into `own`.
fn Schema::check_any_of(
  self : Schema,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  kpath : String,
  inner : Array[OutputUnit]?,
  own : Marks,
) -> Bool {
  match schema {
    Array(branches) => {
      let mut any = false
      for i = 0; i < branches.length(); i = i + 1 {
        let branch = Marks::new()
        // A branch that fails is not a fault of the instance: only every branch
        // failing is, so the reasons are dropped here.
        if self.check(
            branches[i],
            here,
            value,
            at,
            step(kpath, i.to_string()),
            None,
            branch,
          ) {
          own.take(branch)
          any = true
        }
        if self.budget.halted() {
          return false
        }
      }
      if any {
        true
      } else {
        note(inner, at, kpath, "no branch validated")
      }
    }
    _ => true
  }
}

///|
/// `oneOf`: exactly one branch must validate; only that single winning branch
/// contributes annotations into `own`.
fn Schema::check_one_of(
  self : Schema,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  kpath : String,
  inner : Array[OutputUnit]?,
  own : Marks,
) -> Bool {
  match schema {
    Array(branches) => {
      let mut count = 0
      let winner = Marks::new()
      for i = 0; i < branches.length(); i = i + 1 {
        let branch = Marks::new()
        if self.check(
            branches[i],
            here,
            value,
            at,
            step(kpath, i.to_string()),
            None,
            branch,
          ) {
          count = count + 1
          if count == 1 {
            winner.take(branch)
          }
        }
        if self.budget.halted() {
          return false
        }
      }
      if count == 1 {
        own.take(winner)
        true
      } else if count == 0 {
        note(inner, at, kpath, "no branch validated")
      } else {
        note(
          inner,
          at,
          kpath,
          count.to_string() + " branches validated, not one",
        )
      }
    }
    _ => true
  }
}

///|
/// `not`: succeeds iff the subschema fails; negated subschemas contribute no
/// annotations.
fn Schema::check_not(
  self : Schema,
  schema : Json,
  here : String,
  value : Json,
  at : String,
  kpath : String,
  inner : Array[OutputUnit]?,
) -> Bool {
  if self.check(schema, here, value, at, kpath, None, Marks::new()) {
    note(inner, at, kpath, "validated against the negated schema")
  } else {
    !self.budget.halted()
  }
}

///|
/// `if` never fails on its own: it picks which of `then` and `else` applies,
/// and only passing subschemas contribute annotations.
fn Schema::check_if(
  self : Schema,
  members : Map[String, Json],
  schema : Json,
  here : String,
  value : Json,
  at : String,
  spath : String,
  kpath : String,
  inner : Array[OutputUnit]?,
  own : Marks,
) -> Bool {
  let branch = Marks::new()
  let taken = self.check(schema, here, value, at, kpath, None, branch)
  if self.budget.halted() {
    return false
  }
  if taken {
    own.take(branch)
  }
  let arm = if taken { "then" } else { "else" }
  match members.get(arm) {
    Some(consequent) => {
      let arm_marks = Marks::new()
      if self.check(
          consequent,
          here,
          value,
          at,
          step(spath, arm),
          inner,
          arm_marks,
        ) {
        own.take(arm_marks)
        true
      } else {
        false
      }
    }
    None => true
  }
}

///|
/// `unevaluatedItems` and `unevaluatedProperties`, which apply to whatever every
/// other keyword in this schema — and every in-place applicator it reached —
/// left untouched.
fn Schema::check_unevaluated(
  self : Schema,
  members : Map[String, Json],
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  let mut every = true
  match (members.get("unevaluatedItems"), value) {
    (Some(schema), Array(items)) =>
      if !marks.all_items {
        for index = 0; index < items.length(); index = index + 1 {
          if marks.idx.contains(index) {
            continue
          }
          if self.check(
              schema,
              base,
              items[index],
              step(at, index.to_string()),
              step(spath, "unevaluatedItems"),
              sink,
              Marks::new(),
            ) {
            marks.idx.insert(index)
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
  match (members.get("unevaluatedProperties"), value) {
    (Some(schema), Object(instance)) =>
      for name, held in instance {
        if marks.props.contains(name) {
          continue
        }
        if self.check(
            schema,
            base,
            held,
            step(at, name),
            step(spath, "unevaluatedProperties"),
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
    _ => ()
  }
  every
}

///|
/// Follow a `$ref` and validate against what it names.
fn Schema::refer(
  self : Schema,
  reference : String,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  if !self.budget.enter_ref(at, reference) {
    return note(sink, at, spath, "maximum $ref hops exceeded")
  }
  defer self.budget.leave_ref()
  match self.follow(base, reference) {
    Some((target, outside)) => {
      let inner = Marks::new()
      let resource = split_fragment(resolve(base, reference)).0
      let entered = resource != "" && resource != base
      if entered {
        self.scope.push(resource)
      }
      defer (if entered { self.scope.pop() |> ignore })
      let ok = self.check(target, outside, value, at, spath, sink, inner)
      if ok {
        marks.take(inner)
      }
      ok
    }
    None => note(sink, at, spath, "reference resolves to nothing")
  }
}

///|
/// Follow a `$dynamicRef` or a `$recursiveRef`, which land on the outermost
/// anchor of the same name rather than the nearest (2020-12 §8.2.3.2).
fn Schema::refer_dynamic(
  self : Schema,
  reference : String,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  if !self.budget.enter_ref(at, reference) {
    return note(sink, at, spath, "maximum $ref hops exceeded")
  }
  defer self.budget.leave_ref()
  let name = if reference == "#" { "" } else { split_fragment(reference).1 }
  let target = if self.draft == V1 {
    self.outermost(name)
  } else {
    let landed = self.follow(base, reference)
    let dynamic = match landed {
      Some((Object(members), _)) =>
        if name == "" {
          members.get("$recursiveAnchor") is Some(True)
        } else {
          match members.get("$dynamicAnchor") {
            Some(String(found)) => found == name
            _ => false
          }
        }
      _ => false
    }
    if dynamic {
      match self.outermost(name) {
        Some(found) => Some(found)
        None => landed
      }
    } else {
      landed
    }
  }
  match target {
    Some((found, outside)) => {
      let inner = Marks::new()
      let ok = self.check(found, outside, value, at, spath, sink, inner)
      if ok {
        marks.take(inner)
      }
      ok
    }
    None => note(sink, at, spath, "reference resolves to nothing")
  }
}

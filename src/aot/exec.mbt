// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Zero-`OutputUnit` flat bytecode VM executing `CompiledSchema` with 100%
// verdict parity against `@moonschema.Schema::valid`.

///|
priv struct AotMarks {
  props : Set[String]
  idx : Set[Int32]
  mut all_items : Bool
}

///|
fn AotMarks::new() -> AotMarks {
  { props: Set::Set([]), idx: Set::Set([]), all_items: false, }
}

///|
fn AotMarks::take(self : AotMarks, other : AotMarks) -> Unit {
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
priv struct Vm {
  plan : CompiledSchema
  scope : Array[String]
  mut depth : Int32
  mut ref_hops : Int32
  mut exceeded : @moonschema.Exceeded?
}

///|
/// Validate `instance` using the compiled flat bytecode (zero `OutputUnit`
/// allocation `Flag` fast path).
pub fn CompiledSchema::valid(self : CompiledSchema, instance : Json) -> Bool {
  let vm : Vm = {
    plan: self,
    scope: if self.uses_scope {
      [self.base]
    } else {
      []
    },
    depth: 0,
    ref_hops: 0,
    exceeded: None,
  }
  let root_marks = if self.uses_marks { Some(AotMarks::new()) } else { None }
  vm.eval(self.root_slot, instance, root_marks)
}

///|
/// Like [`CompiledSchema::valid`], raising [`@moonschema.Exceeded`] if
/// `max_depth` or `max_ref_hops` is breached.
pub fn CompiledSchema::check_valid(
  self : CompiledSchema,
  instance : Json,
) -> Bool raise @moonschema.Exceeded {
  let vm : Vm = {
    plan: self,
    scope: if self.uses_scope {
      [self.base]
    } else {
      []
    },
    depth: 0,
    ref_hops: 0,
    exceeded: None,
  }
  let root_marks = if self.uses_marks { Some(AotMarks::new()) } else { None }
  let ok = vm.eval(self.root_slot, instance, root_marks)
  match vm.exceeded {
    Some(err) => raise err
    None => ok
  }
}

///|
/// Return faults for `instance`, using the fast bytecode path to short-circuit
/// valid instances with zero allocations.
pub fn CompiledSchema::faults(
  self : CompiledSchema,
  instance : Json,
) -> Array[@moonschema.Fault] {
  if self.valid(instance) {
    []
  } else {
    self.source.faults(instance)
  }
}

///|
/// Produce a §12 [`@moonschema.Report`]; `Flag` executes purely on the compiled
/// bytecode with zero `OutputUnit` allocations.
pub fn CompiledSchema::report(
  self : CompiledSchema,
  instance : Json,
  output~ : @moonschema.Output = @moonschema.output,
) -> @moonschema.Report {
  match output {
    Flag => { valid: self.valid(instance), units: [], }
    _ => self.source.report(instance, output~)
  }
}

///|
fn Vm::eval(self : Vm, slot : Int32, value : Json, marks : AotMarks?) -> Bool {
  let max_d = self.plan.config.max_depth
  if max_d > 0 && self.depth >= max_d {
    if self.exceeded is None {
      self.exceeded = Some(Depth(limit=max_d, at=""))
    }
    return false
  }
  self.depth = self.depth + 1
  defer {
    self.depth = self.depth - 1
  }
  match self.plan.nodes[slot] {
    AlwaysTrue => true
    AlwaysFalse => false
    Plan(p) => self.eval_plan(p, value, marks)
  }
}

///|
fn Vm::match_regex(self : Vm, slot : Int32, text : String) -> Bool {
  match self.plan.regexes[slot] {
    Some(regex) => (regex.search(text) catch { _ => None }) is Some(_)
    None => false
  }
}

///|
fn Vm::follow_ref(
  self : Vm,
  slot : Int32,
  resource : String,
  raw : String,
  base : String,
  value : Json,
  marks : AotMarks?,
) -> Bool {
  let max_h = self.plan.config.max_ref_hops
  if max_h > 0 && self.ref_hops >= max_h {
    if self.exceeded is None {
      self.exceeded = Some(RefHops(limit=max_h, at="", target=raw))
    }
    return false
  }
  if slot < 0 {
    return false
  }
  self.ref_hops = self.ref_hops + 1
  defer {
    self.ref_hops = self.ref_hops - 1
  }
  let entered = self.plan.uses_scope && resource != "" && resource != base
  if entered {
    self.scope.push(resource)
  }
  defer (if entered { self.scope.pop() |> ignore })
  let inner = if marks is Some(_) { Some(AotMarks::new()) } else { None }
  let ok = self.eval(slot, value, inner)
  if ok {
    match (marks, inner) {
      (Some(m), Some(i)) => m.take(i)
      _ => ()
    }
  }
  ok
}

///|
fn Vm::follow_dynamic(
  self : Vm,
  dref : DynRef,
  value : Json,
  marks : AotMarks?,
) -> Bool {
  let max_h = self.plan.config.max_ref_hops
  if max_h > 0 && self.ref_hops >= max_h {
    if self.exceeded is None {
      self.exceeded = Some(RefHops(limit=max_h, at="", target=dref.raw))
    }
    return false
  }
  self.ref_hops = self.ref_hops + 1
  defer {
    self.ref_hops = self.ref_hops - 1
  }
  let mut target_slot = dref.fallback_slot
  if dref.dynamic {
    for res in self.scope {
      if self.plan.dynamic_slots.get(res) is Some(anchors) &&
        anchors.get(dref.name) is Some(found) {
        target_slot = found
        break
      }
    }
  }
  if target_slot < 0 {
    return false
  }
  let inner = if marks is Some(_) { Some(AotMarks::new()) } else { None }
  let ok = self.eval(target_slot, value, inner)
  if ok {
    match (marks, inner) {
      (Some(m), Some(i)) => m.take(i)
      _ => ()
    }
  }
  ok
}

///|
fn Vm::eval_plan(
  self : Vm,
  p : NodePlan,
  value : Json,
  marks : AotMarks?,
) -> Bool {
  let entered = self.plan.uses_scope && p.enters_scope
  if entered {
    self.scope.push(p.here)
  }
  defer (if entered { self.scope.pop() |> ignore })
  if p.ref_alone {
    return self.follow_ref(
      p.ref_slot,
      p.ref_resource,
      p.ref_raw,
      p.here,
      value,
      marks,
    )
  }
  if p.type_mask != MASK_ANY && (value_mask(value) & p.type_mask) == 0 {
    return false
  }
  if p.const_idx >= 0 && !aot_same(self.plan.consts[p.const_idx], value) {
    return false
  }
  if p.enum_idx >= 0 {
    let allowed = self.plan.enums[p.enum_idx]
    if allowed.search_by(one => aot_same(one, value)) is None {
      return false
    }
  }
  if !self.eval_scalars(p, value) {
    return false
  }
  let own : AotMarks? = if marks is Some(_) ||
    p.uneval_items_slot >= 0 ||
    p.uneval_props_slot >= 0 {
    Some(AotMarks::new())
  } else {
    None
  }
  if p.ref_slot != -1 &&
    !self.follow_ref(p.ref_slot, p.ref_resource, p.ref_raw, p.here, value, own) {
    return false
  }
  if p.dyn_ref is Some(dr) && !self.follow_dynamic(dr, value, own) {
    return false
  }
  if !self.eval_containers(p, value, own) ||
    !self.eval_applicators(p, value, own) {
    return false
  }
  for pair in p.extra {
    if !self.plan.source.check_extra_keyword(pair.0, pair.1, value, "", "") {
      return false
    }
  }
  if (p.uneval_items_slot >= 0 || p.uneval_props_slot >= 0) &&
    own is Some(m) &&
    !self.eval_unevaluated(p, value, m) {
    return false
  }
  match (marks, own) {
    (Some(parent), Some(o)) => parent.take(o)
    _ => ()
  }
  true
}

// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// VM scalar, container, applicator, and unevaluated instruction execution.

///|
fn Vm::eval_scalars(self : Vm, p : NodePlan, value : Json) -> Bool {
  match value {
    Number(num, ..) => {
      if p.has_min && !(num >= p.min_val) {
        return false
      }
      if p.has_excl_min && !(num > p.excl_min) {
        return false
      }
      if p.has_max && !(num <= p.max_val) {
        return false
      }
      if p.has_excl_max && !(num < p.excl_max) {
        return false
      }
      if p.has_multiple && !aot_multiple_of(num, p.multiple_of) {
        return false
      }
      true
    }
    String(text) => {
      if p.min_len >= 0 || p.max_len >= 0 {
        let len = @moonschema.measure_length(text, self.plan.config.length_mode)
        if (p.min_len >= 0 && len < p.min_len) ||
          (p.max_len >= 0 && len > p.max_len) {
          return false
        }
      }
      if p.pattern_slot >= 0 && !self.match_regex(p.pattern_slot, text) {
        return false
      }
      if p.format_name is Some(fname) &&
        !self.plan.source.check_format_name(fname, text) {
        return false
      }
      if p.content_members is Some(cm) &&
        !self.plan.source.check_content_node(cm, text) {
        return false
      }
      true
    }
    _ => true
  }
}

///|
fn Vm::eval_containers(
  self : Vm,
  p : NodePlan,
  value : Json,
  own : AotMarks?,
) -> Bool {
  match value {
    Array(items) => self.eval_array(p, items, own)
    Object(inst) => self.eval_object(p, inst, value, own)
    _ => true
  }
}

///|
fn Vm::eval_array(
  self : Vm,
  p : NodePlan,
  items : Array[Json],
  own : AotMarks?,
) -> Bool {
  if (p.min_items >= 0 && items.length() < p.min_items) ||
    (p.max_items >= 0 && items.length() > p.max_items) {
    return false
  }
  if p.unique_items && !aot_unique(items) {
    return false
  }
  for i = 0; i < p.prefix_slots.length() && i < items.length(); i = i + 1 {
    if !self.eval(p.prefix_slots[i], items[i], None) {
      return false
    }
    if own is Some(m) {
      m.idx.insert(i)
    }
  }
  if p.items_slot >= 0 {
    for i = p.items_from; i < items.length(); i = i + 1 {
      if !self.eval(p.items_slot, items[i], None) {
        return false
      }
      if own is Some(m) {
        m.idx.insert(i)
      }
    }
    if own is Some(m) && p.items_from == 0 {
      m.all_items = true
    }
  }
  if p.contains_slot >= 0 {
    let mut found = 0
    for i = 0; i < items.length(); i = i + 1 {
      if self.eval(p.contains_slot, items[i], None) {
        found = found + 1
        if own is Some(m) {
          m.idx.insert(i)
        }
      }
      if self.exceeded is Some(_) {
        return false
      }
    }
    if found < p.min_contains || (p.max_contains >= 0 && found > p.max_contains) {
      return false
    }
  }
  true
}

///|
fn Vm::eval_object(
  self : Vm,
  p : NodePlan,
  inst : Map[String, Json],
  value : Json,
  own : AotMarks?,
) -> Bool {
  if (p.min_props >= 0 && inst.length() < p.min_props) ||
    (p.max_props >= 0 && inst.length() > p.max_props) {
    return false
  }
  for req in p.required {
    if inst.get(req) is None {
      return false
    }
  }
  for pair in p.props {
    if inst.get(pair.0) is Some(held) {
      if !self.eval(pair.1, held, None) {
        return false
      }
      if own is Some(m) {
        m.props.insert(pair.0)
      }
    }
  }
  for pair in p.pattern_props {
    for name, held in inst {
      if self.match_regex(pair.0, name) {
        if !self.eval(pair.1, held, None) {
          return false
        }
        if own is Some(m) {
          m.props.insert(name)
        }
      }
    }
  }
  if p.add_props_slot >= 0 {
    for name, held in inst {
      if p.named_props.contains(name) {
        continue
      }
      let mut cov = false
      for pair in p.pattern_props {
        if self.match_regex(pair.0, name) {
          cov = true
          break
        }
      }
      if !cov {
        if !self.eval(p.add_props_slot, held, None) {
          return false
        }
        if own is Some(m) {
          m.props.insert(name)
        }
      }
    }
  }
  if p.prop_names_slot >= 0 {
    for name, _ in inst {
      if !self.eval(p.prop_names_slot, Json::string(name), None) {
        return false
      }
    }
  }
  for pair in p.dep_req {
    if inst.get(pair.0) is Some(_) {
      for needed in pair.1 {
        if inst.get(needed) is None {
          return false
        }
      }
    }
  }
  for pair in p.dep_schemas {
    if inst.get(pair.0) is Some(_) {
      let inner = if own is Some(_) { Some(AotMarks::new()) } else { None }
      if !self.eval(pair.1, value, inner) {
        return false
      }
      match (own, inner) {
        (Some(m), Some(i)) => m.take(i)
        _ => ()
      }
    }
  }
  for pair in p.prop_deps {
    if inst.get(pair.0) is Some(String(held)) {
      for choice in pair.1 {
        if choice.0 == held {
          let inner = if own is Some(_) { Some(AotMarks::new()) } else { None }
          if !self.eval(choice.1, value, inner) {
            return false
          }
          match (own, inner) {
            (Some(m), Some(i)) => m.take(i)
            _ => ()
          }
        }
      }
    }
  }
  true
}

///|
fn Vm::eval_applicators(
  self : Vm,
  p : NodePlan,
  value : Json,
  own : AotMarks?,
) -> Bool {
  for slot in p.all_of {
    let branch = if own is Some(_) { Some(AotMarks::new()) } else { None }
    if !self.eval(slot, value, branch) {
      return false
    }
    match (own, branch) {
      (Some(m), Some(b)) => m.take(b)
      _ => ()
    }
  }
  if p.any_of.length() > 0 {
    let mut any = false
    for slot in p.any_of {
      let branch = if own is Some(_) { Some(AotMarks::new()) } else { None }
      if self.eval(slot, value, branch) {
        any = true
        match (own, branch) {
          (Some(m), Some(b)) => m.take(b)
          _ => ()
        }
        if own is None {
          break
        }
      }
      if self.exceeded is Some(_) {
        return false
      }
    }
    if !any {
      return false
    }
  }
  if p.one_of.length() > 0 {
    let mut count = 0
    let winner = if own is Some(_) { Some(AotMarks::new()) } else { None }
    for slot in p.one_of {
      let branch = if own is Some(_) { Some(AotMarks::new()) } else { None }
      if self.eval(slot, value, branch) {
        count = count + 1
        if count == 1 {
          match (winner, branch) {
            (Some(w), Some(b)) => w.take(b)
            _ => ()
          }
        } else if own is None {
          return false
        }
      }
      if self.exceeded is Some(_) {
        return false
      }
    }
    if count != 1 {
      return false
    }
    match (own, winner) {
      (Some(m), Some(w)) => m.take(w)
      _ => ()
    }
  }
  if p.not_slot >= 0 {
    if self.eval(p.not_slot, value, None) || self.exceeded is Some(_) {
      return false
    }
  }
  if p.if_slot >= 0 {
    let branch = if own is Some(_) { Some(AotMarks::new()) } else { None }
    let taken = self.eval(p.if_slot, value, branch)
    if self.exceeded is Some(_) {
      return false
    }
    if taken {
      match (own, branch) {
        (Some(m), Some(b)) => m.take(b)
        _ => ()
      }
    }
    let arm = if taken { p.then_slot } else { p.else_slot }
    if arm >= 0 {
      let arm_m = if own is Some(_) { Some(AotMarks::new()) } else { None }
      if !self.eval(arm, value, arm_m) {
        return false
      }
      match (own, arm_m) {
        (Some(m), Some(a)) => m.take(a)
        _ => ()
      }
    }
  }
  true
}

///|
fn Vm::eval_unevaluated(
  self : Vm,
  p : NodePlan,
  value : Json,
  m : AotMarks,
) -> Bool {
  if p.uneval_items_slot >= 0 && value is Array(items) && !m.all_items {
    for i = 0; i < items.length(); i = i + 1 {
      if !m.idx.contains(i) {
        if !self.eval(p.uneval_items_slot, items[i], None) {
          return false
        }
        m.idx.insert(i)
      }
    }
  }
  if p.uneval_props_slot >= 0 && value is Object(inst) {
    for name, held in inst {
      if !m.props.contains(name) {
        if !self.eval(p.uneval_props_slot, held, None) {
          return false
        }
        m.props.insert(name)
      }
    }
  }
  true
}

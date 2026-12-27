// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Statement-level `@moonast/quote` emitters for numeric, string, array, object,
// and applicator clauses.

///|
fn CompiledSchema::emit_numeric_stmts(
  self : CompiledSchema,
  p : NodePlan,
  out : Array[@quote.Code],
) -> Unit {
  ignore(self)
  let checks : Array[@quote.Code] = []
  let push_cmp = fn(tpl : String, x : Double) {
    checks.push(
      @quote.expr(tpl[:]).set("x", @quote.double(x)).render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.has_min {
    push_cmp("if !(n >= $x) { return false }", p.min_val)
  }
  if p.has_excl_min {
    push_cmp("if !(n > $x) { return false }", p.excl_min)
  }
  if p.has_max {
    push_cmp("if !(n <= $x) { return false }", p.max_val)
  }
  if p.has_excl_max {
    push_cmp("if !(n < $x) { return false }", p.excl_max)
  }
  if p.has_multiple {
    push_cmp("if !__ms_mul(n, $x) { return false }", p.multiple_of)
  }
  if checks.length() > 0 {
    out.push(
      @quote.expr("if v is Number(n, ..) { $cs* }")
      .splice("cs", checks)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
}

///|
fn CompiledSchema::emit_string_stmts(
  self : CompiledSchema,
  p : NodePlan,
  out : Array[@quote.Code],
) -> Unit {
  let checks : Array[@quote.Code] = []
  if p.min_len >= 0 {
    checks.push(
      @quote.expr("if __ms_len(s) < $k { return false }")
      .set("k", @quote.int(p.min_len))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.max_len >= 0 {
    checks.push(
      @quote.expr("if __ms_len(s) > $k { return false }")
      .set("k", @quote.int(p.max_len))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.pattern_slot >= 0 {
    let expr = self.regex_sources[p.pattern_slot]
    checks.push(
      @quote.expr("if !__ms_regex($re, s) { return false }")
      .set("re", @quote.string(expr[:]))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if checks.length() > 0 {
    out.push(
      @quote.expr("if v is String(s) { $cs* }").splice("cs", checks).render() catch {
        _ => render_expr("()")
      },
    )
  }
}

///|
fn CompiledSchema::emit_array_stmts(
  self : CompiledSchema,
  prefix : String,
  p : NodePlan,
  out : Array[@quote.Code],
) -> Unit {
  ignore(self)
  let checks : Array[@quote.Code] = []
  if p.min_items >= 0 {
    checks.push(
      @quote.expr("if xs.length() < $k { return false }")
      .set("k", @quote.int(p.min_items))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.max_items >= 0 {
    checks.push(
      @quote.expr("if xs.length() > $k { return false }")
      .set("k", @quote.int(p.max_items))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.unique_items {
    checks.push(
      render_expr(
        "for i = 0; i < xs.length(); i = i + 1 { for j = i + 1; j < xs.length(); j = j + 1 { if __ms_same(xs[i], xs[j]) { return false } } }",
      ),
    )
  }
  for i = 0; i < p.prefix_slots.length(); i = i + 1 {
    let callee = make_ident(prefix + "_n" + p.prefix_slots[i].to_string())
    checks.push(
      @quote.expr("if $i < xs.length() && !$f(xs[$i]) { return false }")
      .set("i", @quote.int(i))
      .set("f", callee)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.items_slot >= 0 {
    let callee = make_ident(prefix + "_n" + p.items_slot.to_string())
    checks.push(
      @quote.expr(
        "for i = $from; i < xs.length(); i = i + 1 { if !$f(xs[i]) { return false } }",
      )
      .set("from", @quote.int(p.items_from))
      .set("f", callee)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.contains_slot >= 0 {
    let callee = make_ident(prefix + "_n" + p.contains_slot.to_string())
    checks.push(
      @quote.expr(
        "{ let mut c = 0; for item in xs { if $f(item) { c = c + 1 } }; if c < $lo { return false }; if $hi >= 0 && c > $hi { return false } }",
      )
      .set("f", callee)
      .set("lo", @quote.int(p.min_contains))
      .set("hi", @quote.int(p.max_contains))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if checks.length() > 0 {
    out.push(
      @quote.expr("if v is Array(xs) { $cs* }").splice("cs", checks).render() catch {
        _ => render_expr("()")
      },
    )
  }
}

///|
fn CompiledSchema::emit_object_stmts(
  self : CompiledSchema,
  prefix : String,
  p : NodePlan,
  out : Array[@quote.Code],
) -> Unit {
  let checks : Array[@quote.Code] = []
  if p.min_props >= 0 {
    checks.push(
      @quote.expr("if obj.length() < $k { return false }")
      .set("k", @quote.int(p.min_props))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.max_props >= 0 {
    checks.push(
      @quote.expr("if obj.length() > $k { return false }")
      .set("k", @quote.int(p.max_props))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  for req in p.required {
    checks.push(
      @quote.expr("if obj.get($k) is None { return false }")
      .set("k", @quote.string(req[:]))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  for pair in p.props {
    let callee = make_ident(prefix + "_n" + pair.1.to_string())
    checks.push(
      @quote.expr("if obj.get($k) is Some(val) && !$f(val) { return false }")
      .set("k", @quote.string(pair.0[:]))
      .set("f", callee)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  for pair in p.pattern_props {
    let expr = self.regex_sources[pair.0]
    let callee = make_ident(prefix + "_n" + pair.1.to_string())
    checks.push(
      @quote.expr(
        "for k, val in obj { if __ms_regex($re, k) && !$f(val) { return false } }",
      )
      .set("re", @quote.string(expr[:]))
      .set("f", callee)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.add_props_slot >= 0 {
    let callee = make_ident(prefix + "_n" + p.add_props_slot.to_string())
    let skips : Array[@quote.Code] = []
    for pair in p.props {
      skips.push(
        @quote.expr("if k == $n { cov = true }")
        .set("n", @quote.string(pair.0[:]))
        .render() catch {
          _ => render_expr("()")
        },
      )
    }
    for pair in p.pattern_props {
      let expr = self.regex_sources[pair.0]
      skips.push(
        @quote.expr("if __ms_regex($re, k) { cov = true }")
        .set("re", @quote.string(expr[:]))
        .render() catch {
          _ => render_expr("()")
        },
      )
    }
    checks.push(
      @quote.expr(
        "for k, val in obj { let mut cov = false; $sk*; if !cov && !$f(val) { return false } }",
      )
      .splice("sk", skips)
      .set("f", callee)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.prop_names_slot >= 0 {
    let callee = make_ident(prefix + "_n" + p.prop_names_slot.to_string())
    checks.push(
      @quote.expr(
        "for k, _ in obj { if !$f(Json::string(k)) { return false } }",
      )
      .set("f", callee)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if checks.length() > 0 {
    out.push(
      @quote.expr("if v is Object(obj) { $cs* }").splice("cs", checks).render() catch {
        _ => render_expr("()")
      },
    )
  }
}

///|
fn CompiledSchema::emit_applicator_stmts(
  self : CompiledSchema,
  prefix : String,
  p : NodePlan,
  out : Array[@quote.Code],
) -> Unit {
  ignore(self)
  if p.ref_slot >= 0 {
    out.push(guard_expr(call_slot(prefix, p.ref_slot, "v")))
  } else if p.ref_slot == -2 {
    out.push(render_expr("return false"))
  }
  for slot in p.all_of {
    out.push(guard_expr(call_slot(prefix, slot, "v")))
  }
  if p.any_of.length() > 0 {
    let checks = p.any_of.map(fn(s) {
      @quote.expr("if $c { ok = true }")
      .set("c", call_slot(prefix, s, "v"))
      .render() catch {
        _ => render_expr("()")
      }
    })
    out.push(
      @quote.expr("{ let mut ok = false; $cs*; if !ok { return false } }")
      .splice("cs", checks)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.one_of.length() > 0 {
    let checks = p.one_of.map(fn(s) {
      @quote.expr("if $c { hits = hits + 1 }")
      .set("c", call_slot(prefix, s, "v"))
      .render() catch {
        _ => render_expr("()")
      }
    })
    out.push(
      @quote.expr("{ let mut hits = 0; $cs*; if hits != 1 { return false } }")
      .splice("cs", checks)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.not_slot >= 0 {
    out.push(
      @quote.expr("if $c { return false }")
      .set("c", call_slot(prefix, p.not_slot, "v"))
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
  if p.if_slot >= 0 {
    let th = if p.then_slot >= 0 {
      call_slot(prefix, p.then_slot, "v")
    } else {
      render_expr("true")
    }
    let el = if p.else_slot >= 0 {
      call_slot(prefix, p.else_slot, "v")
    } else {
      render_expr("true")
    }
    out.push(
      @quote.expr(
        "if $cond { if !($th) { return false } } else { if !($el) { return false } }",
      )
      .set("cond", call_slot(prefix, p.if_slot, "v"))
      .set("th", th)
      .set("el", el)
      .render() catch {
        _ => render_expr("()")
      },
    )
  }
}

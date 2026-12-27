// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Standalone pure `.mbt` validator source emitter powered by `@moonast/quote`.

///|
/// Emit standalone, zero-interpreter MoonBit source code implementing this
/// compiled schema validator as `pub fn <fn_name>(v : Json) -> Bool`.
///
/// The emitted source relies only on MoonBit `core` (`Json`, `Array`, `Map`,
/// `String`, `Double`, `Int32`), plus `@moonregex` only when the schema uses
/// `pattern` or `patternProperties`.
pub fn CompiledSchema::to_mbt(
  self : CompiledSchema,
  fn_name~ : String = "validate",
) -> String {
  let clean_name = sanitize_ident(fn_name)
  let chunks : Array[@quote.Code] = []
  if self.needs_int_helper() {
    chunks.push(render_items(HELPER_INT))
  }
  if self.consts.length() > 0 ||
    self.enums.length() > 0 ||
    self.needs_unique_helper() {
    chunks.push(render_items(HELPER_SAME))
  }
  if self.needs_multiple_helper() {
    chunks.push(render_items(HELPER_MUL))
  }
  if self.needs_len_helper() {
    chunks.push(render_items(HELPER_LEN))
  }
  if self.regex_sources.length() > 0 {
    chunks.push(render_items(HELPER_REGEX))
  }
  for idx = 0; idx < self.nodes.length(); idx = idx + 1 {
    chunks.push(self.emit_slot(clean_name, idx))
  }
  let entry = @quote.items("pub fn $name(v : Json) -> Bool {\n  $root(v)\n}")
    .set("name", make_ident(clean_name))
    .set("root", make_ident(clean_name + "_n" + self.root_slot.to_string()))
    .render() catch {
      _ => render_items("pub fn validate(v : Json) -> Bool { true }")
    }
  chunks.push(entry)
  (@quote.join(chunks) catch { _ => entry }).to_string()
}

///|
fn sanitize_ident(name : String) -> String {
  let _ = @quote.ident(name[:]) catch { _ => return "validate" }
  name
}

///|
fn make_ident(name : String) -> @quote.Code {
  @quote.ident(name[:]) catch {
    _ => @quote.ident("validate") catch { _ => abort("ident") }
  }
}

///|
fn render_items(src : String) -> @quote.Code {
  @quote.items(src[:]).render() catch {
    _ => abort("quote template")
  }
}

///|
fn render_expr(src : String) -> @quote.Code {
  @quote.expr(src[:]).render() catch {
    _ => abort("quote expr")
  }
}

///|
fn CompiledSchema::needs_int_helper(self : CompiledSchema) -> Bool {
  for n in self.nodes {
    if n is Plan(p) && p.type_mask != MASK_ANY && (p.type_mask & MASK_INT) != 0 {
      return true
    }
  }
  false
}

///|
fn CompiledSchema::needs_unique_helper(self : CompiledSchema) -> Bool {
  for n in self.nodes {
    if n is Plan(p) && p.unique_items {
      return true
    }
  }
  false
}

///|
fn CompiledSchema::needs_multiple_helper(self : CompiledSchema) -> Bool {
  for n in self.nodes {
    if n is Plan(p) && p.has_multiple {
      return true
    }
  }
  false
}

///|
fn CompiledSchema::needs_len_helper(self : CompiledSchema) -> Bool {
  for n in self.nodes {
    if n is Plan(p) && (p.min_len >= 0 || p.max_len >= 0) {
      return true
    }
  }
  false
}

///|
fn CompiledSchema::emit_slot(
  self : CompiledSchema,
  prefix : String,
  idx : Int32,
) -> @quote.Code {
  let fname = make_ident(prefix + "_n" + idx.to_string())
  match self.nodes[idx] {
    AlwaysTrue =>
      @quote.items("fn $f(_v : Json) -> Bool {\n  true\n}")
      .set("f", fname)
      .render() catch {
        _ => render_items("fn _ok(_v : Json) -> Bool { true }")
      }
    AlwaysFalse =>
      @quote.items("fn $f(_v : Json) -> Bool {\n  false\n}")
      .set("f", fname)
      .render() catch {
        _ => render_items("fn _no(_v : Json) -> Bool { false }")
      }
    Plan(p) => {
      let stmts = self.emit_plan_stmts(prefix, p)
      @quote.items("fn $f(v : Json) -> Bool {\n  $body*\n  true\n}")
      .set("f", fname)
      .splice("body", stmts)
      .render() catch {
        _ => render_items("fn _ok(_v : Json) -> Bool { true }")
      }
    }
  }
}

///|
fn emit_json_lit(value : Json) -> @quote.Code {
  match value {
    Null => render_expr("Json::null()")
    True => render_expr("Json::boolean(true)")
    False => render_expr("Json::boolean(false)")
    Number(n, ..) =>
      @quote.expr("Json::number($n)").set("n", @quote.double(n)).render() catch {
        _ => render_expr("Json::number(0.0)")
      }
    String(s) =>
      @quote.expr("Json::string($s)").set("s", @quote.string(s[:])).render() catch {
        _ => render_expr("Json::string(\"\")")
      }
    Array(items) => {
      let elems = items.map(emit_json_lit)
      @quote.expr("Json::array([$xs*])").splice("xs", elems).render() catch {
        _ => render_expr("Json::array([])")
      }
    }
    Object(map) => {
      let puts : Array[@quote.Code] = []
      for k, v in map {
        let stmt = @quote.expr("m[$k] = $v")
          .set("k", @quote.string(k[:]))
          .set("v", emit_json_lit(v))
          .render() catch {
            _ => render_expr("()")
          }
        puts.push(stmt)
      }
      @quote.expr(
        "{ let m : Map[String, Json] = Map::Map([]); $ps*; Json::object(m) }",
      )
      .splice("ps", puts)
      .render() catch {
        _ => render_expr("Json::object(Map::Map([]))")
      }
    }
  }
}

///|
fn call_slot(prefix : String, slot : Int32, arg : String) -> @quote.Code {
  let callee = make_ident(prefix + "_n" + slot.to_string())
  let a = make_ident(arg)
  @quote.expr("$f($a)").set("f", callee).set("a", a).render() catch {
    _ => render_expr("true")
  }
}

///|
fn guard_expr(cond : @quote.Code) -> @quote.Code {
  @quote.expr("if !($c) { return false }").set("c", cond).render() catch {
    _ => render_expr("()")
  }
}

///|
fn CompiledSchema::emit_plan_stmts(
  self : CompiledSchema,
  prefix : String,
  p : NodePlan,
) -> Array[@quote.Code] {
  let out : Array[@quote.Code] = []
  if p.ref_alone {
    if p.ref_slot >= 0 {
      out.push(guard_expr(call_slot(prefix, p.ref_slot, "v")))
    } else {
      out.push(render_expr("return false"))
    }
    return out
  }
  if p.type_mask != MASK_ANY {
    out.push(emit_type_guard(p.type_mask))
  }
  if p.const_idx >= 0 {
    let lit = emit_json_lit(self.consts[p.const_idx])
    let c = @quote.expr("__ms_same(v, $lit)").set("lit", lit).render() catch {
        _ => render_expr("true")
      }
    out.push(guard_expr(c))
  }
  if p.enum_idx >= 0 {
    let checks = self.enums[p.enum_idx].map(fn(item) {
      @quote.expr("if __ms_same(v, $lit) { ok = true }")
      .set("lit", emit_json_lit(item))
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
  self.emit_numeric_stmts(p, out)
  self.emit_string_stmts(p, out)
  self.emit_array_stmts(prefix, p, out)
  self.emit_object_stmts(prefix, p, out)
  self.emit_applicator_stmts(prefix, p, out)
  out
}

///|
fn emit_type_guard(mask : Int32) -> @quote.Code {
  let num_arm = if (mask & MASK_NUM) != 0 {
    @quote.bool(true)
  } else if (mask & MASK_INT) != 0 {
    render_expr("__ms_is_int(n)")
  } else {
    @quote.bool(false)
  }
  @quote.expr(
    "if !(match v { Null => $a0; True | False => $a1; Number(n, ..) => { ignore(n); $a2 }; String(_) => $a3; Array(_) => $a4; Object(_) => $a5 }) { return false }",
  )
  .set("a0", @quote.bool((mask & MASK_NULL) != 0))
  .set("a1", @quote.bool((mask & MASK_BOOL) != 0))
  .set("a2", num_arm)
  .set("a3", @quote.bool((mask & MASK_STR) != 0))
  .set("a4", @quote.bool((mask & MASK_ARR) != 0))
  .set("a5", @quote.bool((mask & MASK_OBJ) != 0))
  .render() catch {
    _ => render_expr("()")
  }
}

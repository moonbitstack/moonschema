// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Tests for SC09 (flat bytecode CompiledSchema) and SC10 (standalone `.mbt`
// codegen via `@moonast/quote`).

///|
test "SC09: CompiledSchema matches Schema::valid across drafts, $ref, and unevaluated*" {
  let doc = @json.loads(
    (
      #|{ "$defs": {
      #|    "port": { "type": "integer", "minimum": 1, "maximum": 65535 } },
      #|  "type": "object",
      #|  "properties": {
      #|    "host": { "type": "string", "minLength": 1, "pattern": "^[a-z0-9.-]+$" },
      #|    "port": { "$ref": "#/$defs/port" } },
      #|  "required": ["host", "port"],
      #|  "unevaluatedProperties": false }
    ),
  )
  let interp = @moonschema.Schema::new(doc)
  let compiled = @aot.compile(interp)
  assert_eq(compiled.node_count() >= 3, true)
  for
    sample in [
      "{\"host\": \"api.example.com\", \"port\": 443}", "{\"host\": \"api.example.com\", \"port\": 0}",
      "{\"host\": \"BAD!\", \"port\": 80}", "{\"host\": \"ok\", \"port\": 80, \"extra\": true}",
      "[]",
    ] {
    let v = @json.loads(sample)
    assert_eq(compiled.valid(v), interp.valid(v))
    assert_eq(compiled.report(v, output=Flag).valid, interp.valid(v))
    assert_eq(compiled.faults(v).length(), interp.faults(v).length())
  }
}

///|
test "SC09: CompiledSchema enforces Exceeded on cyclic $ref" {
  let cyclic = @moonschema.Schema::new(
    @json.loads(
      "{ \"$defs\": { \"a\": { \"$ref\": \"#/$defs/a\" } }, \"$ref\": \"#/$defs/a\" }",
    ),
    config={ ..@moonschema.schema_config, max_ref_hops: 10, },
  )
  let compiled = @aot.compile(cyclic)
  assert_eq(compiled.valid(Json::null()), false)
  let caught = try {
    compiled.check_valid(Json::null()) |> ignore
    false
  } catch {
    @moonschema.Exceeded::RefHops(limit=10, ..) => true
    _ => false
  }
  assert_eq(caught, true)
}

///|
test "SC10: CompiledSchema::to_mbt emits syntactically valid pure MoonBit via moonast/quote" {
  let doc = @json.loads(
    (
      #|{ "$defs": {
      #|    "item": { "type": "integer", "minimum": 0, "multipleOf": 5 } },
      #|  "type": "object",
      #|  "properties": {
      #|    "name": { "type": "string", "minLength": 1, "maxLength": 20 },
      #|    "role": { "enum": ["admin", "user"] },
      #|    "scores": { "type": "array", "items": { "$ref": "#/$defs/item" }, "uniqueItems": true } },
      #|  "required": ["name", "role"],
      #|  "additionalProperties": false }
    ),
  )
  let compiled = @aot.compile(@moonschema.Schema::new(doc))
  let source = compiled.to_mbt(fn_name="validate_user")
  assert_eq(source.contains("pub fn validate_user(v : Json) -> Bool"), true)
  // Verify emitted source parses cleanly with the real MoonBit parser (`moonast`).
  @moonast.verify_generated_source(source, file="validate_user.mbt")
  // Also test a pattern schema emitting `@moonregex`.
  let pat_compiled = @aot.compile(
    @moonschema.Schema::new(
      @json.loads("{ \"type\": \"string\", \"pattern\": \"^[a-z]+$\" }"),
    ),
  )
  let pat_source = pat_compiled.to_mbt(fn_name="check_slug")
  assert_eq(pat_source.contains("@moonregex.compile"), true)
  @moonast.verify_generated_source(pat_source, file="check_slug.mbt")
}

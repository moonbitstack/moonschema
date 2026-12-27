// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// RFC 8927 JSON Type Definition (JTD) tests covering all 8 forms, strict
// schema rejection, exact `{ instance_path, schema_path }` errors, integer
// range boundaries, RFC 3339 timestamps, and lossless JSON Schema conversion.

///|
fn must_reject(text : String) -> Unit raise {
  let rejected = try {
    @jtd.JtdSchema::new(@json.loads(text)) |> ignore
    false
  } catch {
    @jtd.InvalidSchema(..) => true
    _ => false
  }
  assert_eq(rejected, true)
}

///|
test "JTD rejects invalid schemas across all 8-form mutual exclusion rules" {
  // Non-object root
  must_reject("true")
  must_reject("123")
  // Unknown keyword
  must_reject("{\"foo\": true}")
  // Mixed mutually exclusive forms
  must_reject("{\"type\": \"string\", \"enum\": [\"a\"]}")
  must_reject("{\"elements\": {}, \"values\": {}}")
  must_reject("{\"properties\": {}, \"discriminator\": \"k\", \"mapping\": {}}")
  must_reject(
    "{\"ref\": \"a\", \"type\": \"string\", \"definitions\": {\"a\": {}}}",
  )
  // Missing ref target & non-root definitions
  must_reject("{\"ref\": \"missing\"}")
  must_reject("{\"elements\": {\"definitions\": {\"a\": {}}}}")
  // Enum empty / duplicate / non-string
  must_reject("{\"enum\": []}")
  must_reject("{\"enum\": [\"a\", \"a\"]}")
  must_reject("{\"enum\": [1]}")
  // Properties overlapping optionalProperties; bare additionalProperties
  must_reject(
    "{\"properties\": {\"a\": {}}, \"optionalProperties\": {\"a\": {}}}",
  )
  must_reject("{\"additionalProperties\": true}")
  // Discriminator without mapping, nullable mapping, non-properties mapping, redefined tag
  must_reject("{\"discriminator\": \"tag\"}")
  must_reject("{\"mapping\": {}}")
  must_reject(
    "{\"discriminator\": \"tag\", \"mapping\": {\"a\": {\"type\": \"string\"}}}",
  )
  must_reject(
    "{\"discriminator\": \"tag\", \"mapping\": {\"a\": {\"nullable\": true, \"properties\": {}}}}",
  )
  must_reject(
    "{\"discriminator\": \"tag\", \"mapping\": {\"a\": {\"properties\": {\"tag\": {}}}}}",
  )
}

///|
test "JTD integer range checks and RFC 3339 timestamps" {
  let int8 = @jtd.JtdSchema::new(@json.loads("{\"type\": \"int8\"}"))
  assert_eq(int8.valid(@json.loads("-128")), true)
  assert_eq(int8.valid(@json.loads("127")), true)
  assert_eq(int8.valid(@json.loads("-129")), false)
  assert_eq(int8.valid(@json.loads("128")), false)
  assert_eq(int8.valid(@json.loads("1.5")), false)
  let uint32 = @jtd.JtdSchema::new(@json.loads("{\"type\": \"uint32\"}"))
  assert_eq(uint32.valid(@json.loads("0")), true)
  assert_eq(uint32.valid(@json.loads("4294967295")), true)
  assert_eq(uint32.valid(@json.loads("-1")), false)
  assert_eq(uint32.valid(@json.loads("4294967296")), false)
  let ts = @jtd.JtdSchema::new(@json.loads("{\"type\": \"timestamp\"}"))
  assert_eq(ts.valid(@json.loads("\"1985-04-12T23:20:50.52Z\"")), true)
  assert_eq(ts.valid(@json.loads("\"1990-12-31T23:59:60Z\"")), true)
  assert_eq(ts.valid(@json.loads("\"1990-12-31T23:58:60Z\"")), false)
  assert_eq(ts.valid(@json.loads("\"1985-04-12\"")), false)
  assert_eq(ts.valid(@json.loads("\"2021-02-29T00:00:00Z\"")), false)
}

///|
test "JTD validates all 8 forms and produces exact instance_path and schema_path" {
  let schema = @jtd.JtdSchema::new(
    @json.loads(
      (
        #|{ "definitions": {
        #|    "tag": { "enum": ["alpha", "beta"] } },
        #|  "discriminator": "kind",
        #|  "mapping": {
        #|    "user": {
        #|      "properties": { "name": { "type": "string" } },
        #|      "optionalProperties": { "tags": { "elements": { "ref": "tag" } } } },
        #|    "meta": {
        #|      "properties": { "attrs": { "values": { "type": "uint8", "nullable": true } } },
        #|      "additionalProperties": true } } }
      ),
    ),
  )
  assert_eq(
    schema.valid(
      @json.loads(
        "{\"kind\": \"user\", \"name\": \"Leo\", \"tags\": [\"alpha\"]}",
      ),
    ),
    true,
  )
  assert_eq(
    schema.valid(
      @json.loads(
        "{\"kind\": \"meta\", \"attrs\": {\"a\": 10, \"b\": null}, \"extra\": 1}",
      ),
    ),
    true,
  )
  // Invalid enum element through ref resets schema_path to ["definitions", "tag", "enum"].
  let errs = schema.validate(
    @json.loads(
      "{\"kind\": \"user\", \"name\": \"Leo\", \"tags\": [\"gamma\"]}",
    ),
  )
  assert_eq(errs.length(), 1)
  assert_eq(errs[0].instance_path, ["tags", "0"])
  assert_eq(errs[0].schema_path, ["definitions", "tag", "enum"])
  assert_eq(errs[0].instance_pointer(), "/tags/0")
  assert_eq(errs[0].schema_pointer(), "/definitions/tag/enum")
  // Additional property disallowed on "user".
  let extra_errs = schema.validate(
    @json.loads("{\"kind\": \"user\", \"name\": \"Leo\", \"oops\": 1}"),
  )
  assert_eq(extra_errs.length(), 1)
  assert_eq(extra_errs[0].instance_path, ["oops"])
  assert_eq(extra_errs[0].schema_path, ["mapping", "user"])
  // Lossless to_json_schema parity!
  let js = @moonschema.Schema::new(schema.to_json_schema(), format=true)
  for
    sample in [
      "{\"kind\": \"user\", \"name\": \"Leo\", \"tags\": [\"alpha\"]}", "{\"kind\": \"user\", \"name\": \"Leo\", \"tags\": [\"gamma\"]}",
      "{\"kind\": \"user\", \"name\": \"Leo\", \"oops\": 1}", "{\"kind\": \"meta\", \"attrs\": {\"a\": 255, \"b\": null}, \"extra\": 1}",
      "{\"kind\": \"meta\", \"attrs\": {\"a\": 256}}", "{\"kind\": \"unknown\"}",
    ] {
    let data = @json.loads(sample)
    assert_eq(js.valid(data), schema.valid(data))
  }
}

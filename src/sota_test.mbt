// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Comprehensive unit tests covering SC04 (SchemaResolver), SC05 (LengthMode
// via moonucd), SC07 (FormatChecker/FormatRegistry), SC08 (SchemaConfig &
// Exceeded budgets), SC12 (content* & ContentDecoder), SC13 (apply_defaults &
// annotations), and SC14 (lazy iter_faults & normalize).

///|
struct DynamicBundle {
  docs : Map[String, Json]
  mut calls : Int32
}

///|
pub impl @moonschema.SchemaResolver for DynamicBundle with fn resolve(self, uri) {
  self.calls = self.calls + 1
  self.docs.get(uri)
}

///|
test "SC04: SchemaResolver lazily resolves external $ref and MapResolver works" {
  let docs : Map[String, Json] = {
    "https://bundle.test/pos": @json.loads(
      "{ \"type\": \"integer\", \"minimum\": 1 }",
    ),
  }
  let bundle : DynamicBundle = { docs, calls: 0, }
  let schema = @moonschema.Schema::new(
    @json.loads("{ \"$ref\": \"https://bundle.test/pos\" }"),
    resolver=bundle,
  )
  // Lazy: not queried until first validation triggers the ref.
  assert_eq(bundle.calls, 0)
  assert_eq(schema.valid(@json.loads("42")), true)
  assert_eq(bundle.calls, 1)
  // Cached in ids after first resolution.
  assert_eq(schema.valid(@json.loads("0")), false)
  assert_eq(bundle.calls, 1)
  // Built-in MapResolver compatibility.
  let mr = @moonschema.MapResolver::new(docs)
  let s2 = @moonschema.Schema::new(
    @json.loads("{ \"$ref\": \"https://bundle.test/pos\" }"),
    resolver=mr,
  )
  assert_eq(s2.valid(@json.loads("5")), true)
  assert_eq(s2.valid(@json.loads("-1")), false)
}

///|
test "SC05: LengthMode counts CodePoints, Graphemes (UAX #29 ZWJ), and Utf8Bytes" {
  // Family emoji: 👨 + ZWJ + 👩 + ZWJ + 👧 + ZWJ + 👦 = 7 code points, 1 grapheme, 25 UTF-8 bytes.
  let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
  assert_eq(@moonschema.measure_length(family, CodePoints), 7)
  assert_eq(@moonschema.measure_length(family, Graphemes), 1)
  assert_eq(@moonschema.measure_length(family, Utf8Bytes), 25)
  let doc = @json.loads("{ \"type\": \"string\", \"maxLength\": 1 }")
  let cp_schema = @moonschema.Schema::new(doc)
  assert_eq(cp_schema.valid(Json::string(family)), false)
  let gr_cfg = @moonschema.SchemaConfig::resolve(length_mode=Graphemes)
  let gr_schema = @moonschema.Schema::new(doc, config=gr_cfg)
  assert_eq(gr_schema.valid(Json::string(family)), true)
  // UTF-8 byte mode: "é" is 1 code point, 1 grapheme, 2 UTF-8 bytes.
  let utf8_cfg = @moonschema.SchemaConfig::resolve(length_mode=Utf8Bytes)
  let b_schema = @moonschema.Schema::new(
    @json.loads("{ \"minLength\": 2, \"maxLength\": 2 }"),
    config=utf8_cfg,
  )
  assert_eq(b_schema.valid(Json::string("\u{00E9}")), true)
  assert_eq(b_schema.valid(Json::string("a")), false)
}

///|
struct SemverChecker {}

///|
pub impl @moonschema.FormatChecker for SemverChecker with fn check(_self, text) {
  let parts : Array[String] = []
  let cur = StringBuilder()
  for c in text {
    if c == '.' {
      parts.push(cur.to_string())
      cur.reset()
    } else {
      cur.write_char(c)
    }
  }
  parts.push(cur.to_string())
  if parts.length() != 3 {
    return false
  }
  for part in parts {
    if part.length() == 0 {
      return false
    }
    for c in part {
      if c < '0' || c > '9' {
        return false
      }
    }
  }
  true
}

///|
test "SC07: FormatChecker and FormatRegistry extend formats including v1" {
  let formats = @moonschema.FormatRegistry::new()
  formats.register("semver", SemverChecker::{ })
  assert_eq(formats.contains("semver"), true)
  // Accepted even under v1 because it is registered!
  let v1_schema = @moonschema.Schema::new(
    @json.loads(
      "{ \"$schema\": \"https://json-schema.org/v1\", \"format\": \"semver\" }",
    ),
    formats~,
  )
  assert_eq(v1_schema.valid(Json::string("1.2.3")), true)
  assert_eq(v1_schema.valid(Json::string("1.2")), false)
  let faults = v1_schema.faults(Json::string("v1"))
  assert_eq(faults[0].keyword, "format")
  assert_eq(faults[0].message, "not a valid semver")
}

///|
test "SC08: SchemaConfig merges via moonknob and guards 10k nesting and $ref cycles" {
  let merged = @moonschema.SchemaConfig::resolve(
    config={ ..@moonschema.schema_config, max_depth: 64, max_ref_hops: 16, },
    max_depth=32,
  )
  assert_eq(merged.max_depth, 32)
  assert_eq(merged.max_ref_hops, 16)
  // 1. Direct $ref infinite cycle raises Exceeded::RefHops safely (no stack overflow).
  let cyclic = @moonschema.Schema::new(
    @json.loads(
      "{ \"$defs\": { \"loop\": { \"$ref\": \"#/$defs/loop\" } }, \"$ref\": \"#/$defs/loop\" }",
    ),
    config={ ..@moonschema.schema_config, max_ref_hops: 8, },
  )
  assert_eq(cyclic.valid(Json::number(1.0)), false)
  let ref_err = try {
    cyclic.check_valid(Json::number(1.0)) |> ignore
    ""
  } catch {
    @moonschema.Exceeded::RefHops(limit~, ..) => "hops:" + limit.to_string()
    _ => "other"
  }
  assert_eq(ref_err, "hops:8")
  // 2. 10,000-level nested JSON instance caught at max_depth without stack overflow!
  let mut deep : Json = Json::number(1.0)
  for _ in 0..<10000 {
    deep = Json::array([deep])
  }
  let rec_schema = @moonschema.Schema::new(
    @json.loads(
      "{ \"$defs\": { \"node\": { \"type\": \"array\", \"items\": { \"$ref\": \"#/$defs/node\" } } }, \"$ref\": \"#/$defs/node\" }",
    ),
    config={ ..@moonschema.schema_config, max_depth: 64, max_ref_hops: 1000, },
  )
  assert_eq(rec_schema.valid(deep), false)
  let depth_err = try {
    rec_schema.check_valid(deep) |> ignore
    ""
  } catch {
    @moonschema.Exceeded::Depth(limit~, ..) => "depth:" + limit.to_string()
    _ => "other"
  }
  assert_eq(depth_err, "depth:64")
  // Exact boundary check at max_depth=3 and max_ref_hops=2.
  let shallow_lim = @moonschema.Schema::new(
    @json.loads(
      "{ \"$defs\": { \"node\": { \"type\": \"array\", \"items\": { \"$ref\": \"#/$defs/node\" } } }, \"$ref\": \"#/$defs/node\" }",
    ),
    config={ ..@moonschema.schema_config, max_depth: 3, max_ref_hops: 100, },
  )
  assert_eq(shallow_lim.valid(@json.loads("[[[]]]")), false)
  let hop_chain = @moonschema.Schema::new(
    @json.loads(
      "{ \"$defs\": { \"a\": { \"$ref\": \"#/$defs/b\" }, \"b\": { \"$ref\": \"#/$defs/c\" }, \"c\": { \"type\": \"integer\" } }, \"$ref\": \"#/$defs/a\" }",
    ),
    config={ ..@moonschema.schema_config, max_ref_hops: 2, },
  )
  assert_eq(hop_chain.valid(Json::number(1.0)), false)
  // 3. max_errors triggers Exceeded::Errors.
  let arr_schema = @moonschema.Schema::new(
    @json.loads("{ \"type\": \"array\", \"items\": { \"type\": \"integer\" } }"),
    config={ ..@moonschema.schema_config, max_errors: 2, },
  )
  let err_hit = try {
    arr_schema.check_faults(@json.loads("[\"a\", \"b\", \"c\", \"d\"]"))
    |> ignore
    ""
  } catch {
    @moonschema.Exceeded::Errors(limit~, ..) => "errors:" + limit.to_string()
    _ => "other"
  }
  assert_eq(err_hit, "errors:2")
}

///|
struct HexDecoder {}

///|
pub impl @moonschema.ContentDecoder for HexDecoder with fn decode(_self, text) {
  if text.length() % 2 != 0 {
    return None
  }
  let out : Array[Byte] = []
  let v = text[:]
  let mut i = 0
  while i < v.length() {
    let hex = fn(c : Int32) -> Int32 {
      if c >= 0x30 && c <= 0x39 {
        c - 0x30
      } else if c >= 0x61 && c <= 0x66 {
        c - 0x61 + 10
      } else if c >= 0x41 && c <= 0x46 {
        c - 0x41 + 10
      } else {
        -1
      }
    }
    let hi = hex(v[i].to_int())
    let lo = hex(v[i + 1].to_int())
    if hi < 0 || lo < 0 {
      return None
    }
    out.push(((hi << 4) | lo).to_byte())
    i = i + 2
  }
  Some(Bytes::from_array(out))
}

///|
test "SC12: contentEncoding, contentMediaType, contentSchema, and ContentDecoder" {
  // Base64("{\"id\":7}") = "eyJpZCI6N30="
  // Base64("{\"id\":\"bad\"}") = "eyJpZCI6ImJhZCJ9"
  // Base64("{broken") = "e2Jyb2tlbg=="
  let doc = @json.loads(
    (
      #|{ "type": "string",
      #|  "contentEncoding": "base64",
      #|  "contentMediaType": "application/json",
      #|  "contentSchema": {
      #|    "type": "object",
      #|    "properties": { "id": { "type": "integer", "minimum": 1 } },
      #|    "required": ["id"] } }
    ),
  )
  // Default: annotation-only per JSON Schema §8.
  let annot_only = @moonschema.Schema::new(doc)
  assert_eq(annot_only.valid(Json::string("!!!not-base64!!!")), true)
  // Asserting content:
  let strict = @moonschema.Schema::new(doc, content=true)
  assert_eq(strict.valid(Json::string("eyJpZCI6N30=")), true)
  assert_eq(strict.valid(Json::string("!!!not-base64!!!")), false)
  assert_eq(
    strict.faults(Json::string("!!!not-base64!!!"))[0].keyword,
    "contentEncoding",
  )
  assert_eq(strict.valid(Json::string("e2Jyb2tlbg==")), false)
  assert_eq(
    strict.faults(Json::string("e2Jyb2tlbg=="))[0].keyword,
    "contentMediaType",
  )
  assert_eq(strict.valid(Json::string("eyJpZCI6ImJhZCJ9")), false)
  let cs_faults = strict.faults(Json::string("eyJpZCI6ImJhZCJ9"))
  assert_eq(cs_faults[0].keyword, "type")
  assert_eq(cs_faults[0].schema_at, "/contentSchema/properties/id/type")
  // Base64url (unpadded) + quoted-printable + custom hex decoder.
  let b64u = @moonschema.Schema::new(
    @json.loads("{ \"contentEncoding\": \"base64url\" }"),
    content=true,
  )
  assert_eq(b64u.valid(Json::string("eyJpZCI6N30")), true)
  let qp = @moonschema.Schema::new(
    @json.loads(
      "{ \"contentEncoding\": \"quoted-printable\", \"contentMediaType\": \"application/json\" }",
    ),
    content=true,
  )
  assert_eq(qp.valid(Json::string("{=22a=22:1}")), true)
  assert_eq(qp.valid(Json::string("=ZZ")), false)
  let decoders = @moonschema.ContentRegistry::new()
  decoders.register("hex", HexDecoder::{ })
  let hex_schema = @moonschema.Schema::new(
    @json.loads(
      "{ \"contentEncoding\": \"hex\", \"contentMediaType\": \"application/json\", \"contentSchema\": { \"const\": 1 } }",
    ),
    decoders~,
    content=true,
  )
  // "1" in ASCII hex is "31", "2" is "32"
  assert_eq(hex_schema.valid(Json::string("31")), true)
  assert_eq(hex_schema.valid(Json::string("32")), false)
  assert_eq(hex_schema.valid(Json::string("zz")), false)
}

///|
test "SC13: pure apply_defaults uses only winning oneOf branch and never mutates input" {
  let schema = @moonschema.Schema::new(
    @json.loads(
      (
        #|{ "oneOf": [
        #|    { "properties": {
        #|        "kind": { "const": "http" },
        #|        "port": { "type": "integer", "default": 80 },
        #|        "tls": { "type": "boolean", "default": false } },
        #|      "required": ["kind"] },
        #|    { "properties": {
        #|        "kind": { "const": "grpc" },
        #|        "port": { "type": "integer", "default": 50051 },
        #|        "keepalive": { "type": "integer", "default": 30 } },
        #|      "required": ["kind"] } ] }
      ),
    ),
  )
  let raw = @json.loads("{\"kind\": \"http\"}")
  let filled = schema.apply_defaults(raw)
  assert_eq(
    filled,
    @json.loads("{\"kind\": \"http\", \"port\": 80, \"tls\": false}"),
  )
  // Original input is untouched (pure functional).
  assert_eq(raw, @json.loads("{\"kind\": \"http\"}"))
  // Ambiguous oneOf (two matching branches) applies neither branch's defaults.
  let ambig = @moonschema.Schema::new(
    @json.loads(
      "{ \"oneOf\": [{ \"properties\": { \"a\": { \"default\": 1 } } }, { \"properties\": { \"b\": { \"default\": 2 } } }] }",
    ),
  )
  assert_eq(ambig.apply_defaults(@json.loads("{}")), @json.loads("{}"))
  // Annotations come only from winning branch too.
  let anns = schema.annotations(
    @json.loads("{\"kind\": \"grpc\", \"port\": 9000}"),
  )
  assert_eq(
    anns.search_by(a => {
      a.keyword == "default" && a.keyword_at.contains("/oneOf/1/")
    })
    is Some(_),
    true,
  )
  assert_eq(
    anns.search_by(a => a.keyword_at.contains("/oneOf/0/")) is None,
    true,
  )
}

///|
test "SC14: lazy iter_faults short-circuits O(1) and normalize preserves semantics" {
  // Large array of 50,000 failing items: max_errors=1 and .take(1) stop immediately at /0.
  let big : Array[Json] = Array::make(50000, Json::string("bad"))
  let schema = @moonschema.Schema::new(
    @json.loads("{ \"type\": \"array\", \"items\": { \"type\": \"integer\" } }"),
  )
  let first = schema.iter_faults(Json::array(big), max_errors=1).collect()
  assert_eq(first.length(), 1)
  assert_eq(first[0].at, "/0")
  assert_eq(first[0].keyword, "type")
  let taken = schema.iter_faults(Json::array(big)).take(2).collect()
  assert_eq(taken.length(), 2)
  assert_eq(taken[0].at, "/0")
  assert_eq(taken[1].at, "/1")
  // Algebraic normalize preserves exact verdict on boolean identities.
  let raw_s = @moonschema.Schema::new(
    @json.loads(
      (
        #|{ "allOf": [
        #|    true,
        #|    {},
        #|    { "anyOf": [false, { "not": { "not": { "type": "integer", "minimum": 5 } } }] }
        #|  ],
        #|  "if": true,
        #|  "then": { "maximum": 10 },
        #|  "else": false }
      ),
    ),
  )
  let norm_s = raw_s.normalize()
  for sample in ["4", "5", "7", "10", "11", "\"x\"", "null"] {
    let val = @json.loads(sample)
    assert_eq(norm_s.valid(val), raw_s.valid(val))
  }
}

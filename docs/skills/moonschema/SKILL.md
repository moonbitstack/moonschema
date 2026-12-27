---
name: moonschema
description: "Validate JSON documents against JSON Schema (draft-04 through v1) and RFC 8927 JTD in MoonBit, with AOT bytecode compilation, standalone `.mbt` codegen, four output formats, content decoding, pure default materialisation, streaming faults, and resource budgets."
---

# moonschema

`moon add moonbitstack/moonschema`. Three user-facing packages: `@moonschema` (root interpreter,
reports, policies, content vocabulary, defaults, streaming faults), `@aot` (`moonbitstack/moonschema/aot`,
flat bytecode & standalone `.mbt` codegen), and `@jtd` (`moonbitstack/moonschema/jtd`, RFC 8927 JTD).

```moonbit
import {
  "moonbitstack/moonschema",
  "moonbitstack/moonschema/aot",
  "moonbitstack/moonschema/jtd",
  "moonbitlang/core/json",
}
```

A schema is a `Json` tree: this module never opens sockets or reads files.

## Ask whether an instance conforms

`Schema::new` reads the document once and raises `Refused` when it cannot. `valid` answers yes or
no; `faults` answers with the reasons, each carrying a pointer into the instance and one into the
schema.

```moonbit
let schema = @moonschema.Schema::new(
  @json.loads("{ \"type\": \"object\", \"required\": [\"id\"] }"),
)
assert_eq(schema.valid(@json.loads("{\"id\": 1}")), true)
assert_eq(
  schema.faults(@json.loads("{}"))[0].to_string(),
  "the instance: missing id (required at /required)",
)
```

## Say why, in one of the four formats

`report` produces the `flag`, `basic`, `detailed` and `verbose` formats of §12 by one walk;
`Report::to_json` writes the object §12.4 describes, which is the one to send over a wire.
`schema.faults` returns the basic format flattened, and is what a message to a person usually
starts from.

```moonbit
let person = @moonschema.Schema::new(
  @json.loads("{ \"type\": \"object\", \"required\": [\"id\"] }"),
)
let report = person.report(@json.loads("{}"), output=@moonschema.Output::Basic)
assert_eq(report.valid, false)
assert_eq(report.units[0].keyword_at, "/required")
assert_eq(report.units[0].at, "")
```

## Hand over external documents without I/O

Nothing is fetched. Pass static documents in `remotes`, or implement `SchemaResolver` (such as
`MapResolver`) for lazy, side-effect-free lookup of external `$ref` URIs.

```moonbit
let remote = @json.loads("{ \"$ref\": \"https://example.test/int\" }")
let fed = @moonschema.Schema::new(
  remote,
  resolver=@moonschema.MapResolver::new({
    "https://example.test/int": @json.loads("{ \"type\": \"integer\" }"),
  }),
)
assert_eq(fed.valid(Json::number(2.0)), true)
```

## Policies, defaults, streaming faults, and content assertions

- `SchemaConfig` (merged via `@moonknob.Merge`) configures `draft`, `assert_format`, `length_mode`
  (`CodePoints`, `Graphemes` via `@moonucd/segment`, `Utf8Bytes`), `max_depth`, `max_ref_hops`,
  `max_errors`, `max_regex_cache`, and `assert_content`. Checked entry points (`check_valid`,
  `check_faults`, `validate`) raise `Exceeded` when a resource ceiling is hit.
- `FormatRegistry` + `FormatChecker` register custom `format` assertions (recognised under `v1` too).
- `content=true` asserts §8 `contentEncoding` (`base64`/`base64url`/`quoted-printable` + custom
  `ContentDecoder`), `contentMediaType` (`application/json`), and recursive `contentSchema`.
- `apply_defaults` returns a new `Json` with defaults filled solely from winning branches;
  `annotations` collects surviving §7.7 annotations; `iter_faults` lazily streams faults in $O(1)$
  for early failures; `normalize` simplifies boolean combinators.

```moonbit
let cfg = @moonschema.SchemaConfig::resolve(
  length_mode=Graphemes,
  max_depth=64,
  max_ref_hops=32,
)
let bounded = @moonschema.Schema::new(
  @json.loads("{ \"type\": \"string\", \"maxLength\": 1 }"),
  config=cfg,
)
assert_eq(bounded.check_valid(Json::string("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}")), true)
```

## Compile hot schemas (`moonschema/aot`) and RFC 8927 JTD (`moonschema/jtd`)

```moonbit
let compiled = @aot.compile(
  @moonschema.Schema::new(@json.loads("{ \"type\": \"integer\", \"minimum\": 1 }")),
)
assert_eq(compiled.valid(Json::number(7.0)), true)
let generated_mbt = compiled.to_mbt(fn_name="check_pos")
assert_eq(generated_mbt.contains("pub fn check_pos"), true)

let jtd = @jtd.JtdSchema::new(@json.loads("{ \"properties\": { \"id\": { \"type\": \"uint32\" } } }"))
assert_eq(jtd.valid(@json.loads("{\"id\": 42}")), true)
assert_eq(jtd.validate(@json.loads("{\"id\": -1}"))[0].instance_pointer(), "/id")
```

## Rules that catch people out

- **A document's `$schema` beats the `draft` argument.** `draft` is the fallback for a document that
  names no version; a `$schema` nobody here knows raises `Refused` rather than being guessed at.
- **`format` is an annotation before v1.** Turn it into an assertion with `format=true`, which
  outranks the dialect, or let the dialect's metaschema declare the format-assertion vocabulary. v1
  asserts it unasked.
- **`valid` stops at the first refusal; `faults` keeps every reason; `iter_faults` pulls lazily.**
- **`schema_at` is the route the walk took, not where the keyword is defined.** A fault reached
  through a reference reports `/properties/port/$ref/maximum`, and `absolute_at` on an output unit is
  the one that names the resource.
- **A vocabulary from outside must be registered and asked for.** `Registry::add` refuses a name a
  built-in keyword answers to or one another vocabulary already claimed, and a document whose
  metaschema requires a vocabulary nobody holds raises `Refused` instead of half-reading.
- **`unevaluatedProperties` and `unevaluatedItems` see annotations from branches that succeeded.**
- **Keep `moonast` isolated to `moonschema/aot`.** Import `moonbitstack/moonschema` or
  `moonbitstack/moonschema/jtd` alone when you do not need AOT code generation.

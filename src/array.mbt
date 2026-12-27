// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Array keywords: `prefixItems`, `items`, `additionalItems`, `contains`,
// `minContains`, `maxContains`, and `uniqueItems`.

///|
/// `prefixItems`, `items` and `additionalItems` — the one group the versions
/// really do spell differently.
///
/// Through 2019-09, `items` is either a schema for every item or a list for the
/// leading ones, and `additionalItems` takes the rest. From 2020-12 the list is
/// `prefixItems`, `items` is always the schema for the rest, and
/// `additionalItems` is not a keyword at all.
fn Schema::check_items(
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
  guard value is Array(items) else { return true }
  let modern = self.draft.prefix_items()
  match keyword {
    "prefixItems" =>
      if modern && schema is Array(schemas) {
        self.each_item(schemas, base, items, 0, at, spath, keyword, sink, marks)
      } else {
        true
      }
    "additionalItems" =>
      if !modern && members.get("items") is Some(Array(prefix)) {
        self.rest_items(
          schema,
          base,
          items,
          prefix.length(),
          at,
          spath,
          keyword,
          sink,
          marks,
        )
      } else {
        true
      }
    "items" =>
      if modern {
        let prefix = match members.get("prefixItems") {
          Some(Array(schemas)) => schemas.length()
          _ => 0
        }
        self.rest_items(
          schema, base, items, prefix, at, spath, keyword, sink, marks,
        )
      } else {
        match schema {
          Array(schemas) =>
            self.each_item(
              schemas, base, items, 0, at, spath, keyword, sink, marks,
            )
          _ =>
            self.rest_items(
              schema, base, items, 0, at, spath, keyword, sink, marks,
            )
        }
      }
    _ => true
  }
}

///|
/// A list of schemas against the items at the same positions.
fn Schema::each_item(
  self : Schema,
  schemas : Array[Json],
  base : String,
  items : Array[Json],
  from : Int32,
  at : String,
  spath : String,
  keyword : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  let mut every = true
  for i = 0; i < schemas.length() && from + i < items.length(); i = i + 1 {
    let index = from + i
    if self.check(
        schemas[i],
        base,
        items[index],
        step(at, index.to_string()),
        step(step(spath, keyword), i.to_string()),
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
  every
}

///|
/// One schema against every item from `from` on.
fn Schema::rest_items(
  self : Schema,
  schema : Json,
  base : String,
  items : Array[Json],
  from : Int32,
  at : String,
  spath : String,
  keyword : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  let mut every = true
  for index = from; index < items.length(); index = index + 1 {
    if self.check(
        schema,
        base,
        items[index],
        step(at, index.to_string()),
        step(spath, keyword),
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
  if every && from <= items.length() {
    // Everything from `from` on was evaluated, however many that was.
    marks.all_items = marks.all_items || from == 0
  }
  every
}

///|
/// `contains`, with the counts 2019-09 added.
fn Schema::check_contains(
  self : Schema,
  members : Map[String, Json],
  schema : Json,
  base : String,
  value : Json,
  at : String,
  spath : String,
  sink : Array[OutputUnit]?,
  marks : Marks,
) -> Bool {
  // `contains` arrived in draft-06.
  guard self.draft != Draft4 && value is Array(items) else { return true }
  let counted = self.draft.vocabularies()
  let least = match (counted, members.get("minContains")) {
    (true, Some(Number(n, ..))) => n.to_int()
    _ => 1
  }
  let most = match (counted, members.get("maxContains")) {
    (true, Some(Number(n, ..))) => n.to_int()
    _ => -1
  }
  let mut found = 0
  for index = 0; index < items.length(); index = index + 1 {
    if self.check(
        schema,
        base,
        items[index],
        step(at, index.to_string()),
        spath,
        None,
        Marks::new(),
      ) {
      found = found + 1
      marks.idx.insert(index)
    }
    if self.budget.halted() {
      return false
    }
  }
  if found < least {
    return note(sink, at, spath, "fewer matching items than required")
  }
  if most >= 0 && found > most {
    return note(sink, at, spath, "more matching items than allowed")
  }
  true
}

///|
/// Whether no two items are the same value.
fn unique(items : Array[Json]) -> Bool {
  for i = 0; i < items.length(); i = i + 1 {
    for j = i + 1; j < items.length(); j = j + 1 {
      if same(items[i], items[j]) {
        return false
      }
    }
  }
  true
}

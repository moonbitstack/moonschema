// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Any length inside `[lo, hi]` with `0 <= lo <= hi` is non-negative and bounded.
pub fn law_length_bounds(
  n : Int32,
  lo : Int32,
  hi : Int32,
) -> Bool where {
  proof_require: lo >= 0 && hi >= lo && n >= lo && n <= hi,
  proof_ensure: res => res == true,
} {
  n >= 0 && n <= hi
}

///|
/// Strict exclusive bounds imply the corresponding inclusive bounds.
pub fn law_exclusive_implies_inclusive(
  n : Int32,
  lo : Int32,
  hi : Int32,
) -> Bool where {
  proof_require: n > lo && n < hi,
  proof_ensure: res => res == true,
} {
  n >= lo && n <= hi
}

///|
/// Taking one `$ref` hop strictly decreases the remaining hop budget and keeps
/// it non-negative, proving finite termination on arbitrary `$ref` cycles.
pub fn law_ref_hop_terminates(
  hops : Int32,
  max_hops : Int32,
) -> Bool where {
  proof_require: max_hops > 0 && hops >= 0 && hops < max_hops,
  proof_ensure: res => res == true,
} {
  let next = hops + 1
  let before = max_hops - hops
  let after = max_hops - next
  after >= 0 && after < before
}

///|
/// Descending one schema/instance level strictly decreases the remaining depth
/// budget and keeps it non-negative, preventing unbounded recursion.
pub fn law_depth_budget_terminates(
  depth : Int32,
  max_depth : Int32,
) -> Bool where {
  proof_require: max_depth > 0 && depth >= 0 && depth < max_depth,
  proof_ensure: res => res == true,
} {
  let next = depth + 1
  let before = max_depth - depth
  let after = max_depth - next
  after >= 0 && after < before
}

///|
/// Annotation `Marks` union is monotone (existing marks are never lost) and
/// sound (marks from a failed branch never leak into the parent).
pub fn law_marks_union_monotone(
  parent_has : Bool,
  branch_has : Bool,
  branch_ok : Bool,
) -> Bool where {
  proof_ensure: res => res == true,
} {
  let merged = parent_has || (branch_ok && branch_has)
  let monotone = !parent_has || merged
  let same_as_parent = if parent_has { merged } else { !merged }
  let no_leak = branch_ok || same_as_parent
  monotone && no_leak
}

///|
/// RFC 8927 JTD 8-form exclusivity: when each form indicator is in `{0, 1}`
/// and their total is at most `1`, no two distinct forms can be active
/// simultaneously and the resulting form bitmask is `0` or a single bit.
pub fn law_jtd_forms_exclusive(
  f_ref : Int32,
  f_type : Int32,
  f_enum : Int32,
  f_elem : Int32,
  f_props : Int32,
  f_vals : Int32,
  f_disc : Int32,
) -> Bool where {
  proof_require: (f_ref == 0 || f_ref == 1) &&
  (f_type == 0 || f_type == 1) &&
  (f_enum == 0 || f_enum == 1) &&
  (f_elem == 0 || f_elem == 1) &&
  (f_props == 0 || f_props == 1) &&
  (f_vals == 0 || f_vals == 1) &&
  (f_disc == 0 || f_disc == 1) &&
  f_ref + f_type + f_enum + f_elem + f_props + f_vals + f_disc <= 1,
  proof_ensure: res => res == true,
} {
  let mask = f_ref +
    f_type * 2 +
    f_enum * 4 +
    f_elem * 8 +
    f_props * 16 +
    f_vals * 32 +
    f_disc * 64
  let valid_mask = mask == 0 ||
    mask == 1 ||
    mask == 2 ||
    mask == 4 ||
    mask == 8 ||
    mask == 16 ||
    mask == 32 ||
    mask == 64
  let no_pair = f_ref * f_type == 0 &&
    f_ref * f_enum == 0 &&
    f_type * f_enum == 0 &&
    f_props * f_disc == 0 &&
    f_elem * f_vals == 0
  valid_mask && no_pair
}

///|
/// Empty numeric interval decidability: whenever `lo > hi`, or `lo == hi` with
/// at least one strict bound, no integer satisfies both bounds.
pub fn law_interval_empty_decidable(
  x : Int32,
  lo : Int32,
  hi : Int32,
  excl_lo : Bool,
  excl_hi : Bool,
) -> Bool where {
  proof_require: lo > hi || (lo == hi && excl_lo) || (lo == hi && excl_hi),
  proof_ensure: res => res == true,
} {
  let above_lo = if excl_lo { x > lo } else { x >= lo }
  let below_hi = if excl_hi { x < hi } else { x <= hi }
  !(above_lo && below_hi)
}

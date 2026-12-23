// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Any length inside `[lo, hi]` with `0 <= lo <= hi` is non-negative and bounded.
pub fn law_length_bounds(
  val : Int32,
  lo : Int32,
  hi : Int32,
) -> Bool where {
  proof_require: lo >= 0 && hi >= lo && val >= lo && val <= hi,
  proof_ensure: res => res == true,
} {
  val >= 0 && val <= hi
}

///|
/// Strict exclusive bounds imply the corresponding inclusive bounds.
pub fn law_exclusive_implies_inclusive(
  val : Int32,
  lo : Int32,
  hi : Int32,
) -> Bool where {
  proof_require: val > lo && val < hi,
  proof_ensure: res => res == true,
} {
  val >= lo && val <= hi
}

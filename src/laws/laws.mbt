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

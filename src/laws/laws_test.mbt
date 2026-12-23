// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "schema bound laws" {
  assert_true(@laws.law_length_bounds(5, 0, 10))
  assert_true(@laws.law_exclusive_implies_inclusive(5, 1, 9))
}

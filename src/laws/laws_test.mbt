// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "schema bound and soundness laws" {
  assert_true(@laws.law_length_bounds(5, 0, 10))
  assert_true(@laws.law_exclusive_implies_inclusive(5, 1, 9))
  assert_true(@laws.law_ref_hop_terminates(0, 128))
  assert_true(@laws.law_depth_budget_terminates(10, 512))
  assert_true(@laws.law_marks_union_monotone(false, true, false))
  assert_true(@laws.law_marks_union_monotone(true, false, true))
  assert_true(@laws.law_jtd_forms_exclusive(0, 0, 0, 0, 1, 0, 0))
  assert_true(@laws.law_jtd_forms_exclusive(0, 0, 0, 0, 0, 0, 0))
  assert_true(@laws.law_interval_empty_decidable(5, 10, 5, false, false))
  assert_true(@laws.law_interval_empty_decidable(5, 5, 5, true, false))
}

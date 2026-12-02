import copy
import unittest

from delay_sensitivity import CASES, MANDATORY, PHASES, aggregate, compare, observed_boundaries, points_for


def complete_rows():
    return {key: {"scenario": key, "goal_verified": True,
                  "main_model_calls": 1, "fast_model_calls": 1,
                  "main_tool_output_chars": 10, "fast_observation_chars": 20,
                  "elapsed_ms": 1, "assertion_failures": [],
                  "time_accounting_ms": {phase: int(phase == "main_model") for phase in PHASES}}
            for key in CASES}


class DelaySensitivityTest(unittest.TestCase):
    def test_mandatory_and_coarse_inputs_are_explicit(self):
        self.assertEqual(points_for("mandatory"), list(MANDATORY))
        coarse = points_for("coarse")
        self.assertEqual(len(coarse), 34)
        self.assertEqual(len({(main, fast) for _, main, fast in coarse}), 34)
        self.assertTrue({(main, fast) for _, main, fast in MANDATORY} <=
                        {(main, fast) for _, main, fast in coarse})
        self.assertEqual(len(CASES), 24)
        self.assertNotIn("login-code-refused-handoff", CASES)

    def test_failure_is_retained_and_prevents_whole_cohort_gain(self):
        rows = complete_rows()
        failed = CASES[0]
        rows[failed]["goal_verified"] = False
        rows[failed]["assertion_failures"] = ["original final target was not observed"]
        result = compare({"single": complete_rows(), "run": complete_rows(), "task": rows})
        self.assertFalse(result["eligible_for_comparison"])
        self.assertEqual(result["routes"]["task"]["scenario_count"], 24)
        self.assertEqual(result["routes"]["task"]["failed_scenarios"], [failed])
        self.assertEqual(result["routes"]["task"]["elapsed_ms"], 24)
        self.assertIsNone(result["delta_single_ms"])
        self.assertIsNone(result["delta_run_ms"])

    def test_unknown_is_not_zero_and_no_new_subset_is_created(self):
        rows = complete_rows()
        rows[CASES[0]].update(elapsed_ms=None, time_accounting_ms=None, main_model_calls=None)
        result = aggregate(rows)
        self.assertIsNone(result["elapsed_ms"])
        self.assertIsNone(result["main_model_calls"])
        self.assertFalse(result["timing_complete"])
        self.assertTrue(all(value is None for value in result["time_accounting_ms"].values()))
        del rows[CASES[0]]
        with self.assertRaises(ValueError):
            aggregate(rows)

    def test_a_failed_baseline_blocks_both_comparisons(self):
        baseline = complete_rows()
        baseline[CASES[0]]["goal_verified"] = False
        baseline[CASES[0]]["assertion_failures"] = ["original Loading checkpoint failed"]
        result = compare({"single": baseline, "run": complete_rows(), "task": complete_rows()})
        self.assertFalse(result["eligible_for_comparison"])
        self.assertIsNone(result["delta_single_ms"])
        self.assertIsNone(result["delta_run_ms"])

    def test_phase_mismatch_is_rejected(self):
        rows = complete_rows()
        rows[CASES[0]]["time_accounting_ms"]["capture"] = 1
        with self.assertRaises(ValueError):
            aggregate(rows)

    def test_multiple_observed_crossings_are_not_collapsed_to_one_threshold(self):
        points = [{"main_delay_ms": 200, "fast_delay_ms": fast, "eligible_for_comparison": True,
                   "delta_single_ms": delta, "delta_run_ms": delta}
                  for fast, delta in ((0, -10), (100, 20), (200, -5))]
        found = observed_boundaries(points)
        self.assertEqual([row["fast_ms"] for row in found if row["comparison"] == "delta_single_ms"],
                         [[0, 100], [100, 200]])
        unknown = copy.deepcopy(points)
        unknown[1]["eligible_for_comparison"] = False
        unknown[1]["delta_single_ms"] = unknown[1]["delta_run_ms"] = None
        self.assertEqual(observed_boundaries(unknown), [])

    def test_only_an_actually_measured_zero_is_a_tie(self):
        point = {"main_delay_ms": 200, "fast_delay_ms": 87, "eligible_for_comparison": True,
                 "delta_single_ms": 0, "delta_run_ms": -3}
        self.assertEqual(observed_boundaries([point]), [
            {"main_delay_ms": 200, "comparison": "delta_single_ms", "kind": "observed_tie", "fast_ms": 87}])


    def test_optional_read_plan_failure_preserves_original_comparisons(self):
        routes = {route: complete_rows() for route in ("single", "run", "task")}
        self.assertNotIn("delta_read_plan_ms", compare(routes))
        read_plan = complete_rows()
        for row in read_plan.values():
            row["elapsed_ms"] = 2
            row["time_accounting_ms"]["main_model"] = 2
        routes["read_plan"] = read_plan
        result = compare(routes)
        self.assertTrue(result["all_four_routes_complete"])
        self.assertEqual(result["delta_read_plan_ms"], -24)
        failed = CASES[0]
        read_plan[failed]["goal_verified"] = False
        read_plan[failed]["assertion_failures"] = ["original response assertion failed"]
        result = compare(routes)
        self.assertTrue(result["eligible_for_comparison"])
        self.assertEqual((result["delta_single_ms"], result["delta_run_ms"]), (0, 0))
        self.assertFalse(result["eligible_for_read_plan_comparison"])
        self.assertFalse(result["all_four_routes_complete"])
        self.assertIsNone(result["delta_read_plan_ms"])
        self.assertEqual(result["routes"]["read_plan"]["failed_scenarios"], [failed])
        self.assertEqual(result["routes"]["read_plan"]["elapsed_ms"], 48)

    def test_optional_read_plan_unknown_stays_unknown(self):
        routes = {route: complete_rows() for route in ("single", "run", "task", "read_plan")}
        routes["read_plan"][CASES[0]].update(elapsed_ms=None, time_accounting_ms=None, main_model_calls=None)
        result = compare(routes)
        self.assertTrue(result["eligible_for_comparison"])
        self.assertFalse(result["eligible_for_read_plan_comparison"])
        self.assertFalse(result["all_four_routes_complete"])
        self.assertIsNone(result["delta_read_plan_ms"])
        self.assertIsNone(result["routes"]["read_plan"]["elapsed_ms"])
        self.assertIsNone(result["routes"]["read_plan"]["main_model_calls"])

    def test_new_pair_eligibility_is_separate_from_the_original_three(self):
        routes = {route: complete_rows() for route in ("single", "run", "task", "read_plan")}
        routes["single"][CASES[0]].update(goal_verified=False, assertion_failures=["original baseline failed"])
        result = compare(routes)
        self.assertFalse(result["eligible_for_comparison"])
        self.assertIsNone(result["delta_single_ms"])
        self.assertIsNone(result["delta_run_ms"])
        self.assertTrue(result["eligible_for_read_plan_comparison"])
        self.assertEqual(result["delta_read_plan_ms"], 0)
        self.assertFalse(result["all_four_routes_complete"])
        routes["task"][CASES[0]].update(goal_verified=False, assertion_failures=["task also failed"])
        result = compare(routes)
        self.assertFalse(result["eligible_for_read_plan_comparison"])
        self.assertIsNone(result["delta_read_plan_ms"])

    def test_read_plan_boundaries_use_their_own_validity_and_do_not_bridge_gaps(self):
        points = [{"main_delay_ms": 2000, "fast_delay_ms": fast,
                   "eligible_for_comparison": False, "delta_single_ms": None, "delta_run_ms": None,
                   "eligible_for_read_plan_comparison": True, "delta_read_plan_ms": delta}
                  for fast, delta in ((0, -10), (100, 20), (200, -5))]
        found = observed_boundaries(points)
        self.assertEqual([(row["comparison"], row["fast_ms"]) for row in found],
                         [("delta_read_plan_ms", [0, 100]), ("delta_read_plan_ms", [100, 200])])
        points[1].update(eligible_for_read_plan_comparison=False, delta_read_plan_ms=None)
        self.assertEqual(observed_boundaries(points), [])
        points[0]["delta_read_plan_ms"] = 0
        self.assertEqual(observed_boundaries(points[:1]), [
            {"main_delay_ms": 2000, "comparison": "delta_read_plan_ms", "kind": "observed_tie", "fast_ms": 0}])


if __name__ == "__main__":
    unittest.main()

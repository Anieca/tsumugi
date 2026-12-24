import datetime
import unittest

import ci_runs

SHORTAGE = [{"message": "The job was not acquired by Runner of type hosted even after multiple attempts"}]
NOW = datetime.datetime(2026, 12, 23, 4, 30, tzinfo=datetime.timezone.utc)


def run(attempt=1, conclusion="failure", updated="2026-12-23T04:25:05Z"):
    return {"status": "completed", "conclusion": conclusion, "run_attempt": attempt, "updated_at": updated}


def jobs(*conclusions):
    return [{"id": i, "conclusion": c} for i, c in enumerate(conclusions)]


class RunnerShortageTests(unittest.TestCase):
    def test_cancelled_without_runner_is_retried(self):
        self.assertTrue(ci_runs.retryable(run(), jobs("success", "success", "cancelled"), {2: SHORTAGE}))

    def test_real_failure_is_not_retried(self):
        self.assertFalse(ci_runs.retryable(run(), jobs("success", "failure", "cancelled"), {2: SHORTAGE}))

    def test_cancelled_by_hand_is_not_retried(self):
        self.assertFalse(ci_runs.retryable(run(), jobs("success", "cancelled"), {1: []}))

    def test_gives_up_after_max_attempts(self):
        self.assertTrue(ci_runs.retryable(run(ci_runs.MAX_ATTEMPTS - 1), jobs("cancelled"), {0: SHORTAGE}))
        self.assertFalse(ci_runs.retryable(run(ci_runs.MAX_ATTEMPTS), jobs("cancelled"), {0: SHORTAGE}))

    def test_green_or_running_run_is_not_retried(self):
        self.assertFalse(ci_runs.retryable(run(conclusion="success"), jobs("success"), {}))
        self.assertFalse(ci_runs.retryable(dict(run(), status="in_progress"), jobs("cancelled"), {0: SHORTAGE}))

    def test_waits_only_while_retry_can_still_start(self):
        self.assertTrue(ci_runs.waiting(run(), jobs("cancelled"), {0: SHORTAGE}, NOW))
        late = NOW + datetime.timedelta(seconds=ci_runs.RETRY_GRACE)
        self.assertFalse(ci_runs.waiting(run(), jobs("cancelled"), {0: SHORTAGE}, late))


if __name__ == "__main__":
    unittest.main()

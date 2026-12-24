#!/usr/bin/env python3
"""CI の macOS ジョブがランナー不足で取り消されたかを判定する: python3 Tools/release/ci_runs.py <retryable|waiting> <run id>

retryable: 最新の試行で緑にならなかったジョブがすべて「ランナーが付かずに取り消された」もので、
           試行が MAX_ATTEMPTS 未満なら 0 (Retry ワークフローがそのジョブだけ流し直す)。
waiting:   retryable に加えて、取り消されてから RETRY_GRACE 秒以内なら 0 (scripts/ci-status.sh --wait が待ち続ける)。
それ以外は 1。
"""
import datetime
import json
import subprocess
import sys

MAX_ATTEMPTS = 4
RETRY_GRACE = 600
NOT_ACQUIRED = "was not acquired by Runner"


def runner_shortage(jobs, annotations):
    unfinished = [j for j in jobs if j["conclusion"] not in ("success", "skipped")]
    return bool(unfinished) and all(
        j["conclusion"] == "cancelled" and any(NOT_ACQUIRED in a["message"] for a in annotations.get(j["id"], []))
        for j in unfinished)


def retryable(run, jobs, annotations):
    return (run["status"] == "completed" and run["conclusion"] == "failure"
            and run["run_attempt"] < MAX_ATTEMPTS and runner_shortage(jobs, annotations))


def waiting(run, jobs, annotations, now):
    updated = datetime.datetime.fromisoformat(run["updated_at"].replace("Z", "+00:00"))
    return retryable(run, jobs, annotations) and (now - updated).total_seconds() < RETRY_GRACE


def gh(path):
    return json.loads(subprocess.run(["gh", "api", path], capture_output=True, text=True, check=True).stdout)


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ("retryable", "waiting"):
        sys.exit(__doc__)
    if not sys.argv[2].isdigit():
        sys.exit(1)
    repo = subprocess.run(["sh", "-c", "git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\\.git$##'"],
                          capture_output=True, text=True).stdout.strip()
    try:
        run = gh(f"repos/{repo}/actions/runs/{sys.argv[2]}")
        jobs = gh(f"repos/{repo}/actions/runs/{sys.argv[2]}/attempts/{run['run_attempt']}/jobs?per_page=100")["jobs"]
        annotations = {j["id"]: gh(f"repos/{repo}/check-runs/{j['id']}/annotations")
                       for j in jobs if j["conclusion"] == "cancelled"}
    except (subprocess.CalledProcessError, KeyError, ValueError):
        sys.exit(1)
    now = datetime.datetime.now(datetime.timezone.utc)
    ok = retryable(run, jobs, annotations) if sys.argv[1] == "retryable" else waiting(run, jobs, annotations, now)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()

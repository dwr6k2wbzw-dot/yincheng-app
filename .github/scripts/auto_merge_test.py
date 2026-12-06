#!/usr/bin/env python3
"""auto_merge.py 的測試（不連網）：python3 .github/scripts/auto_merge_test.py"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auto_merge as am  # noqa: E402

am.time.sleep = lambda s: None  # 重試不用真的等

DBT = ".github/workflows/db-tests.yml"
PRC = ".github/workflows/pr-check.yml"
UIS = ".github/workflows/ui-shots.yml"


def run(name, status="completed", conclusion="success"):
    return {"name": name, "status": status, "conclusion": conclusion if status == "completed" else None}


def wf(path, id=1, status="completed", conclusion="success"):
    return {"id": id, "path": path, "name": path, "status": status,
            "conclusion": conclusion if status == "completed" else None, "html_url": f"https://x/{id}"}


class Decide(unittest.TestCase):
    def test_all_success_merges(self):
        self.assertEqual(am.decide([run("check"), run("test", conclusion="skipped")], [wf(PRC)], [PRC])[0], "merge")

    def test_nothing_required_nothing_listed_merges(self):
        self.assertEqual(am.decide([], [], []), ("merge", []))

    def test_required_not_registered_waits(self):
        # 審查 P1：剛推的提交，檢查還沒登記 → 不能當成全過
        action, items = am.decide([], [], [PRC])
        self.assertEqual((action, items[0]["name"]), ("wait", PRC))

    def test_required_running_waits(self):
        self.assertEqual(am.decide([], [wf(PRC, status="in_progress")], [PRC])[0], "wait")

    def test_required_failed_or_cancelled_blocks(self):
        for c in ("failure", "cancelled", "timed_out", "action_required", "startup_failure"):
            with self.subTest(c):
                self.assertEqual(am.decide([], [wf(PRC, conclusion=c)], [PRC])[0], "fail")

    def test_required_uses_latest_run(self):
        runs = [wf(PRC, id=1, conclusion="cancelled"), wf(PRC, id=2)]
        self.assertEqual(am.decide([], runs, [PRC])[0], "merge")
        runs = [wf(PRC, id=2, conclusion="failure"), wf(PRC, id=1)]
        self.assertEqual(am.decide([], runs, [PRC])[0], "fail")

    def test_other_check_pending_waits(self):
        self.assertEqual(am.decide([run("check"), run("test", status="queued")], [wf(PRC)], [PRC])[0], "wait")

    def test_other_check_failure_blocks(self):
        for c in ("failure", "cancelled", "timed_out", "stale"):
            with self.subTest(c):
                self.assertEqual(am.decide([run("test", conclusion=c)], [wf(PRC)], [PRC])[0], "fail")

    def test_failure_wins_over_pending(self):
        action, items = am.decide([run("a", conclusion="failure"), run("b", status="in_progress")], [], [])
        self.assertEqual((action, [i["name"] for i in items]), ("fail", ["a"]))

    def test_own_job_ignored(self):
        self.assertEqual(am.decide([run("check"), run(am.SELF_JOB, status="in_progress")], [], [])[0], "merge")
        self.assertEqual(am.decide([run(am.SELF_JOB, conclusion="failure")], [], [])[0], "merge")


class Required(unittest.TestCase):
    ops = [{"path": DBT, "paths": ["supabase/*", "tests/*", "importer/*", "sync/*", "data/*", "dev/*", DBT]}]
    app = [{"path": PRC}, {"path": UIS, "branches": ["ui/*"]}]

    def test_ops_paths(self):
        self.assertEqual(am.required_for(self.ops, "x", ["supabase/migrations/0207_a.sql"]), [DBT])
        self.assertEqual(am.required_for(self.ops, "x", ["CLAUDE.md", "app/lib/a.dart", ".github/scripts/a.py"]), [])

    def test_app_branches(self):
        self.assertEqual(am.required_for(self.app, "ui/keep-mom", ["lib/a.dart"]), [PRC, UIS])
        self.assertEqual(am.required_for(self.app, "ui/a/b", ["lib/a.dart"]), [PRC, UIS])
        self.assertEqual(am.required_for(self.app, "fix/a", ["lib/a.dart"]), [PRC])


class Dispatch(unittest.TestCase):
    skip = ["*.md", "docs/*"]  # 跟 db-tests.yml 的 paths-ignore（**.md、docs/**）一樣

    def test_docs_only_skips(self):
        self.assertFalse(am.needs_dispatch(["CLAUDE.md", "docs/handover/功能紀錄.md", "tests/README.md"], self.skip))

    def test_code_dispatches(self):
        self.assertTrue(am.needs_dispatch(["CLAUDE.md", "supabase/migrations/0207_x.sql"], self.skip))

    def test_no_skip_list_always_dispatches(self):
        self.assertTrue(am.needs_dispatch(["README.md"], []))


class Label(unittest.TestCase):
    def test_label(self):
        self.assertTrue(am.has_label({"labels": [{"name": "bug"}, {"name": "老闆核准"}]}))
        self.assertFalse(am.has_label({"labels": [{"name": "老闆"}]}))
        self.assertFalse(am.has_label({"labels": []}))


class FakeGitHub:
    """假的 GitHub：記錄呼叫，不連網。prs：每次讀 PR 依序回傳（用來模擬讀完之後狀態變了）。"""
    repo = "o/r"

    def __init__(self, labels, checks=(), runs=(), files=("supabase/migrations/0207_x.sql",), comments=(),
                 dispatch_status=204):
        self.pr = {"number": 7, "state": "open", "draft": False, "merged": False, "title": "測試",
                   "merge_commit_sha": None, "labels": [{"name": n} for n in labels], "base": {"ref": "main"},
                   "head": {"sha": "abc1234def", "ref": "fix/x", "repo": {"full_name": "o/r"}}}
        self.later = []  # 第二次以後讀 PR 時回傳的版本
        self.checks, self.runs = list(checks), list(runs)
        self.files = [{"filename": f} for f in files]
        self.comments = [{"body": b} for b in comments]
        self.dispatch_status = dispatch_status
        self.calls, self.reads = [], 0

    def call(self, method, path, body=None):
        self.calls.append((method, path, body))
        if method == "PUT":
            return 200, {"sha": "fffeee1"}
        if "dispatches" in path:
            return self.dispatch_status, ({"message": "boom"} if self.dispatch_status >= 300 else None)
        return 204, None

    def get(self, path):
        self.reads += 1
        if self.reads > 1 and self.later:
            return self.later.pop(0)
        return self.pr

    def get_all(self, path, key=None):
        if "/check-runs" in path:
            return self.checks
        if "/actions/runs" in path:
            return self.runs
        if "/files" in path:
            return self.files
        if "/comments" in path:
            return self.comments
        raise AssertionError(path)

    def comment(self, number, text):
        self.comments.append({"body": text})

    def methods(self):
        return [(m, p) for m, p, _ in self.calls]


CFG = {"base": "main", "required": Required.ops, "dispatch_workflow": "db-tests.yml",
       "dispatch_note": "", "dispatch_skip": ["*.md", "docs/*"]}
MERGE = ("PUT", "/pulls/7/merge")
DISPATCH = ("POST", "/actions/workflows/db-tests.yml/dispatches")


class Flow(unittest.TestCase):
    def test_no_label_does_nothing(self):
        gh = FakeGitHub([], runs=[wf(DBT)])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual((gh.calls, gh.comments), ([], []))

    def test_success_merges_and_dispatches(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH])
        self.assertEqual(gh.calls[0][2]["sha"], "abc1234def")
        self.assertEqual(gh.calls[0][2]["merge_method"], "squash")
        self.assertIn("已自動合併（台灣時間", gh.comments[-1]["body"])
        self.assertIn(am.dispatch_marker("done", "fffeee1"), gh.comments[-1]["body"])

    def test_required_missing_does_not_merge(self):
        # 審查 P1：改到 migration，db-tests 還沒登記 → 不合併
        gh = FakeGitHub(["老闆核准"])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual((gh.calls, gh.comments), ([], []))

    def test_docs_only_merges_without_dispatch(self):
        gh = FakeGitHub(["老闆核准"], files=["CLAUDE.md"])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE])

    def test_pending_does_nothing(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT, status="in_progress")])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual((gh.calls, gh.comments), ([], []))

    def test_failure_comments_once_per_commit(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT, conclusion="failure")])
        am.handle_pr(gh, 7, CFG)
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])
        self.assertEqual(len(gh.comments), 1)
        self.assertIn("不自動合併", gh.comments[0]["body"])
        self.assertIn(am.fail_marker("abc1234def", DBT), gh.comments[0]["body"])

    def test_label_removed_before_merge(self):
        # 審查 P2：判斷完、送出合併前標籤被拿掉 → 不合併
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)])
        gone = dict(gh.pr, labels=[])
        gh.later = [gone]
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])

    def test_new_commit_before_merge(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)])
        gh.later = [dict(gh.pr, head=dict(gh.pr["head"], sha="9999999"))]
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])

    def test_fork_ignored(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)])
        gh.pr["head"]["repo"] = {"full_name": "someone/fork"}
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])

    def test_dispatch_failure_retries_then_rerun_fills_in(self):
        # 審查 P2：合併後觸發失敗 → 重試 3 次、留言、這次失敗；之後 Re-run 會補觸發
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], dispatch_status=503)
        with self.assertRaises(SystemExit):
            am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH, DISPATCH, DISPATCH])
        self.assertIn(am.dispatch_marker("failed", "fffeee1"), gh.comments[-1]["body"])

        gh.pr.update(state="closed", merged=True, merge_commit_sha="fffeee1")
        gh.calls, gh.dispatch_status = [], 204
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [DISPATCH])
        self.assertIn("補觸發成功", gh.comments[-1]["body"])

        gh.calls = []
        am.handle_pr(gh, 7, CFG)  # 補過了就不再觸發
        self.assertEqual(gh.calls, [])

    def test_merged_without_failure_not_redispatched(self):
        gh = FakeGitHub(["老闆核准"], comments=[am.dispatch_marker("done", "fffeee1")])
        gh.pr.update(state="closed", merged=True, merge_commit_sha="fffeee1")
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])


if __name__ == "__main__":
    unittest.main()

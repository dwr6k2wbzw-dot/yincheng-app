#!/usr/bin/env python3
"""auto_merge.py 的判斷測試（不連網）：python3 .github/scripts/auto_merge_test.py"""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auto_merge as am  # noqa: E402


def run(name, status="completed", conclusion="success"):
    return {"name": name, "status": status, "conclusion": conclusion if status == "completed" else None}


class Decide(unittest.TestCase):
    def test_all_success_merges(self):
        self.assertEqual(am.decide([run("check"), run("test", conclusion="skipped")])[0], "merge")

    def test_no_checks_merges(self):
        self.assertEqual(am.decide([]), ("merge", []))

    def test_pending_waits(self):
        action, runs = am.decide([run("check"), run("test", status="in_progress")])
        self.assertEqual((action, [r["name"] for r in runs]), ("wait", ["test"]))

    def test_queued_waits(self):
        self.assertEqual(am.decide([run("test", status="queued")])[0], "wait")

    def test_failure_and_cancel_block(self):
        for c in ("failure", "cancelled", "timed_out", "action_required", "startup_failure", "stale"):
            with self.subTest(c):
                self.assertEqual(am.decide([run("check"), run("test", conclusion=c)])[0], "fail")

    def test_failure_wins_over_pending(self):
        action, runs = am.decide([run("a", conclusion="failure"), run("b", status="in_progress")])
        self.assertEqual((action, [r["name"] for r in runs]), ("fail", ["a"]))

    def test_own_job_ignored(self):
        own = run(am.SELF_JOB, status="in_progress")
        self.assertEqual(am.decide([run("check"), own])[0], "merge")
        self.assertEqual(am.decide([run(am.SELF_JOB, conclusion="failure")])[0], "merge")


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
    """假的 GitHub：記錄呼叫，不連網。"""
    repo = "o/r"

    def __init__(self, labels, runs, files=("supabase/migrations/0207_x.sql",), comments=()):
        self.pr = {"number": 7, "state": "open", "draft": False, "merged": False, "title": "測試",
                   "labels": [{"name": n} for n in labels], "base": {"ref": "main"},
                   "head": {"sha": "abc1234def", "repo": {"full_name": "o/r"}}}
        self.runs, self.files = list(runs), [{"filename": f} for f in files]
        self.comments = [{"body": b} for b in comments]
        self.calls = []

    def call(self, method, path, body=None):
        self.calls.append((method, path, body))
        if method == "PUT":
            return 200, {"sha": "fffeee1"}
        return 204, None

    def get(self, path):
        return self.pr

    def get_all(self, path, key=None):
        if "/check-runs" in path:
            return self.runs
        if "/actions/runs" in path:
            return []
        if "/files" in path:
            return self.files
        if "/comments" in path:
            return self.comments
        raise AssertionError(path)

    def comment(self, number, text):
        self.comments.append({"body": text})


CFG = {"base": "main", "dispatch_workflow": "deploy.yml", "dispatch_note": "",
       "dispatch_skip": ["*.md", "docs/*"], "settle_seconds": 0}


class Flow(unittest.TestCase):
    def test_no_label_does_nothing(self):
        gh = FakeGitHub([], [run("test")])
        am.handle_pr(gh, 7, CFG, from_pr_event=True)
        self.assertEqual((gh.calls, gh.comments), ([], []))

    def test_success_merges_and_dispatches(self):
        gh = FakeGitHub(["老闆核准"], [run("test")])
        am.handle_pr(gh, 7, CFG, from_pr_event=False)
        self.assertEqual(gh.calls[0][:2], ("PUT", "/pulls/7/merge"))
        self.assertEqual(gh.calls[0][2]["sha"], "abc1234def")
        self.assertEqual(gh.calls[0][2]["merge_method"], "squash")
        self.assertEqual(gh.calls[1][:2], ("POST", "/actions/workflows/deploy.yml/dispatches"))
        self.assertIn("已自動合併（台灣時間", gh.comments[-1]["body"])

    def test_docs_only_merge_does_not_dispatch(self):
        gh = FakeGitHub(["老闆核准"], [], files=["CLAUDE.md"])
        am.handle_pr(gh, 7, CFG, from_pr_event=True)
        self.assertEqual([c[0] for c in gh.calls], ["PUT"])

    def test_pending_does_nothing(self):
        gh = FakeGitHub(["老闆核准"], [run("test", status="in_progress")])
        am.handle_pr(gh, 7, CFG, from_pr_event=True)
        self.assertEqual((gh.calls, gh.comments), ([], []))

    def test_failure_comments_once_per_commit(self):
        gh = FakeGitHub(["老闆核准"], [run("test", conclusion="failure")])
        am.handle_pr(gh, 7, CFG, from_pr_event=True)
        am.handle_pr(gh, 7, CFG, from_pr_event=False)
        self.assertEqual(gh.calls, [])
        self.assertEqual(len(gh.comments), 1)
        self.assertIn("不自動合併", gh.comments[0]["body"])
        self.assertIn(am.fail_marker("abc1234def", "test"), gh.comments[0]["body"])

    def test_fork_or_other_base_ignored(self):
        gh = FakeGitHub(["老闆核准"], [run("test")])
        gh.pr["head"]["repo"]["full_name"] = "someone/fork"
        am.handle_pr(gh, 7, CFG, from_pr_event=True)
        self.assertEqual(gh.calls, [])


if __name__ == "__main__":
    unittest.main()

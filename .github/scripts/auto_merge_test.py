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


_ids = iter(range(1000, 10**6))


def run(name, status="completed", conclusion="success", suite=None, id=None):
    """check-run；suite：所屬那次工作流程執行的 check_suite_id。"""
    return {"id": id or next(_ids), "name": name, "status": status, "app": {"slug": "github-actions"},
            "check_suite": {"id": suite}, "conclusion": conclusion if status == "completed" else None}


def wf(path, id=1, status="completed", conclusion="success", pr=7, base="main"):
    """替 PR #pr（目標分支 base）跑的 pull_request 執行。"""
    return {"id": id, "path": path, "name": path, "status": status, "event": "pull_request", "check_suite_id": 500 + id,
            "pull_requests": [{"number": pr, "base": {"ref": base}}] if pr else [],
            "conclusion": conclusion if status == "completed" else None, "html_url": f"https://x/{id}"}


def push_wf(path, branch, repo="o/r", id=1, conclusion="success"):
    return {"id": id, "path": path, "name": path, "status": "completed", "conclusion": conclusion,
            "event": "push", "head_branch": branch, "head_repository": {"full_name": repo},
            "pull_requests": [], "html_url": f"https://x/{id}"}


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

    app = [{"path": PRC}, {"path": UIS, "event": "push", "branches": ["ui/*"]}]

    def paths(self, specs, branch, files):
        return [s["path"] for s in am.required_for(specs, branch, files)]

    def test_ops_paths(self):
        self.assertEqual(self.paths(self.ops, "x", ["supabase/migrations/0207_a.sql"]), [DBT])
        self.assertEqual(self.paths(self.ops, "x", ["CLAUDE.md", "app/lib/a.dart", ".github/scripts/a.py"]), [])

    def test_app_branches(self):
        self.assertEqual(self.paths(self.app, "ui/keep-mom", ["lib/a.dart"]), [PRC, UIS])
        self.assertEqual(self.paths(self.app, "ui/a/b", ["lib/a.dart"]), [PRC, UIS])
        self.assertEqual(self.paths(self.app, "fix/a", ["lib/a.dart"]), [PRC])


class Belongs(unittest.TestCase):
    """複審 P1：同一個提交在別的 PR／別的目標分支／別的分支跑過的成功，不能算這個 PR 過了。"""
    pr = {"number": 7, "base": {"ref": "main"}, "head": {"ref": "ui/x"}}
    prc, uis = {"path": PRC}, {"path": UIS, "event": "push"}

    def test_pull_request_run_of_this_pr(self):
        self.assertTrue(am.belongs(wf(PRC), self.prc, self.pr, "o/r"))

    def test_pull_request_run_of_other_pr_or_base(self):
        self.assertFalse(am.belongs(wf(PRC, pr=8), self.prc, self.pr, "o/r"))
        self.assertFalse(am.belongs(wf(PRC, base="release"), self.prc, self.pr, "o/r"))
        self.assertFalse(am.belongs(wf(PRC, pr=None), self.prc, self.pr, "o/r"))

    def test_wrong_event_or_path(self):
        self.assertFalse(am.belongs(dict(wf(PRC), event="workflow_dispatch"), self.prc, self.pr, "o/r"))
        self.assertFalse(am.belongs(wf(DBT), self.prc, self.pr, "o/r"))
        self.assertFalse(am.belongs(push_wf(PRC, "ui/x"), self.prc, self.pr, "o/r"))

    def test_push_run_on_head_branch(self):
        self.assertTrue(am.belongs(push_wf(UIS, "ui/x"), self.uis, self.pr, "o/r"))
        self.assertFalse(am.belongs(push_wf(UIS, "ui/other"), self.uis, self.pr, "o/r"))
        self.assertFalse(am.belongs(push_wf(UIS, "ui/x", repo="someone/fork"), self.uis, self.pr, "o/r"))
        self.assertFalse(am.belongs(wf(UIS), self.uis, self.pr, "o/r"))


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
                 dispatch_status=204, downstream=(), merge_status=200):
        self.pr = {"number": 7, "state": "open", "draft": False, "merged": False, "title": "測試",
                   "merge_commit_sha": None, "labels": [{"name": n} for n in labels], "base": {"ref": "main"},
                   "head": {"sha": "abc1234def", "ref": "fix/x", "repo": {"full_name": "o/r"}}}
        self.later = []  # 第二次以後讀 PR 時回傳的版本
        self.checks, self.runs = list(checks), list(runs)
        self.files = [{"filename": f} for f in files]
        self.comments = [{"body": b, "user": {"login": am.BOT}} for b in comments]
        self.dispatch_status = dispatch_status  # 數字，或依序回傳的清單
        self.downstream = list(downstream)  # 每次查下游執行依序回傳的 (狀態, 筆數)；用完回 (200, 0)
        self.merge_status = merge_status
        self.calls, self.reads = [], 0

    def call(self, method, path, body=None):
        self.calls.append((method, path, body))
        if method == "PUT":
            if self.merge_status >= 300:
                return self.merge_status, {"message": "The read operation timed out"}
            return 200, {"sha": "fffeee1"}
        if "dispatches" in path:
            st = self.dispatch_status.pop(0) if isinstance(self.dispatch_status, list) else self.dispatch_status
            return st, ({"message": "boom"} if st >= 300 else None)
        if method == "GET" and "/actions/workflows/" in path:
            st, n = self.downstream.pop(0) if self.downstream else (200, 0)
            return st, ({"total_count": n} if st < 300 else {"message": "x"})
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
        self.comments.append({"body": text, "user": {"login": am.BOT}})

    def methods(self):
        return [(m, p) for m, p, _ in self.calls]


CFG = {"base": "main", "required": Required.ops, "dispatch_workflow": "db-tests.yml",
       "dispatch_note": "", "dispatch_skip": ["*.md", "docs/*"]}
MERGE = ("PUT", "/pulls/7/merge")
DISPATCH = ("POST", "/actions/workflows/db-tests.yml/dispatches")
RUNS = ("GET", "/actions/workflows/db-tests.yml/runs?head_sha=fffeee1&per_page=1")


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

    def test_other_pr_success_does_not_count(self):
        # 複審 P1：同一個提交在別的 PR（或目標分支不是 main）跑過的成功，不算這個 PR 過了
        for other in (wf(DBT, pr=8), wf(DBT, base="release"), dict(wf(DBT), event="push")):
            with self.subTest(other=other):
                gh = FakeGitHub(["老闆核准"], runs=[other])
                am.handle_pr(gh, 7, CFG)
                self.assertEqual((gh.calls, gh.comments), ([], []))

    def test_other_pr_failure_does_not_block(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT, id=2, pr=8, conclusion="failure"), wf(DBT, id=1)])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH])

    def test_dispatch_failure_retries_then_rerun_fills_in(self):
        # 審查 P2：合併後觸發失敗 → 重試 3 次、留言、這次失敗；之後 Re-run 會補觸發
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], dispatch_status=503)
        with self.assertRaises(SystemExit):
            am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH, RUNS, DISPATCH, RUNS, DISPATCH, RUNS])
        self.assertIn(am.dispatch_marker("failed", "fffeee1"), gh.comments[-1]["body"])

        merged(gh)
        gh.calls, gh.dispatch_status = [], 204
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [RUNS, DISPATCH])
        self.assertIn("補觸發成功", gh.comments[-1]["body"])

        gh.calls = []
        am.handle_pr(gh, 7, CFG)  # 補過了就不再觸發
        self.assertEqual(gh.calls, [])

    def test_dispatch_timeout_but_started_not_resent(self):
        # 複審 P2：送出觸發時讀取逾時（599），其實已經觸發了 → 下一輪先查到下游在跑，不再送
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], dispatch_status=[599], downstream=[(200, 1)])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH, RUNS])
        self.assertIn(am.dispatch_marker("done", "fffeee1"), gh.comments[-1]["body"])

    def test_rerun_without_comment_checks_downstream(self):
        # 複審 P2：上次留言也失敗了（沒有任何標記）→ 重跑以合併提交查下游；已經在跑就不重送、沒有就補
        gh = FakeGitHub(["老闆核准"], downstream=[(200, 1)])
        merged(gh)
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [RUNS])
        self.assertIn("head_sha=fffeee1", gh.calls[0][1])

        gh = FakeGitHub(["老闆核准"])
        merged(gh)
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [RUNS, DISPATCH])

    def test_rerun_cannot_check_downstream_fails(self):
        gh = FakeGitHub(["老闆核准"], downstream=[(599, 0)])
        merged(gh)
        with self.assertRaises(SystemExit):
            am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [RUNS])

    def test_merged_by_human_or_done_not_redispatched(self):
        gh = FakeGitHub(["老闆核准"])
        merged(gh, by="eason")  # 人手動合併：push 會照常觸發
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])

        gh = FakeGitHub(["老闆核准"], comments=[am.dispatch_marker("done", "fffeee1")])
        merged(gh)
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])

        gh = FakeGitHub(["老闆核准"], files=["CLAUDE.md"])
        merged(gh)
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])

    def test_merge_timeout_but_merged_still_dispatches(self):
        # 送出合併時逾時，其實合併成功了 → 照樣觸發下游
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], merge_status=599)
        gh.later = [gh.pr, dict(gh.pr, state="closed", merged=True, merge_commit_sha="fffeee1",
                                merged_by={"login": am.BOT})]
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, RUNS, DISPATCH])  # 結果不明 → 先查下游沒人送過，才送
        self.assertIn("已自動合併", gh.comments[-1]["body"])

    def test_merge_error_comments_and_fails(self):
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], merge_status=405)
        with self.assertRaises(SystemExit):
            am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE])
        self.assertIn("請手動合併", gh.comments[-1]["body"])


    def test_other_pr_failed_job_does_not_block(self):
        # 第三輪 P2：同一個提交在別的 PR 跑的 job 失敗，不擋這個 PR；這個 PR 自己的 job 失敗照樣擋
        other = wf(DBT, id=9, pr=8, conclusion="failure")
        mine = wf(DBT, id=1)
        gh = FakeGitHub(["老闆核准"], runs=[other, mine],
                        checks=[run("test", suite=501, id=1), run("test", conclusion="failure", suite=509, id=2)])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH])

        gh = FakeGitHub(["老闆核准"], runs=[mine], checks=[run("test", conclusion="failure", suite=501)])
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.calls, [])
        self.assertIn("不自動合併", gh.comments[-1]["body"])

    def test_checks_for_pr_latest_per_name_after_filtering(self):
        pr = {"number": 7, "base": {"ref": "main"}, "head": {"ref": "fix/x"}}
        runs = [wf(DBT, id=1), wf(DBT, id=9, pr=8), push_wf(UIS, "ui/other", id=3) | {"check_suite_id": 503},
                {"id": 4, "event": "workflow_dispatch", "check_suite_id": 504}]
        checks = [run("t", suite=501, id=10, conclusion="failure"), run("t", suite=501, id=11),
                  run("t", suite=509, id=12, conclusion="failure"), run("shots", suite=503, id=13, conclusion="failure"),
                  run("d", suite=504, id=14), {"id": 15, "name": "外部", "app": {"slug": "ci"}, "status": "completed",
                                               "conclusion": "success"}]
        got = am.checks_for_pr(checks, runs, pr, "o/r")
        self.assertEqual([c["id"] for c in got], [11, 14, 15])

    def test_merge_405_already_merged_by_other_job_not_dispatched(self):
        # 第三輪 P2：GitHub 明確回錯誤、重讀發現已經合併 → 是別的工作合併的，由它觸發，這裡不重送
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], merge_status=405)
        gh.later = [gh.pr, dict(gh.pr, state="closed", merged=True, merge_commit_sha="fffeee1",
                                merged_by={"login": am.BOT})]
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE])
        self.assertEqual(gh.comments, [])

    def test_merge_timeout_checks_downstream_first(self):
        # 合併逾時、其實已合併，而且下游已經有人觸發 → 不重送
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], merge_status=599, downstream=[(200, 1)])
        gh.later = [gh.pr, dict(gh.pr, state="closed", merged=True, merge_commit_sha="fffeee1",
                                merged_by={"login": am.BOT})]
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, RUNS])

    def test_dispatch_timeout_and_unknown_downstream_not_resent(self):
        # 第三輪 P2：送出逾時、查下游也失敗 → 不重送，請人 Re-run
        gh = FakeGitHub(["老闆核准"], runs=[wf(DBT)], dispatch_status=[599], downstream=[(599, 0)])
        with self.assertRaises(SystemExit):
            am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [MERGE, DISPATCH, RUNS])
        self.assertIn(am.dispatch_marker("failed", "fffeee1"), gh.comments[-1]["body"])

    def test_marker_from_other_user_ignored(self):
        # 第三輪 P2：別人貼的完成標記不算，照樣查下游
        gh = FakeGitHub(["老闆核准"])
        gh.comments = [{"body": am.dispatch_marker("done", "fffeee1"), "user": {"login": "someone"}}]
        merged(gh)
        am.handle_pr(gh, 7, CFG)
        self.assertEqual(gh.methods(), [RUNS, DISPATCH])


def merged(gh, by=am.BOT):
    gh.pr.update(state="closed", merged=True, merge_commit_sha="fffeee1", merged_by={"login": by})


class Call(unittest.TestCase):
    def test_timeout_returns_599(self):
        # 複審 P2：讀取逾時（TimeoutError）不能讓程式直接中斷
        orig = am.urllib.request.urlopen
        try:
            for exc in (TimeoutError("The read operation timed out"), ConnectionResetError("reset")):
                with self.subTest(exc=exc):
                    def boom(*a, **k):
                        raise exc
                    am.urllib.request.urlopen = boom
                    st, body = am.GitHub("o/r", "t").call("POST", "/x", {})
                    self.assertEqual(st, 599)
                    self.assertIn(type(exc).__name__, body["message"])
        finally:
            am.urllib.request.urlopen = orig

if __name__ == "__main__":
    unittest.main()

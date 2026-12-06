#!/usr/bin/env python3
"""老闆核准後自動合併（2026-12-06，兩個 repo 同一份；設定由 auto-merge.yml 的環境變數帶進來）。

PR 有「老闆核准」標籤 → 等這個 PR 最新提交的所有檢查都跑完：
  - 全部成功（含略過）→ squash 合併，PR 留言寫合併時間（台灣時間）
  - 任何一項失敗／取消／逾時 → 不合併，PR 留言寫哪一項（同一個提交、同一項只留一次）
  - 還有檢查在跑 → 這次不動，等它跑完的 workflow_run 再叫醒
沒有標籤的 PR 一律不動。

用 GitHub 內建權杖合併，GitHub 不會因此觸發 push 到 main 的工作流程，
所以合併後由這裡主動 workflow_dispatch（DISPATCH_WORKFLOW），讓部署／migration 照舊。
內建權杖不能合併有改到 .github/workflows/ 的 PR（GitHub 限制），合併失敗會留言，要人手動合併。

只用標準函式庫；只呼叫 GitHub API，不 checkout、不執行 PR 的程式碼。
本機測試：python3 .github/scripts/auto_merge_test.py
"""
import datetime
import fnmatch
import json
import os
import sys
import time
import urllib.error
import urllib.request

LABEL = os.environ.get("AUTO_MERGE_LABEL", "老闆核准")
# 自己這個 job 的名字：它自己的檢查不能算進「所有檢查」，不然會永遠在等自己
SELF_JOB = os.environ.get("SELF_JOB_NAME", "老闆核准後自動合併")
OK_CONCLUSIONS = {"success", "skipped", "neutral"}
TAIPEI = datetime.timezone(datetime.timedelta(hours=8))


# ---------- 判斷（純函式，auto_merge_test.py 測這幾個） ----------

def decide(check_runs):
    """回傳 (動作, 相關的檢查)：('fail', 失敗的) / ('wait', 還在跑的) / ('merge', [])。"""
    runs = [c for c in check_runs if c.get("name") != SELF_JOB]
    failed = [c for c in runs if c.get("status") == "completed" and c.get("conclusion") not in OK_CONCLUSIONS]
    if failed:
        return "fail", failed
    pending = [c for c in runs if c.get("status") != "completed"]
    if pending:
        return "wait", pending
    return "merge", []


def needs_dispatch(files, skip_patterns):
    """合併後要不要觸發 DISPATCH_WORKFLOW：比照 push 的 paths-ignore，全部檔案都符合略過清單才不觸發。"""
    if not skip_patterns:
        return True
    return any(not any(fnmatch.fnmatch(f, p) for p in skip_patterns) for f in files)


def fail_marker(sha, check_name):
    return f"<!-- auto-merge:fail:{sha}:{check_name} -->"


def has_label(pr):
    return any(l.get("name") == LABEL for l in pr.get("labels", []))


# ---------- GitHub API ----------

class GitHub:
    def __init__(self, repo, token, api_url="https://api.github.com"):
        self.repo, self.token, self.api_url = repo, token, api_url

    def call(self, method, path, body=None):
        url = path if path.startswith("http") else f"{self.api_url}/repos/{self.repo}{path}"
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data=data, method=method, headers={
            "Authorization": f"Bearer {self.token}",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        })
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read()
                return r.status, (json.loads(raw) if raw else None)
        except urllib.error.HTTPError as e:
            raw = e.read()
            try:
                return e.code, json.loads(raw)
            except ValueError:
                return e.code, {"message": raw.decode(errors="replace")}

    def get(self, path):
        status, body = self.call("GET", path)
        if status >= 300:
            raise RuntimeError(f"GET {path} → {status}：{body}")
        return body

    def get_all(self, path, key=None):
        """分頁讀完（每頁 100）。key：回應是物件時取哪個欄位（例如 check_runs）。"""
        out, page = [], 1
        sep = "&" if "?" in path else "?"
        while True:
            body = self.get(f"{path}{sep}per_page=100&page={page}")
            items = body[key] if key else body
            out.extend(items)
            if len(items) < 100:
                return out
            page += 1

    def comment(self, number, text):
        status, body = self.call("POST", f"/issues/{number}/comments", {"body": text})
        if status >= 300:
            print(f"::warning::PR #{number} 留言失敗：{status} {body}")


# ---------- 流程 ----------

def check_runs_for(gh, sha):
    return gh.get_all(f"/commits/{sha}/check-runs?filter=latest", key="check_runs")


def workflow_names(gh, sha):
    """check_suite id → 工作流程名稱，讓留言寫得出是哪個工作流程。"""
    try:
        runs = gh.get_all(f"/actions/runs?head_sha={sha}", key="workflow_runs")
    except RuntimeError:
        return {}
    return {r["check_suite_id"]: r["name"] for r in runs}


def describe(run, names):
    wf = names.get((run.get("check_suite") or {}).get("id"))
    name = f"{wf} / {run['name']}" if wf else run["name"]
    return f"「{name}」{run.get('conclusion') or run.get('status')}：{run.get('html_url') or run.get('details_url')}"


def report_failures(gh, pr, failed):
    sha = pr["head"]["sha"]
    comments = gh.get_all(f"/issues/{pr['number']}/comments")
    seen = "\n".join(c.get("body") or "" for c in comments)
    new = [c for c in failed if fail_marker(sha, c["name"]) not in seen]
    if not new:
        print(f"PR #{pr['number']}：{sha[:7]} 的失敗已經留言過")
        return
    names = workflow_names(gh, sha)
    lines = "\n".join(f"- {describe(c, names)}" for c in new)
    markers = "".join(fail_marker(sha, c["name"]) for c in new)
    gh.comment(pr["number"],
               f"⛔ 有檢查沒過，這次**不自動合併**（提交 {sha[:7]}）：\n{lines}\n\n"
               f"修好再推新提交就好，「{LABEL}」標籤留著，新提交的檢查全部通過會自動合併。{markers}")
    print(f"PR #{pr['number']}：失敗 {[c['name'] for c in new]}，已留言")


def try_merge(gh, pr, cfg):
    number, sha = pr["number"], pr["head"]["sha"]
    status, body = gh.call("PUT", f"/pulls/{number}/merge", {
        "merge_method": "squash",
        "sha": sha,  # 合併前 PR 又推了新提交 → GitHub 拒絕（409），等新提交的檢查
        "commit_title": f"{pr['title']} (#{number})",
    })
    if status >= 300:
        msg = (body or {}).get("message", "")
        if status == 409 and "Head branch was modified" in msg:
            print(f"PR #{number}：合併前又有新提交，等新提交的檢查")
            return
        now = gh.get(f"/pulls/{number}")
        if now.get("merged") or now["state"] != "open":
            print(f"PR #{number}：已經被合併或關掉了，不動")
            return
        marker = f"<!-- auto-merge:merge-error:{sha} -->"
        comments = gh.get_all(f"/issues/{number}/comments")
        if not any(marker in (c.get("body") or "") for c in comments):
            hint = "（PR 改到 .github/workflows/ 的檔案時，GitHub 不讓自動合併用的內建權杖合併，要手動合併）" \
                if "workflow" in msg.lower() else ""
            gh.comment(number, f"⚠️ 檢查都過了，但自動合併失敗（{status}：{msg}）{hint}。請手動合併。{marker}")
        print(f"::error::PR #{number} 合併失敗：{status} {body}")
        sys.exit(1)

    merged_at = datetime.datetime.now(TAIPEI).strftime("%Y-%m-%d %H:%M:%S")
    merge_sha = (body or {}).get("sha", "")
    extra = ""
    wf = cfg["dispatch_workflow"]
    if wf:
        files = [f["filename"] for f in gh.get_all(f"/pulls/{number}/files")]
        if needs_dispatch(files, cfg["dispatch_skip"]):
            st, b = gh.call("POST", f"/actions/workflows/{wf}/dispatches", {"ref": cfg["base"]})
            if st >= 300:
                extra = f"\n⚠️ 合併後要觸發 `{wf}` 失敗（{st}：{(b or {}).get('message', '')}），請手動執行。"
                print(f"::error::觸發 {wf} 失敗：{st} {b}")
            else:
                extra = f"\n已觸發 `{wf}`（{cfg['dispatch_note']}）。"
        else:
            extra = f"\n這次只改文件，不觸發 `{wf}`（跟直接推 main 一樣）。"
    gh.comment(number, f"✅ 已自動合併（台灣時間 {merged_at}，squash，提交 {merge_sha[:7]}）。"
                       f"「{LABEL}」標籤加上後，提交 {sha[:7]} 的所有檢查都通過。{extra}")
    print(f"PR #{number}：已合併 {merge_sha}")


def handle_pr(gh, number, cfg, from_pr_event):
    pr = gh.get(f"/pulls/{number}")
    if pr["state"] != "open" or pr.get("draft"):
        print(f"PR #{number}：不是開著的 PR 或是草稿，略過")
        return
    if not has_label(pr):
        print(f"PR #{number}：沒有「{LABEL}」標籤，不動")
        return
    if pr["base"]["ref"] != cfg["base"] or pr["head"]["repo"]["full_name"] != gh.repo:
        print(f"PR #{number}：不是從本 repo 合到 {cfg['base']} 的 PR，略過")
        return

    sha = pr["head"]["sha"]
    action, runs = decide(check_runs_for(gh, sha))
    if action == "merge" and not runs and from_pr_event:
        # 剛推的提交，檢查可能還沒登記上去：等一下再看一次，免得在檢查開始前就合併
        time.sleep(cfg["settle_seconds"])
        pr = gh.get(f"/pulls/{number}")
        if pr["head"]["sha"] != sha or not has_label(pr):
            print(f"PR #{number}：等待期間有新提交或標籤被拿掉，這次不動")
            return
        action, runs = decide(check_runs_for(gh, sha))

    print(f"PR #{number} {sha[:7]}：{action} {[c['name'] for c in runs]}")
    if action == "fail":
        report_failures(gh, pr, runs)
    elif action == "merge":
        try_merge(gh, pr, cfg)


def main():
    event_name = os.environ["GITHUB_EVENT_NAME"]
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as f:
        event = json.load(f)
    gh = GitHub(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_TOKEN"],
                os.environ.get("GITHUB_API_URL", "https://api.github.com"))
    cfg = {
        "base": os.environ.get("BASE_BRANCH", "main"),
        "dispatch_workflow": os.environ.get("DISPATCH_WORKFLOW", ""),
        "dispatch_note": os.environ.get("DISPATCH_NOTE", ""),
        "dispatch_skip": os.environ.get("DISPATCH_SKIP_IF_ONLY", "").split(),
        "settle_seconds": int(os.environ.get("SETTLE_SECONDS", "30")),
    }

    if event_name in ("pull_request_target", "pull_request"):
        handle_pr(gh, event["pull_request"]["number"], cfg, from_pr_event=True)
    elif event_name == "workflow_run":
        sha = event["workflow_run"]["head_sha"]
        prs = gh.get(f"/commits/{sha}/pulls")
        numbers = [p["number"] for p in prs if p["state"] == "open" and p["head"]["sha"] == sha]
        if not numbers:
            print(f"{sha[:7]} 不是任何開著的 PR 的最新提交，略過")
        for n in numbers:
            handle_pr(gh, n, cfg, from_pr_event=False)
    else:
        print(f"不處理 {event_name}")


if __name__ == "__main__":
    main()

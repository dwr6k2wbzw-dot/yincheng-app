#!/usr/bin/env python3
"""老闆核准後自動合併（2026-12-06，兩個 repo 同一份；設定由 auto-merge.yml 的環境變數帶進來）。

PR 有「老闆核准」標籤 → 看這個 PR 最新提交的檢查：
  - 應該跑的工作流程（REQUIRED_WORKFLOWS）還沒出現或還在跑 → 這次不動，等它跑完的 workflow_run 再叫醒
  - 任何一項失敗／取消／逾時 → 不合併，PR 留言寫哪一項（同一個提交、同一項只留一次）
  - 應該跑的都成功、其他檢查也都過 → squash 合併，PR 留言寫合併時間（台灣時間）
沒有標籤的 PR 一律不動。

「應該跑的工作流程」要寫清楚（審查 P1）：只看 GitHub 當下列出的檢查，剛推的提交檢查還沒登記時清單是空的，會被當成全過。
而且只算這個 PR 自己的那次執行（複審 P1）：同一個提交可能在別的 PR、別的目標分支跑過，那次成功不能算這個 PR 過了。
  pull_request 觸發的要列著這個 PR 編號、目標分支要對；push 觸發的（App 的截圖檢查）分支要是這個 PR 的來源分支。
  其他檢查也一樣：確定是替別的 PR／別的分支跑的 GitHub Actions job（用 check_suite_id 對到那次執行）不算，
  免得別的 PR 的失敗擋住這個 PR（第三輪 P2）。

用 GitHub 內建權杖合併，GitHub 不會因此觸發 push 到 main 的工作流程，
所以合併後由這裡主動 workflow_dispatch（DISPATCH_WORKFLOW），讓部署／migration 照舊。
觸發前先用合併提交查 DISPATCH_WORKFLOW 有沒有已經跑起來的執行（複審 P2：送出觸發時讀取逾時，其實可能已經觸發了），
有就不再送；沒有才送，失敗重試 3 次。還是失敗就在 PR 留言、這次執行標成失敗，在 Actions 按「Re-run jobs」會補觸發，
補觸發一樣先查下游有沒有跑起來，不只看留言（留言也可能失敗），不會漏送也不會重送。
查不到下游（結果不明）就不送，請人稍後 Re-run（第三輪 P2）；留言裡的標記只認這個工作流程自己（github-actions[bot]）留的。
同一個分支的自動合併在 auto-merge.yml 用 concurrency 排隊，不會兩個同時合併、同時觸發。
內建權杖不能合併有改到 .github/workflows/ 的 PR（GitHub 限制），合併失敗會留言，要人手動合併。

只用標準函式庫；只呼叫 GitHub API，不 checkout、不執行 PR 的程式碼。
本機測試：python3 .github/scripts/auto_merge_test.py
"""
import datetime
import fnmatch
import http.client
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
BOT = "github-actions[bot]"  # 用內建權杖合併時，PR 的 merged_by


# ---------- 判斷（純函式，auto_merge_test.py 測這幾個） ----------

def matches(name, patterns):
    return any(fnmatch.fnmatch(name, p) for p in patterns)


def required_for(specs, branch, files):
    """這個 PR 應該跑哪些工作流程（回傳 spec）。spec：{"path": 工作流程檔, "event": 觸發事件（預設 pull_request）,
    "branches": [分支樣式], "paths": [檔案樣式]}；有 branches 時分支要符合，有 paths 時要有一個改到的檔案符合
    （照各工作流程自己的 on: 條件寫）。"""
    out = []
    for s in specs:
        if s.get("branches") and not matches(branch, s["branches"]):
            continue
        if s.get("paths") and not any(matches(f, s["paths"]) for f in files):
            continue
        out.append(s)
    return out


def belongs(run, spec, pr, repo):
    """這次工作流程執行是不是替這個 PR 跑的（複審 P1）。"""
    if run.get("path") != spec["path"] or run.get("event") != spec.get("event", "pull_request"):
        return False
    if run["event"] == "push":
        return (run.get("head_branch") == pr["head"]["ref"]
                and (run.get("head_repository") or {}).get("full_name") == repo)
    return any(p.get("number") == pr["number"] and p["base"]["ref"] == pr["base"]["ref"]
               for p in run.get("pull_requests") or [])


def runs_for_pr(workflow_runs, specs, pr, repo):
    return [r for r in workflow_runs if any(belongs(r, s, pr, repo) for s in specs)]


def foreign(run, pr, repo):
    """這次執行確定是替別的 PR 或別的分支跑的（第三輪 P2）。看不出來的（workflow_dispatch 等）不算別人的。"""
    ev = run.get("event")
    if ev in ("pull_request", "pull_request_target"):
        return not any(p.get("number") == pr["number"] and p["base"]["ref"] == pr["base"]["ref"]
                       for p in run.get("pull_requests") or [])
    if ev == "push":
        return (run.get("head_branch") != pr["head"]["ref"]
                or (run.get("head_repository") or {}).get("full_name") != repo)
    return False


def checks_for_pr(check_runs, workflow_runs, pr, repo):
    """去掉別的 PR／分支的 GitHub Actions job，再每個名稱取最新一筆（所以讀 check-runs 時不能用 filter=latest：
    最新那筆可能是別人的，會把這個 PR 自己的蓋掉）。"""
    other = {r.get("check_suite_id") for r in workflow_runs if foreign(r, pr, repo)}
    latest = {}
    for c in check_runs:
        if (c.get("check_suite") or {}).get("id") in other:
            continue
        key = ((c.get("app") or {}).get("slug"), c.get("name"))
        if key not in latest or c["id"] > latest[key]["id"]:
            latest[key] = c
    return sorted(latest.values(), key=lambda c: c["id"])


def decide(check_runs, workflow_runs, required):
    """回傳 (動作, 相關項目)：('fail', 失敗的) / ('wait', 還沒好的) / ('merge', [])。
    相關項目都是 {"name", "status", "conclusion", "html_url"}。"""
    checks = [c for c in check_runs if c.get("name") != SELF_JOB]
    failed = [c for c in checks if c.get("status") == "completed" and c.get("conclusion") not in OK_CONCLUSIONS]
    pending = [c for c in checks if c.get("status") != "completed"]

    for path in required:
        runs = [r for r in workflow_runs if r.get("path") == path]
        if not runs:
            pending.append({"name": path, "status": "還沒開始", "conclusion": None, "html_url": ""})
            continue
        latest = max(runs, key=lambda r: r["id"])
        item = {"name": latest.get("name") or path, "status": latest.get("status"),
                "conclusion": latest.get("conclusion"), "html_url": latest.get("html_url", "")}
        if latest.get("status") != "completed":
            pending.append(item)
        elif latest.get("conclusion") not in OK_CONCLUSIONS:
            failed.append(item)

    if failed:
        return "fail", failed
    if pending:
        return "wait", pending
    return "merge", []


def needs_dispatch(files, skip_patterns):
    """合併後要不要觸發 DISPATCH_WORKFLOW：比照 push 的 paths-ignore，全部檔案都符合略過清單才不觸發。"""
    if not skip_patterns:
        return True
    return any(not matches(f, skip_patterns) for f in files)


def fail_marker(sha, check_name):
    return f"<!-- auto-merge:fail:{sha}:{check_name} -->"


def dispatch_marker(state, merge_sha):
    return f"<!-- auto-merge:dispatch-{state}:{merge_sha} -->"


def has_label(pr):
    return any(l.get("name") == LABEL for l in pr.get("labels", []))


def merged_by_us(pr):
    return bool(pr.get("merged")) and (pr.get("merged_by") or {}).get("login") == BOT


def eligible(pr, repo, base):
    """可以自動合併的 PR：開著、不是草稿、有標籤、從本 repo 合到 base。"""
    return (pr["state"] == "open" and not pr.get("draft") and has_label(pr)
            and pr["base"]["ref"] == base and pr["head"]["repo"] is not None
            and pr["head"]["repo"]["full_name"] == repo)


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
        except urllib.error.URLError as e:
            return 599, {"message": str(e.reason)}
        except (OSError, http.client.HTTPException) as e:  # 讀取逾時（TimeoutError）、連線中斷（複審 P2）
            return 599, {"message": f"{type(e).__name__}: {e}"}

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

def comments_text(gh, number):
    """這個工作流程自己留過的留言（找標記用；別人貼的標記不算，第三輪 P2）。"""
    return "\n".join(c.get("body") or "" for c in gh.get_all(f"/issues/{number}/comments")
                     if (c.get("user") or {}).get("login") == BOT)


def describe(item):
    url = f"：{item['html_url']}" if item.get("html_url") else ""
    return f"「{item['name']}」{item.get('conclusion') or item.get('status')}{url}"


def report_failures(gh, pr, failed):
    sha = pr["head"]["sha"]
    seen = comments_text(gh, pr["number"])
    new = [c for c in failed if fail_marker(sha, c["name"]) not in seen]
    if not new:
        print(f"PR #{pr['number']}：{sha[:7]} 的失敗已經留言過")
        return
    lines = "\n".join(f"- {describe(c)}" for c in new)
    markers = "".join(fail_marker(sha, c["name"]) for c in new)
    gh.comment(pr["number"],
               f"⛔ 有檢查沒過，這次**不自動合併**（提交 {sha[:7]}）：\n{lines}\n\n"
               f"修好再推新提交就好，「{LABEL}」標籤留著，新提交的檢查全部通過會自動合併。{markers}")
    print(f"PR #{pr['number']}：失敗 {[c['name'] for c in new]}，已留言")


def downstream_started(gh, wf, merge_sha):
    """DISPATCH_WORKFLOW 有沒有用這個合併提交跑起來的執行（不管是誰觸發的）。查不到回 None。"""
    st, b = gh.call("GET", f"/actions/workflows/{wf}/runs?head_sha={merge_sha}&per_page=1")
    if st >= 300:
        print(f"::warning::查 {wf} 的執行失敗：{st} {(b or {}).get('message', '')}")
        return None
    return (b or {}).get("total_count", 0) > 0


def dispatch(gh, cfg, merge_sha, attempts=3, waits=(10, 30), recheck=False):
    """觸發 DISPATCH_WORKFLOW，失敗重試。回傳 (成功?, 說明)。
    重送之前先查下游有沒有已經跑起來（上一次送出時逾時，其實可能成功了），有就不再送。
    recheck：第一次送之前也先查（合併結果不明、可能是別人合併的時候）。"""
    wf = cfg["dispatch_workflow"]
    done = f"已觸發 `{wf}`（{cfg['dispatch_note']}）。{dispatch_marker('done', merge_sha)}"
    last = ""
    for i in range(attempts + 1):
        if i or recheck:
            if i:
                time.sleep(waits[min(i - 1, len(waits) - 1)])
            started = downstream_started(gh, wf, merge_sha)
            if started:
                print(f"{wf} 已經用 {merge_sha[:7]} 跑起來了，不再送")
                return True, done
            if started is None:  # 查不到：上一次可能其實送成功了，不冒險重送（第三輪 P2）
                last += "；查不到下游有沒有跑起來，先不重送"
                break
        if i == attempts:
            break  # 最後一次送完只再查一次，不再送
        st, b = gh.call("POST", f"/actions/workflows/{wf}/dispatches", {"ref": cfg["base"]})
        if st < 300:
            return True, done
        last = f"{st}：{(b or {}).get('message', '')}"
        print(f"::warning::第 {i + 1} 次觸發 {wf} 失敗：{last}")
    return False, (f"⚠️ 合併後要觸發 `{wf}` 沒有成功（{last.lstrip('；')}）：{cfg['dispatch_note']}可能還沒開始。"
                   f"請到 Actions 這次「老闆核准後自動合併」按 Re-run jobs 補觸發，或手動執行 `{wf}`。"
                   f"{dispatch_marker('failed', merge_sha)}")


def retry_dispatch(gh, pr, cfg):
    """已經由這裡合併的 PR：下游還沒跑起來的話，補觸發一次（在 Actions 按 Re-run jobs 會走到這裡）。
    不只看留言標記（複審 P2：留言可能失敗），以合併提交查下游有沒有執行為準。"""
    number, merge_sha, wf = pr["number"], pr.get("merge_commit_sha") or "", cfg["dispatch_workflow"]
    if not merged_by_us(pr) or not merge_sha:
        print(f"PR #{number}：不是自動合併的（人手動合併照 push 觸發），不補")
        return
    files = [f["filename"] for f in gh.get_all(f"/pulls/{number}/files")]
    if not needs_dispatch(files, cfg["dispatch_skip"]):
        print(f"PR #{number}：只改文件，不用觸發")
        return
    if dispatch_marker("done", merge_sha) in comments_text(gh, number):
        print(f"PR #{number}：已經觸發過了")
        return
    started = downstream_started(gh, wf, merge_sha)
    if started:
        print(f"PR #{number}：{wf} 已經用 {merge_sha[:7]} 跑起來了，不用補")
        return
    if started is None:
        print(f"::error::PR #{number}：查不到 {wf} 有沒有跑起來，這次不補，稍後再 Re-run")
        sys.exit(1)
    ok, text = dispatch(gh, cfg, merge_sha)
    gh.comment(number, ("✅ 補觸發成功：" if ok else "") + text)
    if not ok:
        sys.exit(1)


def try_merge(gh, pr, cfg, files):
    number, sha = pr["number"], pr["head"]["sha"]
    # 送出合併前再讀一次（審查 P2）：標籤被拿掉、PR 關掉、改了目標分支、又推了新提交 → 不合併
    now = gh.get(f"/pulls/{number}")
    if not eligible(now, gh.repo, cfg["base"]) or now["head"]["sha"] != sha:
        print(f"PR #{number}：合併前狀態變了（標籤、狀態、分支或提交），這次不動")
        return
    status, body = gh.call("PUT", f"/pulls/{number}/merge", {
        "merge_method": "squash",
        "sha": sha,  # 剛好又推了新提交 → GitHub 拒絕（409），等新提交的檢查
        "commit_title": f"{pr['title']} (#{number})",
    })
    recheck = False
    if status >= 300:
        msg = (body or {}).get("message", "")
        if status == 409 and "Head branch was modified" in msg:
            print(f"PR #{number}：合併前又有新提交，等新提交的檢查")
            return
        now = gh.get(f"/pulls/{number}")
        if status == 599 and merged_by_us(now) and now["head"]["sha"] == sha:
            # 送出合併時逾時（結果不明），其實合併成功了 → 照樣觸發下游（dispatch 會先查下游，別人送過就不重送）。
            # GitHub 有明確回錯誤（例如 405 已經合併）就是別的工作合併的，由它觸發，這裡不動（第三輪 P2）
            print(f"PR #{number}：合併回應 {status}，但其實已經合併了")
            body = {"sha": now.get("merge_commit_sha") or ""}
            recheck = True
        elif now.get("merged") or now["state"] != "open":
            print(f"PR #{number}：已經被合併或關掉了，不動")
            return
        else:
            marker = f"<!-- auto-merge:merge-error:{sha} -->"
            if marker not in comments_text(gh, number):
                hint = "（PR 改到 .github/workflows/ 的檔案時，GitHub 不讓自動合併用的內建權杖合併，要手動合併）" \
                    if "workflow" in msg.lower() else ""
                gh.comment(number, f"⚠️ 檢查都過了，但自動合併失敗（{status}：{msg}）{hint}。請手動合併。{marker}")
            print(f"::error::PR #{number} 合併失敗：{status} {body}")
            sys.exit(1)

    merged_at = datetime.datetime.now(TAIPEI).strftime("%Y-%m-%d %H:%M:%S")
    merge_sha = (body or {}).get("sha", "")
    ok, extra = True, ""
    wf = cfg["dispatch_workflow"]
    if wf:
        if needs_dispatch(files, cfg["dispatch_skip"]):
            ok, extra = dispatch(gh, cfg, merge_sha, recheck=recheck)
        else:
            extra = f"這次只改文件，不觸發 `{wf}`（跟直接推 main 一樣）。"
    gh.comment(number, f"✅ 已自動合併（台灣時間 {merged_at}，squash，提交 {merge_sha[:7]}）。"
                       f"「{LABEL}」標籤加上後，提交 {sha[:7]} 的所有檢查都通過。\n{extra}")
    print(f"PR #{number}：已合併 {merge_sha}")
    if not ok:
        print(f"::error::PR #{number} 已合併，但觸發 {wf} 失敗")
        sys.exit(1)


def handle_pr(gh, number, cfg):
    pr = gh.get(f"/pulls/{number}")
    if pr.get("merged"):
        if has_label(pr) and cfg["dispatch_workflow"]:
            retry_dispatch(gh, pr, cfg)
        return
    if not has_label(pr):
        print(f"PR #{number}：沒有「{LABEL}」標籤，不動")
        return
    if not eligible(pr, gh.repo, cfg["base"]):
        print(f"PR #{number}：關掉了、草稿，或不是從本 repo 合到 {cfg['base']} 的 PR，略過")
        return

    sha = pr["head"]["sha"]
    files = [f["filename"] for f in gh.get_all(f"/pulls/{number}/files")]
    required = required_for(cfg["required"], pr["head"]["ref"], files)
    all_runs = gh.get_all(f"/actions/runs?head_sha={sha}", key="workflow_runs")
    check_runs = checks_for_pr(gh.get_all(f"/commits/{sha}/check-runs?filter=all", key="check_runs"),
                               all_runs, pr, gh.repo)
    workflow_runs = runs_for_pr(all_runs, required, pr, gh.repo)
    paths = [s_["path"] for s_ in required]
    action, items = decide(check_runs, workflow_runs, paths)

    print(f"PR #{number} {sha[:7]}：應跑 {paths}；{action} {[c['name'] for c in items]}")
    if action == "fail":
        report_failures(gh, pr, items)
    elif action == "merge":
        try_merge(gh, pr, cfg, files)


def main():
    event_name = os.environ["GITHUB_EVENT_NAME"]
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as f:
        event = json.load(f)
    gh = GitHub(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_TOKEN"],
                os.environ.get("GITHUB_API_URL", "https://api.github.com"))
    cfg = {
        "base": os.environ.get("BASE_BRANCH", "main"),
        "required": json.loads(os.environ.get("REQUIRED_WORKFLOWS", "[]")),
        "dispatch_workflow": os.environ.get("DISPATCH_WORKFLOW", ""),
        "dispatch_note": os.environ.get("DISPATCH_NOTE", ""),
        "dispatch_skip": os.environ.get("DISPATCH_SKIP_IF_ONLY", "").split(),
    }

    if event_name in ("pull_request_target", "pull_request"):
        handle_pr(gh, event["pull_request"]["number"], cfg)
    elif event_name == "workflow_run":
        sha = event["workflow_run"]["head_sha"]
        prs = gh.get(f"/commits/{sha}/pulls")
        # 開著的：判斷要不要合併；已合併的：只在上次觸發部署失敗時補觸發（Re-run jobs）
        numbers = [p["number"] for p in prs if p["head"]["sha"] == sha and (p["state"] == "open" or p.get("merged_at"))]
        if not numbers:
            print(f"{sha[:7]} 不是任何 PR 的最新提交，略過")
        for n in numbers:
            handle_pr(gh, n, cfg)
    else:
        print(f"不處理 {event_name}")


if __name__ == "__main__":
    main()

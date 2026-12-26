#!/usr/bin/env python3
"""列出不用再放進網站的公版預覽分支 ui/*，一行一個。live_previews.sh 用這份把這些預覽拿掉；分支本身不動。

- PR 都已經關閉（上線或不要了）的（老闆 2026-12-08）。
- 自己沒有開 PR、但跟某個 PR 是同一個提交的，照那個 PR 算：兩家店的預覽 ui/stores-…，或 PR 是從 fix/… 開的。
- 哪個 PR 都不是、超過 14 天沒更新的（老闆 2026-12-26）。剛推上去要給老闆看的不列。

起因：ui/ 分支合併後一直沒刪，每次發佈網頁都把它們的預覽（每個約 50MB）放進去：2026-12-08 長到 857MB，GitHub Pages
發佈連續逾時（上限 1GB）；加了第一條之後，沒有開 PR 的還是一直累積，2026-12-26 又有 43 個、1.9GB。
權杖：GH_TOKEN 或 GITHUB_TOKEN（workflow 要給 pull-requests: read）；沒有就不帶（公開 repo 也查得到，只是次數少）。
查不到 PR（連不上、次數用完）就什麼都不印、照舊全部留著：寧可網站大一點，也不要漏掉還要看的預覽。
測試：python3 tool/change_request/closed_ui_branches_test.py
"""
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request

KEEP_DAYS = 14


def skipped(prs: list, heads: dict, now: float) -> list:
    """prs＝GitHub 的 PR 清單；heads＝ui/ 分支 → (最新提交, 更新時間（秒）)；now＝現在（秒）"""
    by_ref: dict[str, set] = {}
    by_sha: dict[str, set] = {}
    for p in prs:
        head = p.get("head", {})
        by_ref.setdefault(head.get("ref", ""), set()).add(p.get("state", ""))
        by_sha.setdefault(head.get("sha", ""), set()).add(p.get("state", ""))
    out = {ref for ref, st in by_ref.items() if ref.startswith("ui/") and "open" not in st}
    for ref, (sha, at) in heads.items():
        if ref in by_ref:
            continue
        if sha in by_sha:
            gone = "open" not in by_sha[sha]
        else:
            gone = now - at > KEEP_DAYS * 86400
        if gone:
            out.add(ref)
    return sorted(out)


def git(*args: str, cwd: str | None = None) -> str:
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True).stdout


def ui_heads() -> dict:
    """每個 ui/ 分支的最新提交和更新時間。抓到暫時的資料夾（只抓提交、不抓檔案），不動到這個 repo 的設定"""
    url = git("remote", "get-url", "origin").strip()
    with tempfile.TemporaryDirectory() as d:
        git("init", "-q", "--bare", cwd=d)
        git("fetch", "-q", "--depth=1", "--filter=tree:0", url, "+refs/heads/ui/*:refs/heads/ui/*", cwd=d)
        rows = git("for-each-ref", "--format=%(refname:lstrip=2) %(objectname) %(committerdate:unix)", "refs/heads/ui", cwd=d)
    return {ref: (sha, int(at)) for ref, sha, at in (r.split(" ") for r in rows.splitlines())}


def repo_name() -> str:
    r = os.environ.get("GITHUB_REPOSITORY")
    if r:
        return r
    url = subprocess.run(["git", "remote", "get-url", "origin"], capture_output=True, text=True).stdout.strip()
    return url.split("github.com")[-1].lstrip(":/").removesuffix(".git").split("@")[-1]


def main() -> int:
    repo = repo_name()
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    headers = {"Accept": "application/vnd.github+json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    prs: list = []
    try:
        for page in range(1, 21):
            req = urllib.request.Request(
                f"https://api.github.com/repos/{repo}/pulls?state=all&per_page=100&page={page}", headers=headers)
            with urllib.request.urlopen(req, timeout=30) as r:
                got = json.load(r)
            prs += got
            if len(got) < 100:
                break
    except Exception as e:  # noqa: BLE001 — 查不到就照舊全部留著
        print(f"查不到 PR（{e}），預覽照舊全部留著", file=sys.stderr)
        return 0
    try:
        heads = ui_heads()
    except Exception as e:  # noqa: BLE001 — 抓不到日期就只照 PR 判斷
        print(f"抓不到分支的日期（{e}），只拿掉 PR 已經關閉的", file=sys.stderr)
        heads = {}
    print("\n".join(skipped(prs, heads, time.time())))
    return 0


if __name__ == "__main__":
    sys.exit(main())

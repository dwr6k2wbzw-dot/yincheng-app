#!/usr/bin/env python3
"""列出 PR 都已經關閉（上線或不要了）的公版預覽分支 ui/*，一行一個（老闆 2026-12-08）。

起因：ui/ 分支合併後一直沒刪，每次發佈網頁都把它們的預覽（每個約 45MB）放進去，網站長到 857MB，
GitHub Pages 發佈連續逾時（上限 1GB）。live_previews.sh 用這份把這些預覽拿掉；分支本身不動。
還沒開 PR 的 ui/ 分支（剛推上去要給老闆看的預覽）不列。
權杖：GH_TOKEN 或 GITHUB_TOKEN（workflow 要給 pull-requests: read）；沒有就不帶（公開 repo 也查得到，只是次數少）。
查不到（連不上、次數用完）就什麼都不印、照舊全部留著：寧可網站大一點，也不要漏掉還要看的預覽。
"""
import json
import os
import subprocess
import sys
import urllib.request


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
    states: dict[str, set[str]] = {}
    try:
        for page in range(1, 21):
            req = urllib.request.Request(
                f"https://api.github.com/repos/{repo}/pulls?state=all&per_page=100&page={page}", headers=headers)
            with urllib.request.urlopen(req, timeout=30) as r:
                prs = json.load(r)
            for p in prs:
                ref = p.get("head", {}).get("ref", "")
                if ref.startswith("ui/"):
                    states.setdefault(ref, set()).add(p.get("state", ""))
            if len(prs) < 100:
                break
    except Exception as e:  # noqa: BLE001 — 查不到就照舊全部留著
        print(f"查不到 PR（{e}），預覽照舊全部留著", file=sys.stderr)
        return 0
    for ref, st in sorted(states.items()):
        if "open" not in st:
            print(ref)
    return 0


if __name__ == "__main__":
    sys.exit(main())

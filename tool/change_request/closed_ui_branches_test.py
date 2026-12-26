"""closed_ui_branches.py：哪些 ui/ 分支的預覽不再放進網站（老闆 2026-12-26「清掉舊的」）。
用法：python3 tool/change_request/closed_ui_branches_test.py（不連網路）"""
import importlib.util
import pathlib
import sys

spec = importlib.util.spec_from_file_location("cub", pathlib.Path(__file__).with_name("closed_ui_branches.py"))
cub = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cub)

DAY = 86400
NOW = 1_800_000_000


def pr(ref: str, sha: str, state: str) -> dict:
    return {"head": {"ref": ref, "sha": sha}, "state": state}


def skipped(prs: list, heads: dict) -> list:
    """heads：分支 → (最新提交, 幾天前更新的)"""
    return cub.skipped(prs, {r: (s, NOW - d * DAY) for r, (s, d) in heads.items()}, NOW)


CASES = [
    ("PR 關閉了：不放", [pr("ui/a", "1", "closed")], {"ui/a": ("1", 0)}, ["ui/a"]),
    ("PR 還開著：放", [pr("ui/a", "1", "open")], {"ui/a": ("1", 0)}, []),
    ("PR 還開著，就算一個月沒更新：放", [pr("ui/a", "1", "open")], {"ui/a": ("1", 30)}, []),
    ("關過一個、又開了新的 PR：放", [pr("ui/a", "1", "closed"), pr("ui/a", "2", "open")], {"ui/a": ("2", 0)}, []),
    ("沒開 PR、剛推上去要給老闆看的：放", [], {"ui/a": ("1", 0)}, []),
    ("沒開 PR、剛好 14 天：放", [], {"ui/a": ("1", 14)}, []),
    ("沒開 PR、超過 14 天沒更新：不放", [], {"ui/a": ("1", 15)}, ["ui/a"]),
    ("兩家店的預覽（跟已經上線的 PR 同一個提交）：不放", [pr("ui/x", "1", "closed")], {"ui/x": ("1", 0), "ui/stores-x": ("1", 0)}, ["ui/stores-x", "ui/x"]),
    ("兩家店的預覽，那個 PR 還開著：放，超過 14 天也放", [pr("ui/x", "1", "open")], {"ui/x": ("1", 20), "ui/stores-x": ("1", 20)}, []),
    ("PR 是從別的名字的分支開的（fix/…），上線了：同一個提交的預覽不放", [pr("fix/x", "1", "closed")], {"ui/x": ("1", 0)}, ["ui/x"]),
    ("同一個提交關過一個 PR、又在別的分支開著：放", [pr("fix/x", "1", "closed"), pr("feat/x", "1", "open")], {"ui/x": ("1", 0)}, []),
    ("不是 ui/ 的分支不管", [pr("fix/x", "1", "closed")], {}, []),
    ("抓不到分支的日期：只照 PR 判斷（跟原本一樣）", [pr("ui/a", "1", "closed"), pr("ui/b", "2", "open")], {}, ["ui/a"]),
]

bad = [(n, want, got) for n, p, h, want in CASES if (got := skipped(p, h)) != want]
for n, want, got in bad:
    print(f"✗ {n}：預期 {want}，實際 {got}")
print(f"{len(CASES) - len(bad)}/{len(CASES)} 過")
sys.exit(1 if bad else 0)

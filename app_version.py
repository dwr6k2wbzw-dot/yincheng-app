"""App 的版本號＝這一份 App 檔案內容的指紋（老闆 2026-12-16「為什麼 App 一段時間就自己跳出更新通知，我們明明沒有做更新」）。

原本版本號是 git 提交碼：只改公版（掌櫃）、訂位頁、說明文件、測試，兩家店的 App 版本號也跟著換，
每台手機打開就自己重新載入、跳「已更新到最新版」。改成看這一份 App 真正載入的檔案（建置出來、還沒寫入版本號之前）：
內容一樣＝版本號一樣＝不換；只有這一份真的變了才換。兩家店、公版各算各的。

用法：python3 tool/app_version.py <建置資料夾>  → 印出 8 碼十六進位（tool/sw.js、patch_index.py 只認 0-9a-f）
算進去的：index.html、flutter_bootstrap.js、main.dart.js（含延後載入的 part）、manifest.json、favicon.png、
assets/、icons/、canvaskit/，加上 tool/sw.js（存在手機裡的那支程式改了也算新版）。
不算的：訂位頁 book/、條款 legal/、說明 help.json、邀請函、搜尋引擎檔案（這些不是 App 本身）。
"""
import hashlib
import pathlib
import sys

FILES = ["index.html", "flutter_bootstrap.js", "manifest.json", "favicon.png"]
DIRS = ["assets", "icons", "canvaskit"]


def app_files(root: pathlib.Path):
    out = [root / f for f in FILES]
    out += sorted(root.glob("main.dart.js*"))
    for d in DIRS:
        p = root / d
        if p.is_dir():
            out += sorted(x for x in p.rglob("*") if x.is_file())
    return out


def app_version(root: pathlib.Path, sw: pathlib.Path) -> str:
    h = hashlib.sha256()
    for f in app_files(root):
        if not f.is_file():
            if f.name in ("index.html", "flutter_bootstrap.js", "main.dart.js"):
                raise SystemExit(f"app_version: 找不到 {f}")
            continue
        h.update(f.relative_to(root).as_posix().encode() + b"\0")
        h.update(hashlib.sha256(f.read_bytes()).digest())
    h.update(b"sw.js\0" + hashlib.sha256(sw.read_bytes()).digest())
    return h.hexdigest()[:8]


if __name__ == "__main__":
    root = pathlib.Path(sys.argv[1])
    sw = pathlib.Path(__file__).with_name("sw.js")
    print(app_version(root, sw))

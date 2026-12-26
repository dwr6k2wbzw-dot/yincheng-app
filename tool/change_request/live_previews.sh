#!/usr/bin/env bash
# 列出還要留著的預覽資料夾名稱（GitHub Pages 的 preview/<名稱>/）：
#   cr/<代號> → <代號>（功能許願）；ui/<名稱> → ui-<名稱>（公版預覽，saas-preview.yml）
# 分支刪掉（上線或取消）預覽就跟著消失。要在 repo 資料夾裡執行（用 origin）。
# ui/ 分支的 PR 都已經關閉（上線或不要了）也不留（老闆 2026-12-08：分支沒刪，網站長到 857MB，發佈逾時）；
#   沒開 PR、超過 14 天沒更新的也不留（老闆 2026-12-26）。
#   查 PR 要 GH_TOKEN（closed_ui_branches.py），查不到就照舊全部留著。
set -euo pipefail
closed=$(python3 "$(dirname "$0")/closed_ui_branches.py" || true)
git ls-remote --heads origin 'cr/*' 'ui/*' | sed -E 's#.*refs/heads/##' | while read -r b; do
  if [ -n "$closed" ] && printf '%s\n' "$closed" | grep -qxF "$b"; then continue; fi
  case "$b" in
    cr/*) echo "${b#cr/}" ;;
    ui/*) echo "${b//\//-}" ;;
  esac
done

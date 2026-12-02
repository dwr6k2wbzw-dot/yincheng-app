#!/usr/bin/env bash
# 列出還要留著的預覽資料夾名稱（GitHub Pages 的 preview/<名稱>/）：
#   cr/<代號> → <代號>（功能許願）；ui/<名稱> → ui-<名稱>（公版預覽，saas-preview.yml）
# 分支刪掉（上線或取消）預覽就跟著消失。要在 repo 資料夾裡執行（用 origin）。
set -euo pipefail
git ls-remote --heads origin 'cr/*' 'ui/*' | sed -E 's#.*refs/heads/##' | while read -r b; do
  case "$b" in
    cr/*) echo "${b#cr/}" ;;
    ui/*) echo "${b//\//-}" ;;
  esac
done

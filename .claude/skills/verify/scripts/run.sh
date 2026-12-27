#!/usr/bin/env bash
# 建示範版 → 開本機網站 → 跑 verify.cjs。用法見 ../SKILL.md
#   run.sh [saas|stores|all] [verify.cjs 的參數，例如 --only 訂位,營收]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../../.." && pwd)"
which="saas"
case "${1:-}" in saas|stores|all) which="$1"; shift ;; esac
work="${VERIFY_DIR:-${TMPDIR:-/tmp}/yincheng-verify}"
mkdir -p "$work/site"

path_of() { [ "$1" = saas ] && echo demo || echo preview/ui-stores-verify; }
kinds="$which"; [ "$which" = all ] && kinds="saas stores"

if [ "${SKIP_BUILD:-}" != 1 ]; then
  command -v flutter >/dev/null || { echo "找不到 flutter。請安裝 pr-check.yml 寫的版本，並加進 PATH。" >&2; exit 2; }
  # 在暫存資料夾建置：build_demo.sh 會暫時改 pubspec.yaml，不要動到工作目錄
  mkdir -p "$work/src"
  find "$work/src" -mindepth 1 -maxdepth 1 ! -name .dart_tool ! -name build -exec rm -rf {} +
  (cd "$repo" && tar cf - --exclude=./.git --exclude=./build --exclude=./web --exclude=./.dart_tool .) | tar xf - -C "$work/src"
  cd "$work/src"
  flutter create --platforms web --project-name yincheng_ops --org tw.yincheng . >/dev/null
  rm -f test/widget_test.dart
  python3 tool/patch_index.py >/dev/null
  flutter pub get >/dev/null
  for k in $kinds; do
    p="$(path_of "$k")"
    echo "建置示範版：$k"
    rm -rf "${work:?}/site/$p"; mkdir -p "$work/site/$(dirname "$p")"
    bash tool/build_demo.sh "/$p/" "$work/site/$p" "verify$(date +%s)" > "$work/build-$k.txt" 2>&1 \
      || { tail -40 "$work/build-$k.txt"; echo "建置失敗：$k" >&2; exit 1; }
  done
fi

# 由系統挑一個空的埠，不沿用別人開著的網站
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$work/site" >/dev/null 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$port/" && break; sleep 0.2; done

rc=0
for k in $kinds; do
  p="$(path_of "$k")"
  [ -f "$work/site/$p/index.html" ] || { echo "還沒建過 $k，不能用 SKIP_BUILD=1" >&2; exit 2; }
  rm -rf "$work/shots/$k"
  echo; echo "── 驗收：$k ──"
  node "$here/verify.cjs" --base "http://127.0.0.1:$port/$p/" --out "$work/shots/$k" "$@" || rc=1
done
exit $rc

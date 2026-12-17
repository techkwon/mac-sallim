#!/bin/zsh
# 빌드한 앱을 /Applications 에 설치하고 그 자리에서 다시 실행한다.
# 소스 폴더를 옮기거나 다시 빌드해도 설치된 앱과 로그인 항목은 영향을 받지 않는다.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/bundle.sh "${1:-release}" >/dev/null
DEST="/Applications/MacSallim.app"
if pgrep -x MacSallim >/dev/null; then
    # 실행 중이면 정상 종료시켜 덮개 모드 설정을 되돌리게 한다.
    pkill -x MacSallim || true
    for i in {1..20}; do pgrep -x MacSallim >/dev/null || break; sleep 0.25; done
fi
rm -rf "$DEST"
cp -R build/MacSallim.app "$DEST"
open "$DEST"
echo "$DEST"
echo "로그인 시 자동 실행을 쓰고 있었다면 메뉴에서 한 번 껐다 켜 주세요(또는: $DEST/Contents/MacOS/MacSallim --cmd login-on)."

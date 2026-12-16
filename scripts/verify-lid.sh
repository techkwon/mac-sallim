#!/bin/zsh
# 덮개 모드(기능 2)를 실제로 켰다 끄며 pmset 값이 바뀌고 되돌아오는지 확인한다.
# 먼저 도우미가 설치돼 있어야 한다: sudo sh scripts/lid-helper.sh install
cd "$(dirname "$0")/.."
APP="build/MacSallim.app"
B="$APP/Contents/MacOS/MacSallim"
value() { pmset -g | awk '$1=="SleepDisabled"{print $2}'; }
wait_for() {  # wait_for <기대값> <초>
    for i in $(seq 1 $(( $2 * 2 ))); do [[ "$(value)" == "$1" ]] && return 0; sleep 0.5; done
    return 1
}
fail() { echo "✗ $1"; exit 1; }

[[ -e /private/etc/sudoers.d/macsallim-lid || -e /private/etc/sudoers.d/bamsaem-lid ]] || fail "도우미가 없습니다. 먼저: sudo sh scripts/lid-helper.sh install"
pgrep -x MacSallim >/dev/null || { open "$APP"; sleep 2; }
[[ "$(value)" == 0 ]] || fail "시작 전 SleepDisabled 가 0 이 아닙니다($(value))"
echo "✓ 시작: SleepDisabled 0"

"$B" --cmd lid-on
echo "  (경고 창이 뜨면 ‘켜기’를 눌러 주세요. ‘전원 어댑터 연결 중에만’을 켰다면 어댑터를 꽂아 주세요)"
wait_for 1 60 || fail "켰는데 SleepDisabled 가 1 이 되지 않았습니다"
echo "✓ 덮개 모드 켬: SleepDisabled 1"
sleep 0.5; pgrep -x MacSallimGuard >/dev/null && echo "✓ 감시 프로그램 실행 중" || fail "감시 프로그램이 없습니다"

"$B" --cmd lid-off
wait_for 0 5 || fail "껐는데 SleepDisabled 가 0 으로 돌아오지 않았습니다"
echo "✓ 덮개 모드 끔: SleepDisabled 0"

"$B" --cmd lid-on; wait_for 1 60 || fail "다시 켜지지 않았습니다"
kill "$(pgrep -x MacSallim)"; wait_for 0 5 || fail "정상 종료 뒤 복구되지 않았습니다"
echo "✓ 앱 종료(TERM) 뒤 복구: SleepDisabled 0"

open "$APP"; sleep 2
"$B" --cmd lid-on; wait_for 1 60 || fail "다시 켜지지 않았습니다"
kill -9 "$(pgrep -x MacSallim)"; wait_for 0 5 || fail "강제 종료 뒤 복구되지 않았습니다"
echo "✓ 앱 강제 종료(kill -9) 뒤 감시 프로그램이 복구: SleepDisabled 0"

open "$APP"
echo "모두 통과"

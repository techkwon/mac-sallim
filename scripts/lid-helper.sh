#!/bin/sh
# 맥살림 — 덮개 모드 도우미 설치/제거 (root 로 실행해야 한다)
#
#   sudo sh lid-helper.sh install      # 한 번만
#   sudo sh lid-helper.sh uninstall    # 원래대로
#
# install 이 하는 일은 두 가지뿐이다.
#  1) /private/etc/sudoers.d/macsallim-lid
#     이 사용자가 "pmset -a disablesleep 0/1" 과 "pmset -a lowpowermode 0/1" 네 명령만 비밀번호 없이 실행하게 허용
#  2) /Library/LaunchDaemons/com.techkwon.macsallim.resetsleep.plist
#     맥을 켤 때마다 disablesleep 을 0 으로 되돌림(앱이 복구하지 못한 경우의 마지막 안전망)
set -eu

SUDOERS=/private/etc/sudoers.d/macsallim-lid
DAEMON=/Library/LaunchDaemons/com.techkwon.macsallim.resetsleep.plist
# 앱 이름이 '밤샘(Bamsaem)'이던 때 설치한 파일. 내용이 같으므로 새로 설치하거나 제거할 때 함께 정리한다.
OLD_SUDOERS=/private/etc/sudoers.d/bamsaem-lid
OLD_DAEMON=/Library/LaunchDaemons/com.techkwon.bamsaem.resetsleep.plist

cmd=${1:-}
uid=${2:-${SUDO_UID:-}}

if [ "$(id -u)" != 0 ]; then
    echo "관리자 권한이 필요합니다: sudo sh $0 $cmd" >&2
    exit 1
fi

case "$cmd" in
install)
    case "$uid" in
        ''|*[!0-9]*) echo "사용자 번호(uid)를 알 수 없습니다" >&2; exit 2 ;;
    esac
    if [ "$uid" = 0 ]; then echo "root 계정에는 설치하지 않습니다" >&2; exit 2; fi

    tmp=$(/usr/bin/mktemp /private/tmp/macsallim-sudoers.XXXXXX)
    {
        echo "# 맥살림(MacSallim): 잠자기 차단 켜기/끄기, 저전력 모드 켜기/끄기 네 명령만 허용"
        echo "#$uid ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a lowpowermode 0, /usr/bin/pmset -a lowpowermode 1"
    } > "$tmp"
    # 문법이 틀린 sudoers 파일은 sudo 전체를 망가뜨리므로 반드시 검사 후 설치한다.
    /usr/sbin/visudo -cf "$tmp" >/dev/null
    /bin/mkdir -p /private/etc/sudoers.d
    /usr/bin/install -m 0440 -o root -g wheel "$tmp" "$SUDOERS"
    /bin/rm -f "$tmp"

    tmp=$(/usr/bin/mktemp /private/tmp/macsallim-daemon.XXXXXX)
    /bin/cat > "$tmp" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>com.techkwon.macsallim.resetsleep</string>
    <key>ProgramArguments</key>
    <array>
        <string>/usr/bin/pmset</string>
        <string>-a</string>
        <string>disablesleep</string>
        <string>0</string>
    </array>
    <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
    /usr/bin/install -m 0644 -o root -g wheel "$tmp" "$DAEMON"
    /bin/rm -f "$tmp"
    /bin/rm -f "$OLD_SUDOERS" "$OLD_DAEMON"
    echo "installed"
    ;;
uninstall)
    /usr/bin/pmset -a disablesleep 0 || true
    /bin/rm -f "$SUDOERS" "$DAEMON" "$OLD_SUDOERS" "$OLD_DAEMON"
    echo "uninstalled"
    ;;
*)
    echo "usage: sudo sh $0 install|uninstall" >&2
    exit 2
    ;;
esac

#!/bin/sh
# 맥살림 서명용 자체 서명 인증서를 로그인 키체인에 만든다(한 번만).
# 이 인증서는 이 맥에서 맥살림을 서명하는 데만 쓰이고, 다른 맥에서는 신뢰되지 않는다.
# 지우려면: 키체인 접근 앱 > 로그인 > "MacSallim Local Signing" 인증서와 개인 키 삭제
set -eu
NAME="MacSallim Local Signing"
if security find-identity -p codesigning | grep -q "\"$NAME\""; then
    echo "이미 있습니다: $NAME"
    exit 0
fi
DIR=$(/usr/bin/mktemp -d /private/tmp/macsallim-cert.XXXXXX)
cat > "$DIR/c.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$DIR/c.cnf" \
    -keyout "$DIR/k.pem" -out "$DIR/c.pem" 2>/dev/null
PASS=$(/usr/bin/openssl rand -hex 12)
/usr/bin/openssl pkcs12 -export -inkey "$DIR/k.pem" -in "$DIR/c.pem" -out "$DIR/id.p12" \
    -passout "pass:$PASS" -name "$NAME"
security import "$DIR/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign
# 개인 키가 든 임시 파일은 바로 지운다
/bin/rm -f "$DIR/k.pem" "$DIR/id.p12" "$DIR/c.pem" "$DIR/c.cnf"
/bin/rmdir "$DIR"
echo "만들었습니다: $NAME"

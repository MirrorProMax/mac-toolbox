#!/usr/bin/env bash
#
# 生成并导入一个固定的本地自签名代码签名证书，用于让 macOS TCC 权限
# （辅助功能 / 输入监控等）在每次重新构建 App 后依然有效。
#
# 背景：ad-hoc 签名（codesign -s -）的 designated requirement 是 cdhash，
# 每次编译二进制变化 → 哈希变化 → 系统认为换了应用 → 已授予的权限失效，
# 于是反复弹出授权框。用固定证书签名后 DR 变成「bundle id + 证书指纹」，
# 跨构建恒定，授权一次后不再失效。
#
# 注意：
#   - 这是本地开发用途，不能消除 Gatekeeper「未验证开发者」警告；
#     正式发布仍需 Apple Developer ID 证书 + 公证。
#   - 私钥只存进本机 login 钥匙串，不写入仓库。请自行备份钥匙串。
#   - 已存在同名证书时脚本会跳过，不会重复生成。
#
set -eo pipefail

CERT_NAME="${MACTOOLBOX_SIGN_NAME:-MacToolbox Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
P12_PASSWORD="${MACTOOLBOX_SIGN_PASSWORD:-mactoolbox-local}"

if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$CERT_NAME"; then
  echo "==> 已存在证书「$CERT_NAME」，无需重复生成。"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 钥匙串里已有同名证书但只是「不受信」时，补信任即可。
# 直接重新生成会造成两个同名证书，codesign 按名字选身份时报 ambiguous 并回退 ad-hoc。
if security find-certificate -a -c "$CERT_NAME" -p "$KEYCHAIN" 2>/dev/null \
    | awk '/-----BEGIN CERTIFICATE-----/{n++} n==1{print} /-----END CERTIFICATE-----/ && n==1{exit}' \
    > "$TMP/existing.cer" && [ -s "$TMP/existing.cer" ]; then
  security add-trusted-cert -r trustRoot -k "$KEYCHAIN" "$TMP/existing.cer"
  if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$CERT_NAME"; then
    echo "==> 已为现有证书补上信任，无需重新生成。重新运行 ./build.sh 即可。"
    exit 0
  fi
fi

echo "==> 生成自签名代码签名证书「$CERT_NAME」"
openssl req -x509 -newkey rsa:2048 -days 3650 -nodes \
  -keyout "$TMP/dev.key" -out "$TMP/dev.crt" \
  -subj "/CN=$CERT_NAME" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=codeSigning"

openssl pkcs12 -export -in "$TMP/dev.crt" -inkey "$TMP/dev.key" \
  -out "$TMP/dev.p12" -passout "pass:$P12_PASSWORD"

security import "$TMP/dev.p12" -k "$KEYCHAIN" \
  -P "$P12_PASSWORD" -T /usr/bin/codesign

# 自签名证书必须设为受信任根，find-identity 才会将其列为可用签名身份。
security find-certificate -a -c "$CERT_NAME" -p "$KEYCHAIN" > "$TMP/dev.cer"
security add-trusted-cert -r trustRoot -k "$KEYCHAIN" "$TMP/dev.cer"

echo "==> 已导入钥匙串并设为受信任根。重新运行 ./build.sh 即可用固定证书签名。"
echo "==> 若之前用 ad-hoc 签名授权过，需重置一次旧授权："
echo "    tccutil reset Accessibility com.example.mactoolbox.app"
echo "    然后重新打开 App 并授权一次，之后不再反复提示。"

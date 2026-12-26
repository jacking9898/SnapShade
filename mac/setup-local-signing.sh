#!/bin/bash
# Opt in to a reusable, local-only signing identity. No changes to trust settings.
set -euo pipefail
set +x
cd "$(dirname "$0")/.."
umask 077
keychain="$HOME/Library/Keychains/login.keychain-db"
name="SnapShade Local Code Signing"
pin=.mac-signing-identity
[[ -f "$keychain" && ! -L "$pin" ]] || { echo "请检查登录钥匙串及本地签名配置路径。" >&2; exit 1; }

certificateCount() {
    /usr/bin/security find-certificate -a -c "$name" -p "$keychain" |
        /usr/bin/awk '/^-----BEGIN CERTIFICATE-----$/ { n++ } END { print n+0 }'
}

count=$(certificateCount)
mkdir -p build
probe=$(mktemp -d "$PWD/build/signing.XXXXXX")
trap 'rm -rf "$probe"' EXIT
if [[ "$count" == 0 ]]; then
    if [[ -e "$pin" ]]; then
        echo "已固定的签名证书不可用。为避免更换身份，未创建新证书。" >&2
        exit 1
    fi
    # security import requires a seekable file. Only the encrypted PKCS#12
    # container reaches disk. Keep its random passphrase out of process arguments.
    secret=$(/usr/bin/openssl rand -hex 32)
    /usr/bin/openssl req -new -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 \
        -keyout /dev/stdout -out /dev/stdout -config /dev/stdin <<EOF |
[req]
prompt = no
distinguished_name = subject
x509_extensions = code_signing
[subject]
CN = $name
[code_signing]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
        /usr/bin/openssl pkcs12 -export -name "$name" -passout fd:3 3<<< "$secret" -out "$probe/local.p12"
    # Limit the new key's trusted application list to codesign. Never change
    # trust policy, existing keys, or the user's keychain search list.
    (cd "$probe" && printf 'import local.p12 -k "%s" -f pkcs12 -x -P %s -T /usr/bin/codesign\n' "$keychain" "$secret" |
        /usr/bin/security -i >/dev/null)
    unset secret
    rm -f "$probe/local.p12"
    count=$(certificateCount)
fi
if [[ "$count" != 1 ]]; then
    echo "无法唯一定位 SnapShade 本地签名证书，未修改构建配置。" >&2
    exit 1
fi
identity=$(/usr/bin/security find-certificate -c "$name" -p "$keychain" |
    /usr/bin/openssl x509 -noout -sha1 -fingerprint | /usr/bin/awk -F= '{gsub(/:/,"",$2);print $2}')
[[ "$identity" =~ ^[A-F0-9]{40}$ ]] || { echo "无效的签名证书指纹。" >&2; exit 1; }
if [[ -f "$pin" && "$(< "$pin")" != "$identity" ]]; then
    echo "本机证书与原签名不符，未更换。" >&2
    exit 1
fi
# Check signing access before enabling it for the application.
printf 'int main(void) { return 0; }\n' | TMPDIR="$probe" /usr/bin/clang -x c - -o "$probe/check"
/usr/bin/codesign --force --sign "$identity" -i dev.snapshade.signing-check "$probe/check"
/usr/bin/codesign --verify --strict "$probe/check"
if [[ ! -e "$pin" ]]; then
    (set -C; printf '%s\n' "$identity" > "$pin")
fi
echo "SnapShade 本机签名已就绪。"

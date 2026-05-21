#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CERT_NAME="${CERT_NAME:-SaySo Local Code Signing}"
WORK_DIR="$ROOT_DIR/build/signing"
KEYCHAIN="${KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"
OPENSSL_CONFIG="$WORK_DIR/codesign.cnf"
PRIVATE_KEY="$WORK_DIR/codesign.key"
CERTIFICATE="$WORK_DIR/codesign.crt"
P12_FILE="$WORK_DIR/codesign.p12"
PASSWORD_FILE="$WORK_DIR/p12-password.txt"

mkdir -p "$WORK_DIR"
chmod 700 "$WORK_DIR"
rm -f "$PRIVATE_KEY" "$CERTIFICATE" "$P12_FILE" "$PASSWORD_FILE"

if security find-certificate -c "$CERT_NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "Signing certificate already exists: $CERT_NAME"
  security find-identity -v -p codesigning "$KEYCHAIN" || true
  exit 0
fi

cat > "$OPENSSL_CONFIG" <<CONFIG
[ req ]
default_bits = 2048
prompt = no
default_md = sha256
distinguished_name = dn
x509_extensions = codesign_ext

[ dn ]
CN = $CERT_NAME

[ codesign_ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
CONFIG

openssl req \
  -new \
  -newkey rsa:2048 \
  -nodes \
  -x509 \
  -days 3650 \
  -keyout "$PRIVATE_KEY" \
  -out "$CERTIFICATE" \
  -config "$OPENSSL_CONFIG"

P12_PASSWORD="$(openssl rand -hex 24)"
printf '%s' "$P12_PASSWORD" > "$PASSWORD_FILE"
chmod 600 "$PRIVATE_KEY" "$PASSWORD_FILE"

openssl pkcs12 \
  -legacy \
  -export \
  -inkey "$PRIVATE_KEY" \
  -in "$CERTIFICATE" \
  -name "$CERT_NAME" \
  -out "$P12_FILE" \
  -passout "pass:$P12_PASSWORD"

security import "$P12_FILE" \
  -k "$KEYCHAIN" \
  -P "$P12_PASSWORD" \
  -T /usr/bin/codesign \
  -T /usr/bin/security

security add-trusted-cert \
  -d \
  -r trustRoot \
  -p codeSign \
  -k "$KEYCHAIN" \
  "$CERTIFICATE" || true

echo "Created signing identity: $CERT_NAME"
security find-identity -v -p codesigning "$KEYCHAIN" || true

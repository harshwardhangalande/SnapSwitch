#!/usr/bin/env zsh
set -euo pipefail

# Creates and trusts a persistent local self-signed Code Signing certificate ("SnapSwitch Dev")
# in your login keychain so macOS Accessibility & Screen Recording permissions survive rebuilds.

CERT_NAME="${1:-SnapSwitch Dev}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -Fq "\"$CERT_NAME\""; then
  echo "Certificate \"$CERT_NAME\" already exists and is valid for code signing."
  exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/openssl.cnf" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
x509_extensions    = v3_codesign
prompt             = no

[ req_distinguished_name ]
CN = $CERT_NAME

[ v3_codesign ]
basicConstraints = critical, CA:false
keyUsage         = critical, digitalSignature
extendedKeyUsage = codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
  -days 3650 \
  -config "$TMP_DIR/openssl.cnf" \
  -keyout "$TMP_DIR/dev.key" \
  -out "$TMP_DIR/dev.crt" 2>/dev/null

PASS="snapswitch-local-temp"
openssl pkcs12 -export \
  -inkey "$TMP_DIR/dev.key" \
  -in "$TMP_DIR/dev.crt" \
  -out "$TMP_DIR/dev.p12" \
  -passout "pass:$PASS"

echo "Importing \"$CERT_NAME\" into $KEYCHAIN..."
security import "$TMP_DIR/dev.p12" \
  -k "$KEYCHAIN" \
  -P "$PASS" \
  -T /usr/bin/codesign

echo "Trusting \"$CERT_NAME\" for code signing (macOS may prompt for Touch ID or password once)..."
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP_DIR/dev.crt"

echo "Resetting stale ad-hoc TCC entries for com.snapswitch.app..."
tccutil reset Accessibility com.snapswitch.app 2>/dev/null || true
tccutil reset ScreenCapture com.snapswitch.app 2>/dev/null || true

echo "Done! Valid code-signing identities:"
security find-identity -v -p codesigning

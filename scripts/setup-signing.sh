#!/usr/bin/env bash
# One-time setup: creates a local, self-signed code-signing certificate so every
# Velo build has the same identity. macOS ties Screen Recording / Camera / Mic
# permissions to that identity, so with this you grant them once and they stick
# across rebuilds.
#
# The certificate is private to this Mac (stored in your login keychain) and is
# only used to sign Velo. Remove it any time in Keychain Access ("Velo Local Signing").
set -euo pipefail

NAME="Velo Local Signing"
BUNDLE_ID="app.velo.Velo"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "✓ '$NAME' certificate already exists."
else
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT

  cat > "$WORK/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$WORK/openssl.cnf" -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/velo.p12" -passout pass:velo 2>/dev/null

  # -T lets codesign use the key without a keychain prompt on every build.
  security import "$WORK/velo.p12" -k "$KEYCHAIN" -P velo -T /usr/bin/codesign >/dev/null
  echo "✓ Created '$NAME' certificate in your login keychain."
fi

# Permissions granted to earlier (ad-hoc signed) builds point at identities that
# no longer exist and make macOS keep asking. Clear only Velo's stale entries.
for service in ScreenCapture Camera Microphone; do
  tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1 || true
done
echo "✓ Cleared Velo's old permission entries (other apps are untouched)."

echo
echo "Next: scripts/build-app.sh --install && open /Applications/Velo.app"
echo "Grant permissions once. They'll persist across future builds."

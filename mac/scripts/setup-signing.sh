#!/bin/zsh
# Creates a self-signed code-signing identity for local builds, so macOS remembers Earshot's microphone and
# system-audio permissions across rebuilds. (With ad-hoc signing every build is a "new" app to macOS.)
#
# The identity lives in its own keychain, not the login keychain, so signing never prompts for a password.
# Safe to run again: it does nothing if the identity already exists.
set -euo pipefail

IDENTITY="Earshot Local Signing"
KEYCHAIN="$HOME/Library/Keychains/earshot-signing.keychain-db"
SECRETS="$HOME/Library/Application Support/Earshot/signing"
PASSWORD_FILE="$SECRETS/keychain-password"

# codesign only finds identities in keychains on the user's search list; add ours, keeping the others.
add_to_search_list() {
    local current=("${(@f)$(security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//')}")
    if (( ! ${current[(Ie)$KEYCHAIN]} )); then
        security list-keychains -d user -s "${current[@]}" "$KEYCHAIN"
    fi
}

if [[ -f "$KEYCHAIN" && -f "$PASSWORD_FILE" ]] && security find-identity -p codesigning "$KEYCHAIN" | grep -q "$IDENTITY"; then
    add_to_search_list
    echo "Signing identity \"$IDENTITY\" already set up."
    exit 0
fi

mkdir -p "$SECRETS"
chmod 700 "$SECRETS"
if [[ ! -f "$PASSWORD_FILE" ]]; then
    # Only protects this one local keychain; it is not a secret worth more than the keychain itself.
    /usr/bin/openssl rand -hex 24 > "$PASSWORD_FILE"
    chmod 600 "$PASSWORD_FILE"
fi
PASSWORD=$(cat "$PASSWORD_FILE")

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# A long-lived self-signed certificate that may only be used for code signing.
/usr/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -subj "/CN=$IDENTITY" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$IDENTITY" -passout pass:earshot -out "$WORK/identity.p12"

[[ -f "$KEYCHAIN" ]] && security delete-keychain "$KEYCHAIN"
security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"            # never auto-lock
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P earshot -T /usr/bin/codesign >/dev/null
# Let codesign use the key without a confirmation dialog.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null
add_to_search_list

echo "Created signing identity \"$IDENTITY\" in $KEYCHAIN."
echo "The next build is a new signature to macOS, so it asks for permissions once more; after that they stick."

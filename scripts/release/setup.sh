#!/usr/bin/env bash
# Gives the Release workflow what it signs and notarizes with. The owner of the repository runs this once, on the
# Mac that has the Developer ID certificate, and again when the certificate or the key is replaced. Apple issues the
# certificate for one year. The key does not expire.
#
#   scripts/release/setup.sh
#
# It creates the environment "release", which only workflows on main can use, and stores these secrets there:
#
#   DEVELOPER_ID_CERTIFICATE, DEVELOPER_ID_PASSWORD   the Developer ID Application certificate with its key
#   NOTARY_KEY, NOTARY_KEY_ID, NOTARY_ISSUER_ID       an App Store Connect API key
#
# Each value goes from the keychain or its file to GitHub without being shown or written elsewhere.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

readonly REPOSITORY=yuzeguitarist/Orbit TEAM=9A3Z3BZGG8

fail() {
  echo "error: $*" >&2
  exit 1
}

confirm() {
  local answer
  read -r -p "$1 [y/N] " answer
  [[ "$answer" == [yY]* ]]
}

# Stores standard input as a secret.
store() {
  gh secret set "$1" --repo "$REPOSITORY" --env release
}

# What may use the environment, one kind and name per line.
allowed_refs() {
  gh api "$1" --jq '.branch_policies[] | "\(.type) \(.name)"'
}

create_environment() {
  gh api --method PUT "repos/$REPOSITORY/environments/release" --input - >/dev/null \
    <<<'{"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}'
  local policies="repos/$REPOSITORY/environments/release/deployment-branch-policies" allowed
  allowed="$(allowed_refs "$policies")"
  if [[ -z "$allowed" ]]; then
    gh api --method POST "$policies" -f name=main -f type=branch >/dev/null
    allowed="$(allowed_refs "$policies")"
  fi
  [[ "$allowed" == "branch main" ]] || fail "only the branch main may use the environment release, but its settings allow: $allowed"
}

store_certificate() {
  local identity password certificate
  identity="$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application: .* ($TEAM)\)\".*/\1/p" | sort -u)"
  [[ -n "$identity" && "$identity" != *$'\n'* ]] || fail "this Mac needs exactly one Developer ID Application certificate of team $TEAM"
  echo "macOS now asks for your login password to export the key of this certificate: $identity"
  password="$(openssl rand -hex 24)"
  certificate="$(swift scripts/release/identity.swift "$identity" <<<"$password")"
  printf '%s' "$certificate" | store DEVELOPER_ID_CERTIFICATE
  printf '%s' "$password" | store DEVELOPER_ID_PASSWORD
}

store_notary_key() {
  local file key_id issuer
  echo "Create a team key with the role Developer at https://appstoreconnect.apple.com/access/integrations/api"
  echo "and download it, or use the file of a key that you already have. Apple offers the download once."
  read -r -e -p "The downloaded file, AuthKey_….p8: " file
  file="${file/#\~/$HOME}"
  [[ -f "$file" ]] || fail "no such file: $file"
  key_id="$(basename "$file" .p8)"
  key_id="${key_id#AuthKey_}"
  read -r -p "The Issuer ID, shown above the list of keys: " issuer
  xcrun notarytool history --key "$file" --key-id "$key_id" --issuer "$issuer" >/dev/null || fail "Apple does not accept this key"
  store NOTARY_KEY <"$file"
  printf '%s' "$key_id" | store NOTARY_KEY_ID
  printf '%s' "$issuer" | store NOTARY_ISSUER_ID
  echo "GitHub has the key. Move $file to a safe place or delete it."
}

[[ -t 0 && -t 1 ]] || fail "setup.sh asks questions; run it in a terminal"
[[ "$(gh api "repos/$REPOSITORY" --jq .permissions.admin)" == true ]] || fail "gh is not signed in as an owner of $REPOSITORY"

confirm "Create the environment release in $REPOSITORY?" || exit 1
create_environment
if confirm "Store the Developer ID certificate of this Mac?"; then store_certificate; fi
if confirm "Store an App Store Connect API key for notarization?"; then store_notary_key; fi

echo
gh secret list --repo "$REPOSITORY" --env release
echo "Now run the Release workflow. With Publish switched off it only builds the disk image."

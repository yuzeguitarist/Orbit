#!/usr/bin/env bash
# Builds Orbit.dmg, the file that is published as a release. The Release workflow runs these steps in this order:
#
#   build      archives the universal Release app
#   sign       signs the app with the Developer ID certificate
#   image      puts the app into a signed disk image
#   notarize   has Apple notarize the image, and staples the ticket to it
#   verify     checks the image the way a Mac that downloads it and Orbit's updater do
#
# Results, in build/release/ (ignored by Git): Orbit.dmg and Orbit.dSYM.zip.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

WORK="$(cd "${RUNNER_TEMP:-${TMPDIR:-/tmp}}" && pwd -P)/orbit-release"
readonly OUT="$PWD/build/release" WORK
readonly APP="$WORK/Orbit.app" DMG="$OUT/Orbit.dmg" TEAM=9A3Z3BZGG8
# The same demands as UpdateInstaller in Orbit/Services/UpdateService.swift.
readonly DEVELOPER="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"

fail() {
  echo "error: $*" >&2
  exit 1
}

sign_with_developer_id() {
  local identity
  identity="$(security find-identity -v -p codesigning | sed -n "s/.*\"\(Developer ID Application: .* ($TEAM)\)\".*/\1/p" | head -1)"
  [[ -n "$identity" ]] || fail "no Developer ID Application certificate of team $TEAM in the keychain"
  codesign --force --timestamp --sign "$identity" "$@"
}

build() {
  rm -rf "$OUT" "$WORK"
  mkdir -p "$OUT" "$WORK"
  # Ad hoc, so that Xcode needs no certificate and still writes the entitlements the project asks for.
  xcodebuild archive -quiet \
    -project Orbit.xcodeproj -scheme Orbit -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$WORK/DerivedData" -archivePath "$WORK/Orbit.xcarchive" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
  ditto "$WORK/Orbit.xcarchive/Products/Applications/Orbit.app" "$APP"
  ditto -c -k --keepParent "$WORK/Orbit.xcarchive/dSYMs/Orbit.app.dSYM" "$OUT/Orbit.dSYM.zip"
  codesign -d --entitlements "$WORK/Orbit.entitlements" --xml "$APP" 2>/dev/null
  if grep -q get-task-allow "$WORK/Orbit.entitlements"; then
    fail "the Release app allows debuggers to attach"
  fi
}

sign() {
  sign_with_developer_id --options runtime --entitlements "$WORK/Orbit.entitlements" "$APP"
}

image() {
  python3 -m venv --clear "$WORK/venv"
  "$WORK/venv/bin/pip" install --quiet --disable-pip-version-check --require-hashes --only-binary :all: \
    --requirement scripts/release/requirements.txt
  "$WORK/venv/bin/dmgbuild" --settings scripts/release/dmg.py \
    -D app="$APP" -D folder="$PWD/scripts/release" "Orbit Installer" "$DMG"
  sign_with_developer_id "$DMG"
}

notarize() {
  local key=(--key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID") result id status
  result="$(xcrun notarytool submit "$DMG" --wait --timeout 2h --output-format json "${key[@]}")"
  id="$(plutil -extract id raw - <<<"$result")"
  status="$(plutil -extract status raw - <<<"$result")"
  if [[ "$status" != Accepted ]]; then
    xcrun notarytool log "$id" "${key[@]}" >&2 || true
    fail "notarization $id: $status"
  fi
  xcrun stapler staple "$DMG"
}

verify() {
  local mount="$WORK/image" app="$WORK/image/Orbit.app" version
  version="$(scripts/release/version.sh)"
  mkdir -p "$mount"
  hdiutil attach "$DMG" -nobrowse -readonly -noautoopen -mountpoint "$mount" >/dev/null
  # shellcheck disable=SC2064 # the mount point is the one of now
  trap "hdiutil detach '$mount' -force >/dev/null" EXIT
  codesign --verify --strict --test-requirement "=$DEVELOPER" "$DMG"
  codesign --verify --deep --strict --all-architectures \
    --test-requirement "=identifier \"com.yuzeguitar.Orbit\" and $DEVELOPER" "$app"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "$version" ]] ||
    fail "the app in the image is not version $version"
  [[ "$(lipo -archs "$app/Contents/MacOS/Orbit")" == "x86_64 arm64" ]] || fail "Orbit is not universal"
  [[ -s "$app/Contents/Resources/default.metallib" ]] || fail "the app has no Metal library"
  [[ "$(readlink "$mount/Applications")" == /Applications ]] || fail "the image has no Applications link"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
  spctl --assess --type execute --verbose "$app"
  echo "Orbit $version: $(shasum -a 256 "$DMG")"
}

for step in "$@"; do
  case "$step" in
    build | sign | image | notarize | verify) "$step" ;;
    *) fail "unknown step: $step" ;;
  esac
done

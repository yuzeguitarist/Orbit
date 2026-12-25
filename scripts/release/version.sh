#!/usr/bin/env bash
# Prints the version of the app: MARKETING_VERSION of the Orbit target.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

versions="$(grep -B1 'PRODUCT_BUNDLE_IDENTIFIER = com.yuzeguitar.Orbit;' Orbit.xcodeproj/project.pbxproj |
  sed -n 's/^.*MARKETING_VERSION = \([0-9.]*\);$/\1/p' | sort -u)"
if [[ -z "$versions" || "$versions" == *$'\n'* ]]; then
  echo "error: Orbit's configurations need one MARKETING_VERSION, found: ${versions:-none}" >&2
  exit 1
fi
echo "$versions"

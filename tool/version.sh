#!/usr/bin/env bash
# The version from pubspec.yaml ("1.0.0", changed by hand for a release) and
# the build number made from it: 40000000 + major*10000 + minor*100 + patch,
# as android.yml and ios.yml make them. Prints VERSION= and BUILD=.
set -euo pipefail
VERSION=$(sed -n 's/^version: *\([0-9]\{1,2\}\.[0-9]\{1,2\}\.[0-9]\{1,2\}\).*/\1/p' pubspec.yaml)
[ -n "$VERSION" ] || { echo "pubspec.yaml: version must look like 1.0.0" >&2; exit 1; }
IFS=. read -r MAJOR MINOR PATCH <<< "$VERSION"
echo "VERSION=$VERSION"
echo "BUILD=$(( 40000000 + 10#$MAJOR * 10000 + 10#$MINOR * 100 + 10#$PATCH ))"

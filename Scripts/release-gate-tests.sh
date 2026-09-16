#!/bin/sh
set -eu

if [ "${FLICLIP_SKIP_RELEASE_GATE_TESTS:-0}" = "1" ]; then
  echo "Skipping FliClip release gate tests because FLICLIP_SKIP_RELEASE_GATE_TESTS=1."
  exit 0
fi

PROJECT_ROOT="${PROJECT_DIR:-}"
if [ -z "$PROJECT_ROOT" ]; then
  PROJECT_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
fi

DESTINATION="${FLICLIP_TEST_DESTINATION:-platform=iOS Simulator,name=iPhone 17,OS=latest}"

cd "$PROJECT_ROOT"
xcodebuild \
  -project FliClip.xcodeproj \
  -scheme FliClip \
  -destination "$DESTINATION" \
  -parallel-testing-enabled NO \
  -testLanguage ja \
  -testRegion JP \
  test

xcodebuild \
  -project FliClip.xcodeproj \
  -scheme FliClip \
  -destination "$DESTINATION" \
  -parallel-testing-enabled NO \
  -testLanguage en \
  -testRegion US \
  test-without-building

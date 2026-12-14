#!/usr/bin/env bash
# Builds the installable APKs. Needs JDK 17+ and the Android SDK (ANDROID_HOME or local.properties sdk.dir).
#   ./build-apk.sh https://your-backend.example.com/ YOUR_API_KEY
set -euo pipefail
cd "$(dirname "$0")"
URL="${1:-https://gulf-physio-backend.example.com/}"
KEY="${2:-change-me}"
chmod +x gradlew
./gradlew --no-daemon clean testDebugUnitTest assembleDebug assembleRelease \
  -PBACKEND_BASE_URL="$URL" -PBACKEND_API_KEY="$KEY"
echo
echo "APKs:"
find app/build/outputs/apk -name "*.apk" -print

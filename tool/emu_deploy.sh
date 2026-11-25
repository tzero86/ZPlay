#!/bin/sh
# Build the debug APK and install/launch it on the TV emulator (or any adb target).
# Usage: sh tool/emu_deploy.sh        (TV_SERIAL defaults to emulator-5554)
set -e
SERIAL="${TV_SERIAL:-emulator-5554}"
PKG="io.github.tzero86.zplay.debug"
ACTIVITY="io.github.tzero86.zplay.MainActivity"
APK="build/app/outputs/flutter-apk/app-debug.apk"
export PATH="$PWD/flutter/bin:$PATH"
adb -s "$SERIAL" wait-for-device
flutter build apk --debug --target-platform android-x64 --dart-define=ZPLAY_FORM_FACTOR=${ZPLAY_FORM_FACTOR:-tv}
adb -s "$SERIAL" install -r "$APK"
adb -s "$SERIAL" shell am start -n "$PKG/$ACTIVITY"

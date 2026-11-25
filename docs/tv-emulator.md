# TV emulator

One-time: `sdkmanager "system-images;android-36;google-tv;x86_64"`, then
`avdmanager create avd -n zplay_tv_1080p -k "system-images;android-36;google-tv;x86_64" -d tv_1080p`.

Run: `emulator -avd zplay_tv_1080p`, then `sh tool/emu_deploy.sh` and `sh tool/tv_dpad_sequence.sh out/seq`.
`TV_SERIAL` (default `emulator-5554`) selects the adb target; point it at the real TV to test hardware.

The Google TV system images declare a touchscreen, so ZPlay would classify them as a phone.
`emu_deploy.sh` therefore builds with `--dart-define=ZPLAY_FORM_FACTOR=tv` (override with the env var).

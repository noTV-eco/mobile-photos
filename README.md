# noTV Photos Mobile

Flutter client for Android and iOS. Use the Photos web dashboard to connect your personal storage and generate an API key. Enter the HTTPS server origin and key on your phone. Grant access to your library, choose albums and start a backup. A pending cloud icon means the server has yet to confirm the upload. Do not remove the device original while verification is pending.

The client reads original bytes, computes SHA-1 locally and checks server duplicates before transferring data. It never removes originals. The device OS controls background execution. Android requests periodic work, and iOS uses opportunistic background fetch. Use foreground backup for initial imports and long videos. Store distribution, iOS signing and physical-device background testing are separate steps.

Run `flutter pub get`, `flutter analyze` and `flutter test`. Build Android with `flutter build apk` or run `flutter build ios --no-codesign` on macOS. The GitHub repository mirrors Forgejo main. No server secrets or private packages are required to build.

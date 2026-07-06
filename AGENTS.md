# vpn_client

Flutter "Provisioner" client for NOKZ VPN (Android, iOS, macOS, Windows, Linux,
Web). It creates anonymous accounts, pays via NOWPayments, mints entitlements,
and requests WireGuard configs from the backend (`nokz-core`). Entry point is
`lib/main.dart` → `ServerListPage`.

## Cursor Cloud specific instructions

Flutter SDK is installed at `/opt/flutter` and added to `PATH` via `~/.bashrc`
(`export PATH="$PATH:/opt/flutter/bin"`). `flutter pub get` is run by the update
script. Standard commands: `flutter analyze` (lint), `flutter test`,
`flutter build web` / `flutter build linux`, `flutter run -d <device>`.

### Building/running
- Web (easiest headless): `flutter build web` then
  `flutter run -d web-server --web-port 8090 --web-hostname 0.0.0.0`.
- Linux desktop (needed for a real backend action — see below): requires system
  packages `clang libstdc++-14-dev libgtk-3-dev ninja-build pkg-config` (already
  in the base image). Build with `flutter build linux --debug`, then launch the
  bundle with `DISPLAY=:1 ./build/linux/x64/debug/bundle/vpn_client`.

### Gotchas
- API bases are hardcoded to `https://api-de.nokz.io` and
  `https://api-us.nokz.io` in `lib/pages/server_list_page.dart` and
  `lib/services/api_service.dart`. To test against a locally running `nokz-core`
  gateway, temporarily point those at the local API and run the app as a
  **native** (Linux/desktop) build — Flutter **web** cannot reach the local
  gateway because `main:app` has no CORS; native builds are not subject to CORS.
  Revert the URL edits before committing.
- `test/widget_test.dart` is a leftover Flutter template that references a
  non-existent `MyApp`, so `flutter analyze` / `flutter test` reports an error
  there. It is unrelated to the real app code.

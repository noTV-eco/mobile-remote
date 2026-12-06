# noemt TV Remote Mobile (`dev.noemt.noemt_remote`)

100% native Flutter Android & iOS phone/tablet TV remote control (**not** a PWA) with D-pad/navigation, playback/volume controls, quick app launch (`dev.noemt.tv.*`), live SSE state updates, and interactive media notifications.

- **Package ID**: `dev.noemt.noemt_remote`
- **Runtime**: Flutter (`material_ui`)
- **Requires**: `sso`, `music`, `tv-launcher`, `design`

## Features

- **Adaptive Phone & Tablet Layout**: Ergonomic one-handed D-pad & quick actions on phones; two-column remote + queue/device switcher on tablets.
- **Live Sync & Notifications**: Subscribes to `GET /app/api/tv-remote/stream` (SSE) to mirror current TV playback state and surfaces ongoing remote controls via `flutter_local_notifications`.

## Hooking & Auth

- **SSO Login**: Uses `noemt_sso` session cookies or scoped API tokens (`tv:control`).
- **Remote Endpoints (`music`)**: Calls `GET /app/api/tv-remote/devices`, `GET /app/api/tv-remote/stream`, `POST /app/api/tv-remote/command`, `POST /app/api/tv-remote/room-command`, and `POST /app/api/tv-remote/room-wake`.

## Build & Verify

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter build ios --no-codesign
```

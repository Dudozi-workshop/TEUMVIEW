# TEUMVIEW / 틈뷰

Minimal fullscreen personal dashboard built with Flutter. Android first; iOS planned.

## Development
Run `bash scripts/bootstrap_android.sh`, then `flutter analyze`, `flutter test`, and `flutter build apk --debug`. Long press the dashboard to edit. CI builds debug APK artifacts.

## Implemented in source
- Editable grid, ten widget types, multiple boards, undo/redo and responsive layouts.
- Built-in and custom skins, brightness, wake lock, night mode and optional layout shift.
- Local storage and versioned file backup with media.
- Weather development endpoint and read-only Google Calendar source integration.

## Latest Android QA build (2026-12-12)
The integrated application source is available on `main`. The development snapshot `f500302` passed Flutter analysis, all automated tests, and both debug APK builds in [GitHub Actions run #102](https://github.com/Dudozi-workshop/TEUMVIEW/actions/runs/48926657282).

- [ARM64 Android QA APK (ZIP)](https://github.com/Dudozi-workshop/TEUMVIEW/actions/runs/48926657282/artifacts/16596535410)
- [Universal debug APK (ZIP)](https://github.com/Dudozi-workshop/TEUMVIEW/actions/runs/48926657282/artifacts/16596143706)

These are debug-signed QA artifacts, not production releases. GitHub sign-in may be required. Artifacts expire; see the [Actions page](https://github.com/Dudozi-workshop/TEUMVIEW/actions) for subsequent builds. The Android emulator startup check failed in run #100, so launch and rotation on a device remain unverified. Production OAuth is not verified.

## Release blockers
- Approved branding assets are stored under `branding/android-res`; bootstrap overlays these resources. Validate adaptive masking and splash.
- Configure production OAuth and signing, verify weather service commercial terms, privacy disclosures and target SDK.
- Build signed AAB, run device QA and Play testing, prepare listing assets.

See `docs/release_setup.md`, `docs/google_calendar_setup.md` and `docs/release_gate.md`. Package ID com.dudozi.teumview is approved; Play developer account ready. The app is completely free (decided 2026-12-12): light/dark/auto mode with amber, mint, and midnight-blue accent themes, no billing or locked skins. iOS is post-beta. See docs/beta_release_checklist.md.

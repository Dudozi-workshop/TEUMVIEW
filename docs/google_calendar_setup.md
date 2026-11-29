# Google Calendar on Android

The beta can read Google calendars that are already synced to Android. The calendar settings button requests READ_CALENDAR only after the user taps it. The app queries calendars owned by the com.google account type and displays events from the selected IDs. Device events stay in memory, clear when the activity loses foreground, and refresh on resume. Disconnect clears the device selection. Neither calendar selections nor Google events are exported in a dashboard backup.

## Direct Google account setup

1. In Google Cloud create or select a project, enable **Google Calendar API**, configure OAuth consent screen, add Calendar readonly scope `https://www.googleapis.com/auth/calendar.readonly` and required testing users before production verification.
2. Create **Android OAuth 2.0 Client ID** with the final package name (`com.dudozi.teumview` is provisional) and SHA-1 of the signing certificate. Debug and Play App Signing certificates require appropriate registrations. Do not check in signing private keys.
3. For the optional direct-account button on Android, provide the Web application OAuth client ID with `--dart-define=GOOGLE_SERVER_CLIENT_ID=your-web-client-id` at build time. Keep the client secret out of the app. Without that ID, Android offers the synced-device path.
4. Check release requirements for Google Calendar restricted/sensitive scope verification and privacy policy. The scope is read-only, and user-facing account linking is explicit.
5. Generate Android/iOS scaffolding with Flutter, add Android INTERNET permission in the main AndroidManifest.xml, then validate OAuth on a physical device.
6. Test connect, permission decline, expired/revoked permission, multiple calendars, all-day events, cancellation, pagination, offline cached display and disconnect clearing local data.

Calendar event summaries are cached locally as `google_calendar_cache`; `BoardStore.allowed` excludes all `google_calendar_*` keys from backups. No OAuth tokens are manually saved by application code.

# Beta release checklist

Approved 2026-11-28: application ID `com.dudozi.teumview`; developer account ready. Completely free since 2026-12-12: no paid skins, billing, or entitlement checks. Accent themes (amber/mint/midnight blue) are all free.

- [ ] Brand assets applied and verified
- [ ] Latest CI analysis/tests/APK green
- [ ] Production Google OAuth, weather service terms
- [x] Privacy policy and Play data safety verified against actual implementation (docs/privacy_policy.md, docs/data_safety.md; Console 입력·공개 URL 남음)
- [ ] Signed AAB, target SDK and Play test track (준비 상태: docs/release_readiness.md)
- [ ] Device QA: portrait/landscape, edit, presets, first-run guide, backup/restore, offline, permissions, sleep, accent themes
- [ ] Store screenshots from real device and listing (캡처 목록: docs/release_readiness.md)

Do not mark complete based solely on code commits. Device QA deferred until integrated build.

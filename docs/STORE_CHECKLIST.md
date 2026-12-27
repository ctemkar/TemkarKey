# TemkarKeys store submission checklist

App Store + Google Play, specific to TemkarKeys. Checked items are verified in
this repo as of 2026-12-21; everything else still needs doing. Keep this file
and `docs/PRIVACY.md` in sync with the shipped builds.

## Already done in repo

- [x] iOS privacy manifests for app, keyboard extension, and share extension
      (`PrivacyInfo.xcprivacy` in each target, wired in `iOS/project.yml` and
      `project.pbxproj`): no tracking; user content only for optional BYOK
      cloud; UserDefaults `CA92.1` + app-group `1C8F.1`; file-timestamp
      `C617.1` for the app-group context file.
- [x] Cloud replies are opt-in, off by default, bring-your-own-key, sent only
      to the user-chosen provider; never from password/secure fields.
- [x] Clipboard/shared context expires after 5 minutes and is never written
      into personal-history learning.
- [x] Android `android:allowBackup="false"` (history excluded from backups).
- [x] Android `SearchTestActivity` `exported=true` documented (adb e2e
      scripts need it) — decide before release whether a test activity ships
      in the store build at all; prefer a debug-only source set.
- [x] iOS binary deps reproducible: `bash iOS/fetch_deps.sh` (repo-root
      `Deps/`, gitignored; no binaries committed).
- [x] CI green gates: macOS core logic, Windows harness, Android unit tests +
      debug build, GitGuardian. Shared cross-platform vectors in
      `Tests/shared_vectors.json`.
- [x] Privacy policy draft: `docs/PRIVACY.md`.

## Privacy policy and labels (both stores)

- [ ] Fill in the contact email in `docs/PRIVACY.md` and remove the DRAFT
      banner + maintainer note.
- [ ] Publish `docs/PRIVACY.md` at a public URL (required by both stores;
      keyboards/AI features get extra scrutiny).
- [ ] App Store privacy label matches the manifests and PRIVACY.md exactly:
      no tracking; "Other User Content" linked, not tracking, app
      functionality (optional BYOK cloud). Re-confirm `linked=true` and the
      required-reason codes against the final label.
- [ ] Play Data Safety form matches PRIVACY.md: no data collected/shared by
      default; user content shared only via user-enabled BYOK cloud;
      deletion via uninstall (no account, no server copy).

## Apple App Store

- [ ] Distribution signing: certificates + provisioning for app, keyboard
      extension, and share extension; app group entitlement identical across
      all three; capabilities match `iOS/project.yml`.
- [ ] Local archive build (CI does not build iOS — binary Deps absent):
      fetch Deps, archive, and verify each bundle contains its
      `PrivacyInfo.xcprivacy` before uploading.
- [ ] Third-party AI consent (Guideline 5.1.2(i)): before any text is sent to
      a third-party AI provider, the app must clearly disclose what is sent
      and to whom, and obtain explicit consent. Audit the current cloud
      enable flow/copy against this; add a dedicated consent step if the
      settings toggle alone is not explicit enough.
- [ ] Keyboard Full Access justification for App Review: explain why Full
      Access is needed (clipboard context, app-group sharing, optional cloud
      requests), that the keyboard works without it, and that typed content
      is not transmitted except via user-enabled BYOK cloud. Put this in
      Review Notes with a demo path.
- [ ] `RequestsOpenAccess` and extension points correct in Info.plists;
      keyboard provides a way to switch keyboards (globe key) per guideline
      4.4.1; no keystroke logging/transmission claims anywhere in listing.
- [ ] Age rating questionnaire (AI-generated content questions), export
      compliance (HTTPS only / standard encryption exemption).
- [ ] Screenshots for required device sizes, app icon, description,
      keywords, support URL, marketing URL (optional).
- [ ] TestFlight internal testing first; fix crashes/feedback; then external
      or App Review submission.

## Google Play

- [x] **Manifest permissions (decided 2026-12-21):** `AndroidManifest.xml` declares exactly one `uses-permission`, `INTERNET`, for the optional Cloud AI replies (off unless the user configures a provider/key; keyboard works offline; no runtime permission is requested). No `RECORD_AUDIO`/`READ_CONTACTS`/`POST_NOTIFICATIONS`/`VIBRATE`: no dictation, contacts, notification-posting, or vibration code exists; add a permission only together with its feature, Play declaration, and privacy update. Accessibility/notification-listener are user-enabled bound services, not `uses-permission` entries. PRIVACY.md/README match this set.

- [ ] Notification listener declaration: core-functionality justification for
      `MessageNotificationService` (incoming-message context for replies),
      with a demo video if Play asks; prominent in-app disclosure + consent
      before directing users to grant access.
- [ ] Accessibility service declaration for `ConversationContextService`
      (Play restricts Accessibility API use): justify conversation-context
      reading, prominent disclosure, no data collection beyond the feature.
- [ ] Contacts permission declaration (if READ_CONTACTS is added):
      name-suggestion purpose, on-device only.
- [ ] Microphone permission declaration (if RECORD_AUDIO is added): voice
      typing purpose; no background recording.
- [ ] AI-generated content policy: in-app mechanism for users to report
      offensive AI-generated output, plus content filtering where applicable.
      Decide the reporting channel (e.g. report action opening email/form)
      before submission.
- [ ] Target API level current per Play requirements; 64-bit; app signing by
      Play (upload key) set up; release build (AAB) signed and minified
      config verified (R8 scripts in `Tests/r8/`).
- [ ] Store listing: screenshots, feature graphic, icon, short/full
      description, category, contact email, privacy policy URL.
- [ ] Internal testing track first; then closed/open testing as required for
      new developer accounts before production.

## Release hygiene (both)

- [ ] Version bump pattern: `VERSION`, `iOS/project.yml`
      MARKETING_VERSION + CURRENT_PROJECT_VERSION stamp, sync
      `project.pbxproj`, CHANGELOG entry — CI green before merging.
- [ ] Pin iOS Deps (llama.cpp ref, model revision, checksums) in
      `iOS/fetch_deps.sh` once shipped versions are confirmed; `chmod +x`
      the script.
- [ ] Final pass: listing text, privacy labels, Data Safety, and PRIVACY.md
      all describe the same behavior.

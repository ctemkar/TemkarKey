# Store readiness checklist

No store submission yet. This is the do-it-the-right-way checklist for
Google Play (Android) and the App Store / Mac App Store (Apple), so
signing, permissions, and privacy are settled before any submission.

## Shared principles

- [ ] One stable app identity forever: never change the application/bundle
      ID after first release (Android applicationId; Apple bundle ID
      `com.local.inputmethod.TemkarKeys` on macOS). Changing it creates a
      new app, a new store listing, and duplicate permission entries.
- [ ] One permission entry: exactly one TemkarKeys entry in every OS
      permission list. On macOS this needs stable code signing (below)
      plus `tccutil reset Accessibility com.local.inputmethod.TemkarKeys`
      in the installer before the one-click prompt (done in v1.72).
- [ ] Least-privilege permissions only; every permission has a user-facing
      reason string and a store declaration (below).
- [ ] Privacy policy at a stable public URL, linked in-app and in both
      store listings; covers keyboard input, AI provider data flow,
      screenshots/context, learned phrases, retention, and deletion.
- [ ] Data inventory: list every data type collected/shared, purpose,
      whether it leaves the device, and the third party (AI provider).
      This one inventory drives Play Data safety, Apple privacy labels,
      and the privacy policy so all three agree.
- [ ] Account/data deletion path if any account or cloud data exists.
- [ ] Support email, marketing URL, screenshots, icon, feature graphic,
      age/content rating questionnaire, export-compliance (encryption)
      answers, and reviewer demo notes explaining keyboard setup.

## Google Play (Android)

- [ ] Play App Signing enrolled; upload key generated once, backed up
      offline (keystore + passwords in a password manager, never in git).
      Losing the upload key means a key reset request; losing app-signing
      continuity breaks updates and permission identity.
- [ ] Release builds signed with the upload key (AAB), debug key never
      used for a build users install.
- [ ] Target API level meets Play's current requirement for new apps and
      updates at submission time; compileSdk/targetSdk bumped and tested
      on that Android version before each release.
- [ ] Data safety form completed from the data inventory, including
      keyboard/typed-text handling and AI-provider sharing.
- [ ] Permission declarations: AccessibilityService declaration form and
      prominent in-app disclosure + consent if Accessibility API is used
      (Play restricts it; core functionality justification required);
      notification permission (POST_NOTIFICATIONS) runtime request with
      rationale; any foreground-service, overlay, or exact-alarm
      declarations if those features ship. Remove unused permissions
      from the manifest.
- [ ] Input method (IME) requirements: enable/select keyboard flow,
      no deceptive setup, works without Full Access-equivalent grants
      where possible.
- [ ] Closed testing track, pre-launch report clean, 64-bit + app bundle,
      versionCode monotonic.

## Apple (iOS App Store / Mac App Store)

- [ ] Paid Apple Developer Program membership; App ID registered with
      the final bundle ID; capabilities (app groups for keyboard
      extension, iCloud if used) enabled on the App ID, not ad hoc.
- [ ] Apple Distribution certificate + provisioning profiles (App Store)
      managed by Xcode/automatic signing with the team; certificates and
      private keys backed up. Development signing (v1.72 macOS local
      installs) is not distribution signing.
- [ ] Mac: Developer ID signing + notarization for direct distribution,
      or Mac App Store sandbox entitlements if submitted there; hardened
      runtime on. Stable signing keeps one TCC/Accessibility entry.
- [ ] iOS keyboard extension: Full Access justification in review notes;
      app must function (basic typing) without Full Access; no keylogging
      beyond disclosed features (Guideline 5.2 / keyboard rules).
- [ ] Privacy nutrition labels (App Privacy) from the data inventory;
      privacy manifest (PrivacyInfo.xcprivacy) for required-reason APIs
      and third-party SDKs; tracking (ATT) only if tracking actually
      occurs.
- [ ] Permission purpose strings (Info.plist) for every requested
      permission: e.g. microphone/speech, photo/screenshot access,
      notifications; accessibility on macOS explained in setup and
      review notes.
- [ ] TestFlight beta, App Review demo flow for the one-click permission
      setup, age rating, export compliance, and phased release plan.

## Release gate (both stores)

- [ ] Fresh-install test on a clean device/profile: one permission entry,
      one-click setup, typing works, upgrade over previous version keeps
      the same entry and data.
- [ ] Signing identity verified in build/install output (macOS:
      `codesign -dvv`; Android: `apksigner verify --print-certs`) and
      recorded with the release notes.
- [ ] BASIC_TESTS all passing on the exact release candidate.

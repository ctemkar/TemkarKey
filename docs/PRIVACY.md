# TemkarKeys Privacy Policy

> **DRAFT — not yet published.** Before any App Store / Google Play submission this
> document must be hosted at a public URL, the contact email below must be filled
> in, and the store privacy labels / Data Safety form must be made to match it.
> Last updated: 2026-12-21 (draft).

TemkarKeys is a keyboard with on-device predictions and optional reply suggestions.
This policy describes what data the app handles and where it goes. The short
version: **learning stays on your device, there is no tracking and no ads, and
nothing leaves the device unless you explicitly turn on the optional cloud
reply feature with your own API key.**

## On-device learning

TemkarKeys learns personal history from text you type and from single-word completions you tap. Accepted multi-word generated phrases are stored separately on-device (context key, phrase, count, last-used time) only as a capped ranking signal, never as authored history, so
predictions improve over time. This personal history (words, word pairs, and
short phrases) is stored only in the app's private storage on your device. It
is not uploaded, synced, or shared. On Android, app backup is disabled
(`android:allowBackup="false"`), so the history is not included in device
backups.

## No tracking, no ads, no analytics

TemkarKeys contains no advertising, no analytics SDKs, and no third-party
trackers. It does not collect device identifiers for tracking and does not
sell or share data with data brokers.

## Clipboard and shared context (iOS)

With Full Access enabled, the iOS keyboard can read the clipboard to offer reply
suggestions for a message you copied. The same applies to text you send to
TemkarKeys through the share extension. This context is:

- stored only in the app-group container on your device,
- treated as expired after **5 minutes** and ignored after that,
- deleted when you turn the feature off or clear it,
- used only to build reply/conversation suggestions,
- **never written into the personal-history learning store.** (If you tap a
  single suggested word, that word is recorded like any other word you insert;
  text you paste into a field yourself and send is learned as typed text.)

## Optional cloud replies (bring your own key)

Cloud reply suggestions are **off by default** and only work if you enable them
and provide your own API key for a provider you choose (for example Gemini,
Groq, OpenRouter, or a custom OpenAI-compatible endpoint). When — and only
when — cloud replies are enabled and you request a suggestion, TemkarKeys sends
the relevant conversation context and your current draft text to that provider,
authenticated with your key, so it can generate reply candidates.

- The data goes directly from your device to the provider **you** chose.
  TemkarKeys operates no server in between and receives no copy.
- **Password and secure-entry fields are never sent**, and cloud suggestions
  are not requested while typing in them.
- Your API key is stored on your device and sent only to your chosen provider
  as its authentication credential.
- The provider's own privacy policy and terms govern what it does with the
  text. **Free tiers of some providers may use submitted data to improve their
  models.** Review your provider's data-use terms before enabling this
  feature, and do not enable it for conversations you are not comfortable
  sharing with that provider.
- You can turn cloud replies off at any time; turning them off stops all
  sending immediately.

On-device models (the bundled local model and, on iOS, Apple Foundation
Models) generate suggestions without sending your text anywhere.

## Android permissions and services

Android declares exactly one `uses-permission`: `INTERNET`, used only for the optional cloud replies above (off unless you configure a provider and your own key; the keyboard works fully offline, and no runtime permission is requested on first launch or later). The two services below are bound services you enable in system settings, not `uses-permission` entries. TemkarKeys does NOT declare `RECORD_AUDIO`, `READ_CONTACTS`, `POST_NOTIFICATIONS`, or `VIBRATE`: it has no dictation, contacts, notification-posting, or vibration feature, so it does not access your microphone or contacts and does not post notifications. If such a feature is added later, its permission and this section must be added together.

- **Notification access (optional, off until you grant it):** lets TemkarKeys
  use an incoming message's text as conversation context for reply
  suggestions. Notification content is processed on device only and is not
  uploaded (except as part of a cloud request you explicitly enabled, above).
- **Accessibility context service (optional, off until you enable it):** reads
  the visible conversation in the current app to build reply context, on
  device only, for the same purpose.

## Data deletion

There is currently no in-app "clear history" button. To delete everything
TemkarKeys has learned, uninstall the app (or clear the app's storage in system
settings on Android); this removes the personal history, settings, saved API
key, and any stored context from the device. Because nothing is stored on
TemkarKeys servers, there is no server-side copy to delete. Data you sent to a
cloud provider under your own account is governed by that provider's deletion
policies.

## Children

TemkarKeys is not directed at children and does not knowingly collect data from
children.

## Changes

If this policy changes, the updated version will be published at the same URL
with a new "last updated" date.

## Contact

Questions about this policy: **TODO — add contact email before store
submission.**

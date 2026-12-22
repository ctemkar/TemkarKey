# Cloud AI setup (v1.47)

Cloud replies are optional and use your own provider API key. On-device prediction remains the default.

1. Get a free key from your provider, such as [Google AI Studio](https://aistudio.google.com/apikey).
2. In Cloud AI settings, choose a provider or enter its endpoint and model, enter your key, and test the connection.
3. Enable cloud replies, consent to sending conversation context and drafts, and save the settings.

The Mac menu-bar Settings window provides provider presets (Gemini by default), a masked key field, connection testing, and status. iOS and Android provide guided settings, including an explicit tap to paste from the clipboard, connection testing, and status. Their onboarding can be skipped and does not block typing; Mac also offers a skippable card in Settings.

No key is bundled with the app. New keys are stored in macOS or iOS Keychain (shared between the iOS app and keyboard) or encrypted with an Android Keystore-backed key. Other settings, including enablement and consent, are stored in preferences. Keys saved by older versions in preferences must be re-entered; the old preference may remain until replaced. Cloud requests require enablement and consent and are not used in secure fields. Providers may use submitted content according to their own policies.

# Cloud AI setup (v1.47 design, deferred from v1.46)

Goal: automated BYOK setup, no Terminal defaults commands.
- Mac Settings window: provider picker (Gemini default), prefilled endpoint/model, secure key field, enable toggle + consent, Get free key (https://aistudio.google.com/apikey), Test connection, menu status Cloud AI: on/off/error.
- iOS/Android: Get free key link, paste-from-clipboard on explicit tap only, test connection, clear status.
- First-run onboarding card when cloud off: 3 steps, skippable, never blocks typing.
- Store-safe: BYOK only, no embedded key, consent before any send, Keychain/Keystore where feasible; document any defaults storage.

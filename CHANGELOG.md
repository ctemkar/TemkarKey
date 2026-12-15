# TemkarKey changelog

Visible version is 1.N (CFBundleShortVersionString / Android versionName, label "TemkarKey v1.N"); the timestamp stamp stays as the internal CFBundleVersion used by the tests.
N goes up by one for each build that passes e2e and is installed. Each release is tagged v1.N.

## 1.1 (stamp 202612160043)
- Short version numbers (1.N) on Mac, iPhone and Android; stamp kept internally.
- Mac bug fix: typing in the Grok Bot app (and ChatGPT / Claude) was never learned. Only code editors and terminals are excluded now.
- Learns from what he typed in the last 3 days (any app): recent topic words complete a prefix first, and "the Play store" style phrases follow "to / the".
- App-name suggestions in search boxes (Spotlight, Raycast, Alfred, Launchpad, iPhone search fields, Android launcher / search fields), ranked by use; picks and searches are learned separately from normal text.
- Collocations: "by the way", "and it worked", "I hope you are".
- Cleaner phrases: no dangling "much and"; relaxed-trigram join check; clause-aware n-grams.

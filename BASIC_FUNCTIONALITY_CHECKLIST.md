# Basic functionality checklist (v1.81)

**Not device-tested.** Simulator + CI only, awaiting the user's iPhone check.

A box is checked only once that run has passed. Nothing is proven yet: the v1.81 UI test has not run.

## Simulator / CI (real keyboard extension, `scripts/ios_keyboard_ui_test.sh`)
- [ ] Empty field: phrase/candidate bars fully visible
- [ ] Typing: bars fully visible
- [ ] Phrase screen: fully visible
- [ ] Phrases tappable (test asserts hittable; it does not tap a phrase)
- [ ] Q row does not overlap the bars

## Real iPhone (PENDING)
- [ ] Empty field: bar fully visible
- [ ] Typing: bar fully visible
- [ ] Phrase screen: fully visible
- [ ] Tapping a phrase inserts it
- [ ] Q row does not overlap the bars

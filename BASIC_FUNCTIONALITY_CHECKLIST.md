# Basic functionality checklist (v1.81)

**Not device-tested.** Simulator/CI keyboard screenshot proof and the user's iPhone check are pending.

A box is checked only once that run has passed. The v1.81 keyboard UI test has not run.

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

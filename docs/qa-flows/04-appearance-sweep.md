# 04 Appearance sweep

**Goal:** the main screens read well in dark mode, in light mode, and at the largest accessibility text size. This is a visual-review flow: the agent proposes UI changes, and Mike decides what ships.

For each of these appearance settings:

- `xcrun simctl ui $U appearance dark` with `content_size large`
- `xcrun simctl ui $U appearance light` with `content_size large`
- `xcrun simctl ui $U appearance dark` with `content_size accessibility-extra-extra-extra-large`

take a screenshot of each of these screens:

1. The library, with at least one saved screen and Nearby visible
2. The new-screen editor, empty (`library.new-screen`)
3. The editor filled in and valid
4. The connected session with the ring awake (needs flow 02's server)
5. The failed-session view (flow 03)

Restore with `xcrun simctl ui $U content_size large`.

**Check each screenshot for:** truncated or clipped text, controls that overlap, contrast that is too low, a confirm button that looks enabled when it's disabled, divider insets, doubled backgrounds, and anything that differs from the design system in the `poltergeist-ios` skill.

**Verdict:** FAIL for real defects (clipping, overlap, unreadable text), each one filed as a `bug`. Taste-level ideas go in a separate list of **suggestions**, each with its screenshot. Suggestions become `ui-polish` issues only after Mike picks them.

# App UI redesign (after Window 9)

Scope: the SwiftUI screens of the app target (`apps/ios/HearingSense/Views`). The Live Activity
and Dynamic Island views (`packages/HearingSenseKit/Sources/IslandViews`) are unchanged, and so
are the diagnostics screens behind Settings → Developer.

## Verification status

**Not compiled and not run.** The session that wrote this had no Xcode, no Swift toolchain and no
iOS Simulator (Linux container; the toolchain download and package installs were refused). What
was done instead:

- every changed file was read back against the existing call sites and checked for balanced
  brackets with a script;
- the layout, colour and type decisions were drawn as a browser mock,
  [`ui-redesign-mock.html`](ui-redesign-mock.html), and looked at as screenshots
  ([`mock-listen.png`](mock-listen.png), [`mock-other-screens.png`](mock-other-screens.png)).

The mock is HTML in Chromium, with Inter standing in for San Francisco and drawn stand-ins for
SF Symbols and the tab bar. It is evidence for the design, not for the app: no Mac, Simulator or
iPhone evidence exists yet. Before merging, on the Mac:

```bash
xcodebuild build -project apps/ios/HearingSense.xcodeproj -scheme HearingSense -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

```bash
xcodebuild test -project apps/ios/HearingSense.xcodeproj -scheme HearingSense -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:HearingSenseUITests
```

Then look at each screen with `--hs-screen <name>` and the synthetic scenes, in light and dark
appearance and at an accessibility text size.

## The idea

People open this app for a second, often while walking: is it on, and what is it hearing. Similar
apps (the system's Sound Recognition, Android's Sound Notifications and Live Transcribe) answer
with a list of settings or a log. Here the answer is one panel that can be read at arm's length.

The panel is the app icon at full size: a sound's icon on a disc, and wavefronts leaving it to the
right until the panel's edge cuts them off.

- **Its colour is the state.** Neutral while the microphone is off, the icon's teal while
  listening, amber for a high-priority sound, red for an urgent one. The state is also written
  out ("Urgent priority", with a symbol), so nothing depends on colour.
- **The wavefronts are the level meter.** The louder the microphone's input, the further out they
  are bright. With Reduce Motion they hold still.
- **Everything else is quiet.** System backgrounds, system controls, one accent colour. The only
  other departure from the system look is the display face: San Francisco at its expanded width,
  heavy, used for the one thing a screen is about (the current sound, a summary's title).

## What changed for the user

| Screen | Before | Now |
|---|---|---|
| Listen | A centred icon in a circle and two stacked buttons | The state panel; under it "Heard recently" (the last four recognized sounds, kind and time only, from memory); Summary and Stop side by side. While off, a row that leads to the Action Button setup |
| Listen, urgent sound | Icon tinted red | The panel turns red, says "Urgent priority", and offers "Got It" (the island's own acknowledge action) |
| First launch | Straight to the first screen | A one-screen welcome: what the app does, what it does not do. Shown once; also under Settings → About → How Hearing Sense Works. Launches with `--hs-…` arguments skip it |
| History | One flat grouped list, full date per row | Sections per day ("Today", "Yesterday", …), the time beside the title |
| Saved summary | A settings-style form | A page to read: when, title, the summary in a larger size, key points beside a rule, notes, then details and actions. Delete now asks first |
| Summary being written | Form rows | A progress block with the stage and the elapsed time; the same reading layout for the last completed summary |
| Live captions | All sentences equally bright; upper-case section labels | The newest final sentence is the brightest; labels in sentence case |

Unchanged on purpose: tab names and navigation titles, every accessibility identifier the UI
tests use (`conversation.summarize`, `summary.progress`, `summary.body`, `start-listening`,
`stop-listening`, the settings switches), History as a `List` (the tests tap its first cell),
and all wording that states what is stored and what is not.

## Tokens

`Views/DesignTokens.swift`:

- `HSField` (`off`, `listening`, `caution`, `urgent`): the panel's background and the colours of
  text, disc, icon and wavefronts on it. White text on the coloured fields has a contrast of at
  least 5.5 to 1.
- `Font.hsDisplay(_:)`: the display face, as a text style (it follows Dynamic Type).
- `HSRadius.panel`, and the panel's measurements in `HSLayout`.

New files: `Views/WavefrontView.swift` (the panel's picture and its live-level wrapper) and
`Views/WelcomeView.swift`.

## Known limits

- The panel's amber and red follow the priority of what the Live Activity shows. With "Show in
  Dynamic Island" off, the first screen falls back to the recognizer's newest event and stays teal.
- "Heard recently" lists what the recognizer confirmed, which can include sounds the attention
  engine chose not to show in the island.

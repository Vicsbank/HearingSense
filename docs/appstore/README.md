# App Store submission — where it stands (2026-12-13)

| File | Contents |
|---|---|
| [`STORE_LISTING.md`](STORE_LISTING.md) | Name, subtitle, promotional text, description, keywords, categories, age rating |
| [`PRIVACY.md`](PRIVACY.md) | Privacy policy text, privacy-label answers, privacy manifest, Info.plist usage descriptions |
| [`REVIEW_NOTES.md`](REVIEW_NOTES.md) | Notes for App Review and the review risks that are open |
| [`SCREENSHOTS.md`](SCREENSHOTS.md) | Screenshots that exist, sizes that are missing, a suggested set |

Decisions behind all of this: [`../decisions.md`](../decisions.md). Device evidence:
`results/release_2_0_device/README.md`. Inventory: [`../RELEASE_INVENTORY.md`](../RELEASE_INVENTORY.md).

## Ready

- Release configuration builds, installs and runs on the iPhone 17: 2.0.0 (1), 54 MB, no debug
  screens, no probe model, no local-network keys, privacy manifest, encryption declaration.
- First-launch guide with the limits screen, permissions one at a time, and the model download
  (size shown, metered-connection question, pause, resume, background, verification).
- Store texts, privacy policy text, privacy-label answers and review notes as drafts.
- Package tests: 857 pass (**Mac**). UI tests: 11 pass in the iPhone 17 and the iPhone 18 Pro Max
  **Simulator** (island layout 7, summary navigation 4).

## Not ready — in the order that blocks a submission

1. **Apple Developer Program membership.** The team is a free Personal Team: no App Store Connect
   record, no upload, and the current provisioning profile expires on 2026-12-20. Enrollment needs
   an adult account holder, a payment and Apple's agreements, and can take days. Until it exists
   nothing can be submitted, whatever the state of the app.
2. **The app has not been heard working in its release form.** In the device session of
   2026-12-13 the microphone delivered silence, so no sound alert and no summary was produced by
   the build that would be submitted. First step: the one-minute check by hand described in
   `results/release_2_0_device/README.md`.
3. **`processing` background mode** (review risk, `REVIEW_NOTES.md` part 2): keep or remove,
   decided by a device comparison that could not run.
4. **Store screenshots**: covered from the Simulator in both needed sizes (`SCREENSHOTS.md`);
   the summary and history pictures show invented sample data, and a "Listening" home screen from
   the iPhone is still missing. No longer a blocker.
5. **Public URLs**: privacy policy and support. The repository has been public since 2026-11-22
   (this line first said it was private), so a page in it or GitHub Pages could serve them; none
   has been set up.
6. **Account-holder details**: copyright line, review contact, policy contact.
7. ~~Nothing is committed.~~ Committed and pushed on 2026-12-13 (`5da6167`).

## Upload, once the account exists

Set the team in the project, then Product > Archive in Xcode with the Release configuration and
"Distribute App > App Store Connect". The App ID `org.hearingsense.HearingSense` and the widget's
App ID have to be registered for the new team, with the increased-memory-limit capability on the
app's App ID. This has not been tried.

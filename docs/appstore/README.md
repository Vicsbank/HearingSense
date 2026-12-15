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
2. ~~The app has not been heard working in its release form.~~ The student's check by hand on
   2026-12-15 produced a summary of spoken words on the iPhone (`results/release_2_0_device/README.md`).
   Alert reliability on the release candidate is still not measured.
3. ~~`processing` background mode~~ **decided 2026-12-15: kept** (decisions D10,
   `results/background_mode_2026-12-15/`); identifier renamed; the review notes explain it.
4. **Store screenshots**: covered from the Simulator in both needed sizes (`SCREENSHOTS.md`);
   the summary and history pictures show invented sample data, and a "Listening" home screen from
   the iPhone is still missing. No longer a blocker.
5. **Public URLs**: pages written in `site/` (privacy policy, support, index) with a Pages
   workflow (`.github/workflows/pages.yml`); the app links them from Settings > About. Not live:
   they need a push and Settings > Pages > Source = "GitHub Actions" on the repository (the
   student's step). Addresses: `https://vicsbank.github.io/HearingSense/privacy/` and `/support/`.
   Contact on both pages is the repository's issue tracker; an e-mail address can be added.
6. **Account-holder details**: review contact (phone, e-mail). Copyright line done (2026-12-15); policy contact is the issue tracker.
7. ~~Nothing is committed.~~ Committed and pushed on 2026-12-13 (`5da6167`).

## Added on 2026-12-15

- Settings > About: Privacy Policy and Support links, Acknowledgements (licences of MLX, metal-cpp,
  fmt, JSON for Modern C++, swift-transformers and its dependencies; `Resources/Acknowledgements.txt`,
  regenerated with `tools/generate_acknowledgements.py`). Guideline 5.1.1 asks for the policy inside
  the app as well.
- Copyright line `© 2026 Sipeng Wei` in both targets and in the listing.
- Still for the account holder: review contact (phone, e-mail), EU trader status (Digital Services Act) in App Store
  Connect, the age-rating questionnaire as Apple words it at the time.

## Upload, once the account exists

Set the team in the project, then Product > Archive in Xcode with the Release configuration and
"Distribute App > App Store Connect". The App ID `org.hearingsense.HearingSense` and the widget's
App ID have to be registered for the new team, with the increased-memory-limit capability on the
app's App ID. This has not been tried.

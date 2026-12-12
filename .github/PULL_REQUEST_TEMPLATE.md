<!--
Thanks for contributing to MailDesk. Keep the PR to one change; a short PR is reviewed sooner.
Write in English. Delete any section that doesn't apply.
-->

## What and why

<!-- What does this change, and why is it needed? For a Gmail or Google change, say what
changed on their side (the `gmailPage` log or the problem report usually tells). -->

Fixes #<!-- issue number, if any -->

## User-facing change

<!-- What someone using MailDesk will notice, in a sentence or two, or "None". -->

## How it was tested

<!-- Tests added or changed, and what you checked by running the app (build-app.sh, then
open build/MailDesk.app). Mention the macOS version. -->

## Screenshots

<!-- For changes to the UI. Made-up accounts only (./Scripts/demo-app.sh): no real names,
addresses or mail. -->

## Checklist

- [ ] `./Scripts/format.sh` was run, and `./Scripts/lint.sh` passes without warnings.
- [ ] `./Scripts/coverage.sh` passes: tests green, DI, Domain, Data and Presentation at 100 %.
- [ ] New logic lives outside Platform and the views, with tests for wrong and hostile input too.
- [ ] A change for new Gmail markup comes with a fixture in `Tests/MailDeskPlatformTests`.
- [ ] New or changed UI text is in every `Resources/Localizations/*.lproj/Localizable.strings`.
- [ ] No new network requests, analytics or entitlements, or the reason is explained above.
- [ ] Nothing in the change reads message text, or sends anything off the Mac.
- [ ] AGENTS.md and README are updated where this change makes them wrong.

## Notes for reviewers

<!-- Anything that needs a closer look, trade-offs you made, or follow-ups left for later. -->

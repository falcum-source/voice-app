# Instructions for Claude

## Git
- You may push without asking, both to your working branch and to `main`.
- Before pushing to `main`, fetch it and merge it in first (never force-push `main`), and make sure the server tests pass (`cd server && npm test`).
- Pushing to `main` builds and publishes the server and website to the **test site** only (test.destinovacall.com,
  branch `deploy-test`; see `.github/workflows/build.yml`). The live site and the apps don't change.

## Test site first, live when released
- Every change goes to the test site first. The user (and their testers) try it there; the live site
  (destinovacall.com) and the live apps only change when the user says to release.
- After each change, end your reply by asking: "Release this to the live site and apps?" If the user says yes,
  start a release (live site, Android and Windows apps):
  `gh api -X POST repos/falcum-source/voice-app/actions/workflows/build.yml/dispatches -f ref=main -f 'inputs[release]=true' -f 'inputs[apps]=true'`
  If they carry on with something else instead, that means no: don't release, and ask again after the next change.
- Test apps (they talk to the test server and update from it) are built with `-f 'inputs[apps]=true'` and without
  `release`, when the user asks for them.
- The test and live servers have separate data. A release puts the newest server live at once, and the installed
  apps use it: keep the server working with the apps already out there until the user releases a new app version.

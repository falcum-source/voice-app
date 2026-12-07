# Instructions for Claude

## Git
- You may push without asking, both to your working branch and to `main`.
- Before pushing to `main`, fetch it and merge it in first (never force-push `main`), and make sure the server tests pass (`cd server && npm test`).
- Pushing to `main` builds and publishes only the server and website (`.github/workflows/build.yml`, `deploy-site`).
  The Android and Windows apps are not rebuilt.

## Website first, apps when approved
- Changes go to the website first. The user tries them there; the apps are only updated when they say so.
- After each change that affects the app (anything in `app/`), end your reply by asking:
  "Push these changes to the apps too?" If the user says yes, start the build with apps:
  `gh api -X POST repos/falcum-source/voice-app/actions/workflows/build.yml/dispatches -f ref=main -f 'inputs[apps]=true'`
  If they carry on with something else instead, that means no: don't build the apps, and ask again after the next change.
- Server changes go live at once and the installed apps use the same server: keep the server working with the
  apps already out there until the user releases a new app version.

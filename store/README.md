# Microsoft Store images

Made from the website's Features page mockups (`app/web/features.html`), in the same look.

- `screenshots/`: 10 desktop screenshots, 3840×2160 PNG, numbered in upload order (the Store takes up to 10).
- `screenshots/00a-…`, `00b-…`: the real app (the web build, which looks the same as the Windows app), signed in as
  Alex in a demo server, with demo friends in voice. Put these first. The Store takes 10 at most, so drop two of the
  mockups.
- `logos/`: box art 1:1 (2160×2160), poster art 2:3 (1440×2160), super hero art 16:9 (3840×2160; no text,
  the Store puts the title over its left side).

To make them again after the Features page changes:

    cd app/web && python3 -m http.server 8765 &
    node store/scripts/shots.js http://localhost:8765 store/screenshots-new
    node store/scripts/art.js http://localhost:8765 store/logos-new

The app screenshots (`scripts/app/`): build the web app, run a local server and LiveKit (see the scripts), then
`seed.mjs`, `seed2.mjs` and `run.cjs`. Demo names and made-up game names only.

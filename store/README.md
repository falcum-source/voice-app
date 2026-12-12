# Microsoft Store images

Made from the website's Features page mockups (`app/web/features.html`), in the same look.

- `screenshots/`: 10 desktop screenshots, 3840×2160 PNG, numbered in upload order (the Store takes up to 10).
- `logos/`: box art 1:1 (2160×2160), poster art 2:3 (1440×2160), super hero art 16:9 (3840×2160; no text,
  the Store puts the title over its left side).

To make them again after the Features page changes:

    cd app/web && python3 -m http.server 8765 &
    node store/scripts/shots.js http://localhost:8765 store/screenshots-new
    node store/scripts/art.js http://localhost:8765 store/logos-new

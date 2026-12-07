# Instructions for Claude

## Git
- You may push without asking, both to your working branch and to `main`.
- Before pushing to `main`, fetch it and merge it in first (never force-push `main`), and make sure the server tests pass (`cd server && npm test`).
- Pushing to `main` starts the build workflow (`.github/workflows/build.yml`). The website and server go live as soon as they are built (`deploy-site`); the Android and Windows downloads follow when those builds finish (`deploy-apps`).

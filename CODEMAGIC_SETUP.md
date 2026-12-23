# iPhone builds on Codemagic (backup for GitHub)

For when GitHub's Macs won't take an iPhone build. Codemagic's free plan has 250 Mac minutes a month (one build
is about 25). It uses `codemagic.yaml` in this repository and only builds when you start it. Setup takes about
10 minutes, once.

## Step 1: Account and app
1. Go to https://codemagic.io and sign up with **GitHub**.
2. **Add application** → GitHub → `falcum-source/voice-app` → project type **Flutter App (via codemagic.yaml)**.

## Step 2: The Apple key
Use the same App Store Connect API key as GitHub (IPHONE_SETUP.md, step 5).
1. In the app on Codemagic: **Environment variables**.
2. Add these four, each in the group **`app_store`**, with **Secret** ticked:

| Name | Value |
|---|---|
| `APP_STORE_CONNECT_ISSUER_ID` | the Issuer ID (same as GitHub's `APPSTORE_ISSUER_ID`) |
| `APP_STORE_CONNECT_KEY_IDENTIFIER` | the Key ID (same as `APPSTORE_KEY_ID`) |
| `APP_STORE_CONNECT_PRIVATE_KEY` | all of the `.p8` file (same as `APPSTORE_PRIVATE_KEY`) |
| `APP_STORE_APP_ID` | the app's Apple ID: App Store Connect → the app → **App Information** → **Apple ID** (a number) |

## Step 3: Build
1. **Start new build** → branch **main** → workflow **iPhone live build (TestFlight)** → **Start new build**.
2. It builds the iPhone app that's live now (the newest release's code, live server), signs it and uploads it to
   TestFlight. Apple then processes it for about 15 minutes.
3. To build the picked branch's own app code instead (like a release), add the variable `BUILD_BRANCH_CODE` = `true` when
   starting. Two more, both optional: `SAME_VERSION` = `true` keeps the newest release's version (as `same_version` on
   GitHub), and `IOS_BUILD` = a release's GitHub run number gives the app that build number (it must be higher than
   Apple's newest). Apple's version number is `IOS_VERSION` in `codemagic.yaml`.
   `BUILD_COMMIT` = a full commit id builds exactly that commit's app code, e.g. what a GitHub release was built from when
   `main` has moved on since.

Not done on Codemagic: the "Destinova for iPhone" post in the Updates channel (GitHub does it). Each build makes and
revokes an Apple certificate, like the GitHub builds, so the same emails from Apple are normal.

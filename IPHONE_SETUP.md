# Putting Destinova on iPhones: step by step

You do this once, on a computer, in about 20 to 30 minutes. After that, every iPhone build is signed and uploaded by
itself. You don't need a Mac.

Before you start: you're signed in to the Apple developer account that has App Store Connect access (the one from the
email).

---

## Step 1: Accept Apple's agreements

1. Go to **https://appstoreconnect.apple.com** and sign in.
2. If a banner at the top asks you to review or accept an agreement, open it and accept it. Nothing can be uploaded
   until it's accepted.
3. Do the same at **https://developer.apple.com/account** if it shows a banner there.

## Step 2: Write down your Team ID

1. Go to **https://developer.apple.com/account**.
2. Scroll to **Membership details**.
3. Copy the **Team ID**. It's 10 letters and numbers, like `A1B2C3D4E5`. Paste it somewhere for Step 6.

## Step 3: Register the app's ID (bundle ID)

1. Go to **https://developer.apple.com/account/resources/identifiers/list**
   (Certificates, IDs & Profiles → Identifiers).
2. Click the blue **+** next to "Identifiers".
3. Choose **App IDs** → Continue → **App** → Continue.
4. Fill in:
   - **Description:** `Destinova`
   - **Bundle ID:** choose **Explicit** and type exactly: `com.destinovacall.app`
5. Leave all capabilities unticked for now (Step 3b ticks one). Click **Continue**, then **Register**.

## Step 3b: Screen sharing (an app group and a second ID)

Sharing your screen from the iPhone uses a small add-on that iOS runs while you share (a "broadcast extension"). It
needs its own ID, and an app group it shares with the app. Apple doesn't let builds set these up by themselves, so
this is done once here. All of it is on **https://developer.apple.com/account/resources/identifiers/list**.

1. **The app group.** Click the blue **+**, choose **App Groups** → Continue.
   - **Description:** `Destinova`
   - **Identifier:** `group.com.destinovacall.app`
   - Click **Continue**, then **Register**.
2. **Give the app the group.** In the list (top right, switch the filter back to **App IDs**), click
   `com.destinovacall.app`. Tick **App Groups**, click its **Configure** (or **Edit**) button, tick
   `group.com.destinovacall.app`, click **Continue**, then **Save** (and **Confirm** if it warns about profiles;
   that's fine, builds make new ones).
3. **The add-on's ID.** Click the blue **+** → **App IDs** → Continue → **App** → Continue.
   - **Description:** `Destinova screen sharing`
   - **Bundle ID:** **Explicit**, exactly: `com.destinovacall.app.broadcast`
   - Tick **App Groups**, click **Configure**, tick `group.com.destinovacall.app`, click **Continue**.
   - Click **Continue**, then **Register**.

If this isn't done, an iPhone build stops early with "A signing profile is missing the app group".

## Step 3c: Message text in push notifications (a third ID)

DMs and group chats are end-to-end encrypted, so the server can't put the words in a push notification. A second
small add-on (a "notification service extension") opens them on the iPhone before the notification shows. It needs
its own ID with the same app group, on **https://developer.apple.com/account/resources/identifiers/list**:

1. Click the blue **+** → **App IDs** → Continue → **App** → Continue.
   - **Description:** `Destinova notifications`
   - **Bundle ID:** **Explicit**, exactly: `com.destinovacall.app.notifications`
   - Tick **App Groups**, click **Configure**, tick `group.com.destinovacall.app`, click **Continue**.
   - Click **Continue**, then **Register**.

If a build made the ID before this was done, open it in the list instead, tick **App Groups** and configure it the
same way, then **Save**. Without it, an iPhone build stops early with "The app group is missing on:
com.destinovacall.app.notifications".

## Step 3d: Invite links open the app (Associated Domains)

So that pressing an invite or friend link (`destinovacall.com/invite/…`, `…/add/…`) opens Destinova instead of
Safari, the app's ID needs one more capability. On **https://developer.apple.com/account/resources/identifiers/list**:

1. Click `com.destinovacall.app`.
2. Tick **Associated Domains** (it has nothing to configure), click **Save** (and **Confirm** if it warns about
   profiles; builds make new ones).

The server must also know your Team ID (Step 2): set `APPLE_TEAM_ID` in the server's `.env` (or `APNS_TEAM_ID`, which
push notifications already use). It then serves `/.well-known/apple-app-site-association`. Until both are done,
builds still work (they warn "Associated Domains is off") and links open in Safari.

## Step 3e: Notifications with the sender's picture (Communication Notifications)

So a message notification shows the sender's profile picture with Destinova's logo in its corner (as iOS shows
messages from other chat apps), the app's ID needs one more capability. On
**https://developer.apple.com/account/resources/identifiers/list**:

1. Click `com.destinovacall.app`.
2. Tick **Communication Notifications** (it has nothing to configure), click **Save** (and **Confirm** if it warns
   about profiles; builds make new ones).

Until it's done, builds still work (they warn "Communication Notifications is off") and notifications look as before.

## Step 4: Create the app in App Store Connect

1. Go to **https://appstoreconnect.apple.com/apps**.
2. Click the blue **+** → **New App**.
3. Fill in:
   - **Platforms:** iOS
   - **Name:** `Destinova` (if it says the name is taken, try `Destinova Call` or `Destinova Chat`)
   - **Primary language:** English (or your own)
   - **Bundle ID:** pick `Destinova - com.destinovacall.app` from the list
   - **SKU:** `destinova-ios` (only you see this)
   - **User access:** Full Access
4. Click **Create**.

## Step 5: Make an API key, so the builds can sign and upload by themselves

1. In App Store Connect, go to **Users and Access** → **Integrations** tab → **App Store Connect API**
   (https://appstoreconnect.apple.com/access/integrations/api).
2. If it asks you to **Request Access** first, do that and accept. It's usually instant.
3. Under **Team Keys**, click **Generate API Key** (or the **+**).
   - **Name:** `GitHub builds`
   - **Access:** **Admin**. It must be Admin, or Apple won't let it make the signing certificate.
4. Click **Generate**. You now see three things you'll need:
   - **Issuer ID**: at the top of the page, a long code with dashes. Copy it.
   - **Key ID**: in the row of your new key, 10 characters. Copy it.
   - **Download**: click **Download API Key**. You get a file called `AuthKey_XXXXXXXXXX.p8`.
     **You can only download it once.** Keep it safe and don't share it.

## Step 6: Put the four values into GitHub

1. Go to **https://github.com/falcum-source/voice-app/settings/secrets/actions**
   (the repository → Settings → Secrets and variables → Actions).
2. For each row below, click **New repository secret**, type the name exactly as written, paste the value, and click
   **Add secret**:

| Name | Value |
|---|---|
| `APPLE_TEAM_ID` | the Team ID from Step 2 |
| `APPSTORE_ISSUER_ID` | the Issuer ID from Step 5 |
| `APPSTORE_KEY_ID` | the Key ID from Step 5 |
| `APPSTORE_PRIVATE_KEY` | open the `.p8` file in Notepad and copy **all** of it, including the `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines |

## Step 7: Tell Claude "the iPhone keys are in"

Claude then starts a test iPhone build. It runs on GitHub's Xcode 27 Macs (free for this public repository) and takes
about 20 minutes, then Apple processes it for about another 15 minutes. If anything goes wrong (usually a typo in a
secret), Claude can see why in the build and tells you what to fix.

How a build signs the app: it makes a fresh App Store certificate and profile through the API key (with Codemagic's
free command-line tools, which only talk to Apple), signs and uploads the app, then revokes that certificate. So you
may get emails from Apple about a distribution certificate being created and revoked with each build; that's normal,
and builds already uploaded aren't affected. No test iPhone needs to be registered.

## Step 8: Install it on your iPhone with TestFlight

1. On your iPhone, install **TestFlight** from the App Store.
2. In App Store Connect, open **Apps → Destinova → TestFlight**.
3. Under **Internal Testing**, click **+** to make a group (for example "Team"), then add yourself (and anyone else in
   your Apple developer team) as testers.
4. Once the build shows as "Ready to Test", you get an email and the app appears in TestFlight. Tap **Install**.
5. If it asks about **export compliance** (encryption) for the build, answer the question. Destinova uses standard
   encryption (HTTPS, and end-to-end encryption for DMs).

Testers outside your Apple team can be added under **External Testing**. Apple does a short check on the first build
before they can install it.

Test builds talk to the **test server**, like the Windows test app. Release builds (when you say "release") talk to
the live server and are also uploaded to TestFlight.

---

## Later: putting it on the App Store for everyone

Do this when you're happy with a **release** build (never a test build). It's all in App Store Connect →
Apps → Destinova:

1. **App Store** tab → the version page:
   - **Screenshots:** at least 3 from a 6.7" or 6.9" iPhone (take them on your phone with TestFlight).
   - **Description, keywords, support URL** (`https://destinovacall.com` works).
   - **Build:** pick the newest *release* build.
2. **App Privacy:** fill in what data is collected (account email and username, messages, profile picture,
   crash reports).
3. **Privacy policy URL:** Apple requires one. Ask Claude to add a privacy policy page to the website if there isn't
   one yet.
4. **Age rating:** answer the questions. A chat app with user content is usually 17+, or 12+ with reporting and
   blocking, which Destinova has.
5. **App Review Information:** give Apple a **test account** (username and password) so the reviewer can sign in,
   and a note like "Voice chat and text chat app; log in with the account above".
6. Click **Add for Review** → **Submit**. Review usually takes 1 to 2 days.

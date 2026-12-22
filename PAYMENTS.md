# Destinova payment setup

Keep the shop limited to admins during setup. Configure each provider before accepting
payments. Use an admin's personal account for tests and sign into the same Destinova
account on each device. The test and live sites have separate databases.

## Products

Open **Settings → Admin → Cards**. Copy each paid style and bundle ID exactly
as shown. Both phone stores use the same IDs. Use automatic drafts below or create a separate product in each
store for each item you plan to sell. Select territories, prices, localizations,
artwork and any required review information. Once a product exists, manage subsequent changes in the phone stores.

| Purchase | Example ID | App Store Connect | Google Play Console | Windows and web |
| --- | --- | --- | --- | --- |
| Permanent style | `style_royal_flush` | Non-consumable | One-time product | One payment |
| Permanent bundle | `bundle_glow` | Non-consumable | One-time product | One payment |
| Supporter | `supporter_monthly` | Auto-renewable, one month | Auto-renewing monthly base plan `monthly` | €29.99 for 30 days |
| Streamer | `member_monthly` | Auto-renewable, one month | Auto-renewing monthly base plan `monthly` | €3.99 for 30 days |

IDs use `style_` or `bundle_` with hyphens replaced by underscores.
Use unique IDs and never reuse a retired product. Free and seasonal claims
need no products. Web and Windows plans are single payments without automatic
renewal. Select the corresponding phone price in each store. Buyers see local
store prices. Set up one monthly base plan per product without introductory offers.

The two plans can run together. Keep the existing `member_monthly` product,
rename it **Streamer** and update its store descriptions. It includes 1440p
streaming at 60 fps and removes the iPhone watermark. Before a live rollout,
review the change with existing subscribers because Streamer no longer includes cards.

Create **Supporter** separately in both stores. It includes the current shop
cards, an optional profile badge and reviewed custom link requests on servers
under 100 members that the subscriber manages. Previously purchased or claimed
cards stay owned. Admin-granted Supporter badges alone grant no subscription.
Check both plans together and separately, including renewal, restore, refund
and expiry. Verify that ending one plan keeps the other active.

**Settings → Admin → Feature switches → Supporter subscription** controls the
offer inside the shop, initially for owners, admins and selected accounts.
Existing subscribers retain access when the offer is hidden. The shop's own
visibility rules still apply. The test shop can simulate both plans.

## Automatic drafts for paid cards and packs

The live server can create missing products in either store independently. Both
integrations are off by default. **Enabling one starts a backfill of all paid
styles and bundles in the live catalog**, including scheduled releases. Review
the catalog first. A product ID can be permanently reserved even by a draft.
Skip manual creation of those products while the sync is running.

### One-time setup

1. **Apple** — In [App Store Connect](https://appstoreconnect.apple.com/) open
   **Users and Access → Integrations → App Store Connect API → Team Keys**.
   Already uploading from GitHub? The release workflow uses APPSTORE_KEY_ID,
   APPSTORE_ISSUER_ID and APPSTORE_PRIVATE_KEY. You can use the same team
   key if you have the original .p8 and its role permits product management.
   GitHub cannot show you saved secret values. For independent rotation or if
   the original file is lost, generate a dedicated App Manager key, download
   its .p8 once, and record the issuer ID and key ID. Leave the working release
   key intact. Team keys can access other apps on the team. Protect the file.
   Under **Apps → Destinova → App Information**, copy the numeric Apple ID.
   The server checks that this app has bundle ID `com.destinovacall.app`.
   Use a separate key from push notifications and in-app purchase signing.
2. **Google** — In [Google Cloud](https://console.cloud.google.com/) enable the
   Google Play Android Developer API. Use a catalog service account with a
   JSON key. Android release signing keys only sign the build. Under [Play Console](https://play.google.com/console/)
   **Users and permissions**, invite that service account email for Destinova
   only. Give it app information access and **Manage store presence** for
   in-app product management. Keep the order verification account separate.
   The production package must already be set up for billing.
3. **Server** — After the release containing this change, copy the key files
   privately to the live VPS outside the web root. For example, transfer them
   with Windows PowerShell `scp` to a private folder in your SSH home directory.
   From that directory on the VPS, install only the files for the services you use.

   ```sh
   sudo install -o root -g destinova -m 0640 AuthKey_YOURKEY.p8 /etc/destinova/catalog-apple.p8
   sudo install -o root -g destinova -m 0640 catalog-google.json /etc/destinova/catalog-google.json
   sudo nano /etc/destinova/live.env
   ```

   Add the relevant block below, replacing the placeholders. Leave the other
   block out to enable just one store. Keep private keys out of Git and chat.

   ```ini
   APPLE_CATALOG_SYNC=1
   ASC_APP_ID=YOUR_NUMERIC_APP_ID
   ASC_ISSUER_ID=YOUR_TEAM_ISSUER_ID
   ASC_KEY_ID=YOUR_KEY_ID
   ASC_KEY_FILE=/etc/destinova/catalog-apple.p8

   PLAY_CATALOG_SYNC=1
   PLAY_CATALOG_ACCOUNT_FILE=/etc/destinova/catalog-google.json
   ```

   Save with Ctrl+O, Enter and Ctrl+X. Restart the live service during a
   maintenance window with `sudo systemctl restart destinova@live`. To stop
   creating drafts, change the relevant switch to 0 and restart. The test
   server, SHOP_TEST=1 and SHOP=0 disable these writes. This setup does not
   change which users can see the shop.

### Check the results

In Destinova **Settings → Admin → Cards**, refresh the page, then open a paid
card or bundle. Owners see the last creation result for each configured store.
The server checks for one missing product per store every five seconds. Errors
retry after one minute, doubling up to an hour. For configuration errors,
correct the keys, file permissions or app ID and restart. For HTTP 401/403
check API access and permissions. Review HTTP 400/409 errors in the relevant
store for invalid or reserved IDs and product restrictions.

- Apple gets a non-consumable, an English listing and a Belgian base price when
  an exact price point exists. Choose a price manually if no match exists.
- Google gets a one-time product with an English listing, an inactive buy
  option and pricing for Belgium. Add other territories and prices before activation.
- Review names, translations, territories, tax category, pricing and screenshots
  before publishing. Style names are generated from IDs. Apple requires the
  first purchases to be submitted with an app version. Follow the iPhone and
  Android sections below for testing, notifications and review.
- Hidden, beta, off-sale, free, seasonal, removed and expired entries are skipped.
  A non-removed pack is its own product. Set up both monthly subscriptions separately.
- Manually created products are left alone. Later catalog edits never trigger
  automatic store price changes or deletions. Review them in the consoles.
  Status is a record of creation, not current approval or availability. If an
  upload was interrupted, check for missing metadata in the console.

### Apple review details and screenshots

With `APPLE_CATALOG_SYNC=1`, the server also prepares the existing drafts it
created and future drafts. No additional key or restart is needed after the
release. This applies only to unchanged paid products with a saved Apple ID.
The worker skips manually created listings, approved products and items under
review. It never submits for review or changes shop visibility.

- If availability is missing, the server copies the app's currently enabled
  Apple storefronts except mainland China (`CHN`). Hong Kong, Macao and Taiwan
  are separate storefronts. Automatic availability in new countries is off.
  Check existing selections manually, including any previous China selection.
- Missing review notes get the path in Settings → Shop and an explanation of
  the purchase. Packs include the list of styles. Existing notes stay intact.
- For each item, capture a real iPhone screenshot of the purchase in Destinova
  showing the product and price. Check for personal details. Use a PNG up to
  10 MiB. Name it exactly like the ID in Admin → Cards plus `.png`, for example
  `bundle_glow.png` or `style_aurora.png`. Only reuse a screenshot if it clearly
  shows each corresponding purchase. Leave the optional promotional image separate.

Put the PNGs in a dedicated local folder. From the repository root in **Windows
PowerShell** with OpenSSH, run the helper below. Replace the server name with
your VPS host or IP. The helper uses root SSH and the default live data folder.
It stages product-named PNGs and replaces files of the same name on disk.
Existing screenshots in App Store Connect stay intact.

```powershell
.\tools\upload-apple-review.ps1 -Server YOUR_VPS_HOST -Folder "E:\downloads\apple-review"
```

Alternatively put complete files in `/var/lib/destinova/live/apple-review/`
readable by the destinova service account. If DATA_DIR is customized, use its
apple-review subfolder or set ASC_REVIEW_DIR to a private absolute folder.
Keep files outside the website and Git. The worker checks for new images every
five seconds, so screenshots can arrive later. It sends image bytes to Apple
and confirms the upload. Check **Admin → Cards → Refresh** for each item.

**Waiting for screenshot** means an image is still needed. **Processing screenshot**
means Apple is processing it. **Review details complete** means Apple has a
screenshot, notes and availability. Check prices, territories and the actual
screenshots in App Store Connect before including the purchases with an app
version. If an upload failed validation, inspect the image in App Store Connect
and remove the failed reservation there before supplying the corrected PNG.

## PayPal on Windows and browsers

PayPal works independently of Stripe. Buyers choose a payment method after
selecting a paid item, and only if both providers are enabled. The phone apps use their respective stores.

1. Open [PayPal Developer](https://developer.paypal.com/dashboard/applications/sandbox).
   Under **Apps & Credentials → Sandbox**, create a merchant REST app named
   **Destinova** with a sandbox business account. Enable PayPal Checkout.
2. On that app, add a webhook at
   `https://test.destinovacall.com/api/shop/paypal/webhook`. Subscribe to all four events
   below. Approval triggers capture, so the first event is essential.
   - `CHECKOUT.ORDER.APPROVED`
   - `PAYMENT.CAPTURE.COMPLETED`
   - `PAYMENT.CAPTURE.REFUNDED`
   - `PAYMENT.CAPTURE.REVERSED`
3. In the protected test environment set `PAYPAL_MODE=sandbox`, `PAYPAL_CLIENT_ID`,
   `PAYPAL_CLIENT_SECRET` and `PAYPAL_WEBHOOK_ID` from that same app. The webhook ID
   is the identifier of the newly saved endpoint. Restart the test service.
4. Sign in to Destinova as an admin. Select PayPal in the shop and confirm it shows
   test mode. Use a separate **personal sandbox buyer** from PayPal's sandbox accounts.
   Cancel once and check that nothing was added. Then approve an order and check
   the webhooks, merchant capture and access from the second client. Refund the
   full amount to verify removal. Partial refunds retain access. A pending capture
   does not grant anything until completion. A simulated webhook alone cannot pay
   for an order.
5. For a separately approved live rollout, complete PayPal Business verification,
   enable receiving EUR and create a live REST app. Register the same four events
   at `https://destinovacall.com/api/shop/paypal/webhook`. Use `PAYPAL_MODE=live`
   and the matching live app credentials and webhook ID only in the live environment.

## Stripe on Windows and browsers

**Card payments start off**, including for admins. After Stripe confirms live charges
are enabled, open **Settings → Admin → Feature switches → Card payments via Stripe**.
Choose **Owner, admins and chosen people** to check checkout first. Choose **Everyone**
when ready. The switch is separate on each site. Turning it off blocks new Stripe
sessions and leaves existing confirmations and refunds working.

1. In the [Stripe Dashboard](https://dashboard.stripe.com/), complete business verification,
   add a payout account and enable card payments. Start in a sandbox.
2. In **Workbench → Webhooks**, create an account event destination using snapshot
   events for `checkout.session.completed` and `charge.refunded`. Use
   `https://test.destinovacall.com/api/shop/stripe` for sandbox. For live create
   a separate destination at `https://destinovacall.com/api/shop/stripe`.
3. Put the matching API secret key (or restricted key with Checkout Sessions write access)
   and endpoint signing secret into the server environment below. Stripe creates
   checkout items from the catalog. No fixed Stripe Price IDs are needed.
4. Enable the switch for testers on test and follow [the sandbox test](vps/README.md#stripe-checkout-for-windows-and-the-browser).
   Verify full refunds, duplicate webhook delivery, and cancellation. The minimum
   is €0.50 per checkout. Stripe partial refunds keep access. Handle disputes manually.
   Review applicable taxes and receipt settings before going live.

## iPhone

1. In [App Store Connect](https://appstoreconnect.apple.com/) → **Business**,
   accept the Paid Apps Agreement. Finish banking and tax forms. Confirm the
   In-App Purchase capability for the app with bundle ID `com.destinovacall.app`.
2. Under **Apps → Destinova → Monetization**, add the permanent products in
   **In-App Purchases**. In **Subscriptions**, put Supporter and Streamer in
   separate subscription groups so a user can buy both. Set each duration to
   one month. Submit first purchases with the appropriate
   app version for Apple review. Coordinate shop visibility for that submission
   with the owner before submitting.
3. In **App Information → App Store Server Notifications**, select **Version 2**
   for production and sandbox. Both use
   `https://destinovacall.com/api/apple/notifications` because this project's
   TestFlight builds use the live backend. If testing a separate client pointed at
   the test server, the corresponding endpoint is
   `https://test.destinovacall.com/api/apple/notifications`.
   The server verifies Apple's signed transactions with the bundled certificate.
   No App Store private key or shared secret is required for this flow.
4. Use TestFlight and a Destinova admin for sandbox purchases. Verify the sheet
   indicates a test purchase, then check restore, renewal, expiry and refund.
   TestFlight purchases cost nothing but can grant access to the admin on live.

## Android

1. In [Play Console](https://play.google.com/console/), complete the merchant
   payments profile, tax details and payout setup. Use package `com.destinovacall.app`.
   Upload the Play-enabled AAB to an internal testing track when ready. Add the
   testing Google accounts to both that track and **Settings → License testing**.
   Install via the opt-in Play link. The separate test APK uses
   `com.destinovacall.app.test` and would require its own Play listing and products.
2. Under **Monetize with Play → Products**, activate each one-time product with
   a buy option and both subscriptions with base plan ID `monthly`. Use a monthly
   auto-renewing plan. Activate the countries and prices for each product.
3. In [Google Cloud](https://console.cloud.google.com/), enable **Google Play Android
   Developer API** and **Cloud Pub/Sub API**. Create a dedicated service account.
   In Play Console **Users and permissions**, invite that account's email and grant
   the app permissions to view financial data/orders and manage orders and subscriptions.
   Keep the JSON key on the server only.
4. In Cloud Pub/Sub create a topic and a **pull** subscription. Give
   `google-play-developer-notifications@system.gserviceaccount.com` the **Pub/Sub Publisher**
   role on the topic. Give the service account **Pub/Sub Subscriber** on the
   subscription. Use an acknowledgement deadline of 120 seconds and configure retries.
5. In Play Console **Monetization setup → Real-time developer notifications**,
   enable notifications, paste `projects/PROJECT_ID/topics/TOPIC_ID`, include
   subscriptions, one-time products and voided purchases, then send a test.
   Put the **subscription** path in the server configuration. The server polls
   every 30 seconds and verifies each purchase with Google before granting access.
6. Use a Destinova admin with a Google license tester account. Confirm the Play
   sheet shows a test payment method. Check approval, pending/declined payments,
   acknowledgement, restore, renewal, cancellation at period end and refund with
   revocation. Check the subscription backlog and server logs for delivery errors.

## Server settings and rollout

Use the protected service environment on the VPS. Set only configured providers.
Use `/etc/destinova/test.env` for test and `/etc/destinova/live.env` for live.
Keep all keys out of Git, chat, mobile packages and the web root.

| Variable | Value |
| --- | --- |
| `STRIPE_SECRET_KEY` | Sandbox key on test, live key on live |
| `STRIPE_WEBHOOK_SECRET` | Corresponding endpoint's `whsec_…` |
| `PLAY_SERVICE_ACCOUNT_FILE` | Absolute path to the readable server-only JSON key |
| `PLAY_PUBSUB_SUBSCRIPTION` | `projects/PROJECT_ID/subscriptions/SUBSCRIPTION_ID` |

Use separate credentials and subscriptions for separate sites. Check the JSON
file is valid and readable by the service user before restarting the corresponding
service. For test use `sudo systemctl restart destinova@test`. Coordinate live
changes with the live release. Keep `SHOP_TEST` off on live. A test site without
provider settings can still simulate purchases. This does not verify payment processing.

Before public launch, verify all production endpoints receive events, review tax,
privacy, subscription and refund terms, and check a purchase made on one platform
appears on another after reopening the shop. Confirm store approvals and release
the updated apps. The owner controls **Settings → Admins → Shop → Launch the shop
for everyone**. Launch starts the shop rules for users and is separate from billing setup.

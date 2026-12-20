# Destinova payment setup

Keep the shop limited to admins during setup. Configure each provider before accepting
payments. Use an admin's personal account for tests and sign into the same Destinova
account on each device. The test and live sites have separate databases.

## Products

Open **Settings → Admin → Cards**. Copy each paid style and bundle ID exactly
as shown. Both phone stores use the same IDs. Create a separate product in each
store for each item you plan to sell. Select territories, prices, localizations,
artwork and any required review information. Changes to the Destinova catalog
do not update the phone stores.

| Purchase | Example ID | App Store Connect | Google Play Console | Windows and web |
| --- | --- | --- | --- | --- |
| Permanent style | `style_royal_flush` | Non-consumable | One-time product | One payment |
| Permanent bundle | `bundle_glow` | Non-consumable | One-time product | One payment |
| Membership | `member_monthly` | Auto-renewable, one month | Auto-renewing monthly base plan `monthly` | One payment for 30 days |

IDs use `style_` or `bundle_` with hyphens replaced by underscores.
Use unique IDs and never reuse a retired product. Free and seasonal claims
need no products. Membership is €3.99 on web and Windows. Select the corresponding
phone price in each store. Buyers see local store prices. Test on a phone to
confirm product availability in the shop. Set up one monthly base plan without
introductory offers.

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
   **In-App Purchases** and the membership in **Subscriptions** in one subscription
   group. Set duration to one month. Submit first purchases with the appropriate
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
   a buy option and the subscription with base plan ID `monthly`. Use a monthly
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

# Optional Android push notifications

Unconfigured builds keep local notifications and do not include Firebase. Remote delivery needs an Android app registration and the Firebase Cloud Messaging HTTP v1 API enabled in the same project as the server credential. Use the Android package for the intended build, either `com.destinovacall.app` or `com.destinovacall.app.test`. Keep test and production environments separate.

## Android build inputs

Create the ignored file `app/android/app/src/remote/res/values/firebase.xml` with the Firebase Android app's resource values. Map the mobile SDK app ID, project number, project ID and Android API key from the matching client configuration. Restrict the API key to the intended Android application and signing fingerprints.

```xml
<resources>
    <string name="google_app_id" translatable="false">MOBILE_SDK_APP_ID</string>
    <string name="gcm_defaultSenderId" translatable="false">PROJECT_NUMBER</string>
    <string name="project_id" translatable="false">PROJECT_ID</string>
    <string name="google_api_key" translatable="false">ANDROID_API_KEY</string>
</resources>
```

Set `ORG_GRADLE_PROJECT_androidPush=true` for the configured build only. Existing signing, application ID and server selection settings still apply. The service account belongs exclusively on the server.

## Server inputs

Use a service account with permission to send FCM messages for that project. Store its JSON key outside the web root and repository with access restricted to the service. Set `FCM_SERVICE_ACCOUNT_FILE` to the absolute path. Leaving the variable unset disables FCM. No credentials are required for the fake delivery tests in `server/test/fcm.test.mjs` and `server/test/push.test.mjs`.

## Device checks before release

1. On a Google Play services device, allow notifications and sign in. Check that the app registers and that disabling notifications removes the registration.
2. With the app in front, send a DM and a server mention. Check for duplicate alerts. Repeat with the screen locked and after Android reclaims the process. A manual force-stop prevents delivery until the app is launched again.
3. Check muted conversations, Do not disturb, silent messages, token rotation and a second device reading the chat. The data message includes opaque routing IDs, a session binding and notification options. Message text, attachment contents and sender names stay out of FCM.
4. Tap a mention from a cold start. Check the selected server, channel and highlighted message. Repeat after access is removed. Check that an update prompt yields to the tap.
5. Ring a DM while the process is absent. The generic incoming-call notification opens the DM and expires after 25 seconds. Running clients retain the local Answer and Decline controls. Android power policies and network conditions can delay or prevent delivery.
6. Sign out offline, restart, sign in as another user and reconnect. Verify that late data for the previous session is ignored and that the previous server session is revoked. Repeat with APNs on iOS, including a locked device.

// Invite links (/invite/CODE) and friend links (/add/CODE) open the app when it's installed, instead of the website.
// Android only opens them in the app when this site vouches for it (App Links: /.well-known/assetlinks.json, with the
// fingerprint of the key the APK is signed with), and the iPhone the same way (Universal Links:
// /.well-known/apple-app-site-association, with the Apple team and the app's bundle ID). The Windows app has its own
// destinova:// address instead (see app/windows/installer.iss), which the website offers.
import { readFileSync } from 'node:fs';

// The normal app and the test app (its own app ID, see app/android/app/build.gradle.kts). Both are signed with the
// same key; each one only asks for its own site's links (the AndroidManifest's linkHost). The app was
// com.falcum.destinova until Dec 2026: kept for the copies still installed under that id.
export const ANDROID_PACKAGES = ['com.destinovacall.app', 'com.destinovacall.app.test', 'com.falcum.destinova', 'com.falcum.destinova.test'];
export const IOS_BUNDLE_ID = 'com.destinovacall.app';
export const LINK_PATHS = ['/invite/*', '/add/*'];

/** "ab:cd:…" or "ABCD…" (64 hex digits) as Android writes it: "AB:CD:…"; null when it isn't one. */
export function fingerprintOf(value) {
  const hex = String(value ?? '').replace(/[^0-9a-f]/gi, '').toUpperCase();
  return hex.length === 64 ? hex.match(/../g).join(':') : null;
}

/**
 * Adds the two files. [androidCerts]: SHA-256 fingerprints given in the settings (ANDROID_CERT_SHA256). [androidCertFile]:
 * a file the Android build leaves next to the APK with its key's fingerprint (read on each request, as a new app build
 * can put it there while the server runs). [appleTeamId]: the Apple developer team (APPLE_TEAM_ID or APNS_TEAM_ID).
 */
export function appLinkRoutes(app, { androidCerts = [], androidCertFile = null, appleTeamId = null } = {}) {
  const fingerprints = () => {
    const given = [...androidCerts];
    if (androidCertFile) {
      try { given.push(...readFileSync(androidCertFile, 'utf8').split(/[\s,]+/)); } catch {}
    }
    return [...new Set(given.map(fingerprintOf).filter(Boolean))];
  };

  app.get('/.well-known/assetlinks.json', (_req, res) => {
    const certs = fingerprints();
    res.set('cache-control', 'public, max-age=3600').json(certs.length
      ? ANDROID_PACKAGES.map(name => ({
        relation: ['delegate_permission/common.handle_all_urls'],
        target: { namespace: 'android_app', package_name: name, sha256_cert_fingerprints: certs },
      }))
      : []);
  });

  // Served as JSON without a redirect (Apple requires both). Older iPhones read "paths", newer ones "components".
  app.get(['/.well-known/apple-app-site-association', '/apple-app-site-association'], (_req, res) => {
    const team = String(appleTeamId ?? '').trim();
    const appID = /^[A-Z0-9]{10}$/i.test(team) ? `${team.toUpperCase()}.${IOS_BUNDLE_ID}` : null;
    res.set('cache-control', 'public, max-age=3600').type('application/json').send(JSON.stringify({
      applinks: {
        apps: [],
        details: appID ? [{ appID, appIDs: [appID], paths: LINK_PATHS, components: LINK_PATHS.map(path => ({ '/': path })) }] : [],
      },
    }));
  });
}

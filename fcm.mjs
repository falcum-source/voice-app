// Optional Firebase HTTP v1 delivery. Only opaque routing data crosses FCM.
import { createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';

const endpoint = 'https://oauth2.googleapis.com/token';
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');

export function fcmSender(file, request = fetch) {
  if (!file) return null;
  const account = JSON.parse(readFileSync(file, 'utf8'));
  const key = createPrivateKey(account.private_key);
  const url = 'https://fcm.googleapis.com/v1/projects/' + encodeURIComponent(account.project_id) + '/messages:send';
  let cached, expires = 0, pending;
  async function authorize() {
    const iat = Math.floor(Date.now() / 1000);
    const claims = { iss: account.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: endpoint, iat, exp: iat + 3600 };
    const input = encode({ alg: 'RS256', typ: 'JWT' }) + '.' + encode(claims);
    const assertion = input + '.' + sign('sha256', Buffer.from(input), key).toString('base64url');
    const response = await request(endpoint, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }) });
    if (!response.ok) throw new Error('FCM authorization failed');
    const result = await response.json();
    if (!result.access_token) throw new Error('Missing FCM access token');
    expires = (iat + result.expires_in - 60) * 1000;
    cached = result.access_token;
  }
  return async (token, data) => {
    if (!cached || Date.now() >= expires) await (pending ??= authorize().finally(() => { pending = null; }));
    const android = { priority: data.read ? 'NORMAL' : 'HIGH', ttl: data.call ? '25s' : data.kind === 'match' ? '20s' : '3600s' };
    const response = await request(url, { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
      headers: { authorization: 'Bearer ' + cached, 'content-type': 'application/json' },
      body: JSON.stringify({ message: { token, data, android } }) });
    if (response.status === 401) cached = null;
    const result = await response.json();
    if (result.error?.details?.some(d => d.errorCode === 'UNREGISTERED')) return 'gone';
    if (!response.ok) throw new Error('FCM delivery failed (' + response.status + ')');
    return 'sent';
  };
}

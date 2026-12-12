// Checking purchases made through Apple's in-app purchases (StoreKit 2). Each purchase comes as a JWS (a signed JSON
// web token) that Apple signs: its header carries the certificate chain (x5c), which must end in Apple's root
// certificate (apple-root-ca-g3.pem, Apple Root CA - G3), with Apple's App Store signing marks on the signing
// certificate and the one above it. Nothing needs a key of ours: the signature alone shows Apple made it.
//
// The app sends the JWS after a purchase (and after "Restore purchases"); Apple also sends its own notices
// (App Store Server Notifications V2: renewals, refunds, expiries) to POST /api/apple/notifications, each a JWS
// holding the transaction's JWS.
import { readFileSync } from 'node:fs';
import { X509Certificate, verify as verifySignature } from 'node:crypto';

export const APPLE_ROOT = new X509Certificate(readFileSync(new URL('./apple-root-ca-g3.pem', import.meta.url)));

// The marks (certificate extension OIDs) Apple puts on its App Store receipt signing certificate (1.2.840.113635.100.6.11.1)
// and on the intermediate above it (1.2.840.113635.100.6.2.1), as they're written inside a certificate. Other
// certificates under Apple's root (a developer's own, say) don't have them, so they can't pass off a purchase.
const LEAF_MARK = Buffer.from('060a2a864886f76364060b01', 'hex');
const INTERMEDIATE_MARK = Buffer.from('060a2a864886f76364060201', 'hex');

const fromBase64Url = s => Buffer.from(String(s).replace(/-/g, '+').replace(/_/g, '/'), 'base64');

/**
 * The payload of a JWS signed by the App Store, or throws when it isn't one. `root` is the certificate the chain must
 * end in (Apple's; tests pass their own).
 */
export function verifyAppleJws(jws, { root = APPLE_ROOT, at = Date.now() } = {}) {
  const parts = String(jws ?? '').split('.');
  if (parts.length !== 3) throw new Error('Not a signed purchase.');
  const [headerPart, payloadPart, signaturePart] = parts;
  let header, payload;
  try {
    header = JSON.parse(fromBase64Url(headerPart).toString('utf8'));
    payload = JSON.parse(fromBase64Url(payloadPart).toString('utf8'));
  } catch {
    throw new Error('Not a signed purchase.');
  }
  if (header.alg !== 'ES256' || !Array.isArray(header.x5c) || header.x5c.length !== 3) throw new Error('Not signed by Apple.');
  const [leaf, intermediate, top] = header.x5c.map(c => new X509Certificate(Buffer.from(c, 'base64')));
  if (!top.raw.equals(root.raw)) throw new Error('Not signed by Apple.');
  if (!intermediate.verify(root.publicKey) || !leaf.verify(intermediate.publicKey)) throw new Error('Not signed by Apple.');
  if (!leaf.raw.includes(LEAF_MARK) || !intermediate.raw.includes(INTERMEDIATE_MARK)) throw new Error('Not signed by Apple.');
  // The certificates were good when it was signed (Apple's own check: at the signing time, else now).
  const when = Number(payload.signedDate) || at;
  for (const cert of [leaf, intermediate]) {
    if (when < Date.parse(cert.validFrom) || when > Date.parse(cert.validTo)) throw new Error('Apple\'s certificate has expired.');
  }
  const signed = Buffer.from(`${headerPart}.${payloadPart}`);
  const ok = verifySignature('sha256', signed, { key: leaf.publicKey, dsaEncoding: 'ieee-p1363' }, fromBase64Url(signaturePart));
  if (!ok) throw new Error('Not signed by Apple.');
  return payload;
}

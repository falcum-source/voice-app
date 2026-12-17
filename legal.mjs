// The privacy policy (/privacy), terms of use (/terms) and support page (/support): plain pages anyone can open, without the app, as app stores
// and the law (GDPR, and the EU Digital Services Act for platforms where people share content) ask for.
//
// Who runs the service goes in the .env file, and none of it has to be personal:
// - LEGAL_EMAIL (needed): an address for privacy questions and reports, e.g. a mailbox on the site's own domain.
//   Until it is set, the pages show it missing in red.
// - LEGAL_NAME (optional): a business or project name; without it the pages say "Destinova".
// - LEGAL_ADDRESS (optional): a postal address, e.g. a business address; left out when not set.
// - LEGAL_NUMBER (optional): the business's registration number, e.g. a Belgian enterprise number (KBO/BCE, which is
//   also the VAT number: "BE 0123.456.789"), which Belgian law asks a business's website to show.
export const LEGAL_UPDATED = '12 December 2026';

const escape = value => String(value).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

export function legalPages({ name, address, email, number } = {}) {
  const missing = what => `<mark>[${what} not set yet]</mark>`;
  const who = name ? escape(name) : 'Destinova';
  const where = `${address ? `, ${escape(address)}` : ''}${number ? ` (enterprise number ${escape(number)})` : ''}`;
  const mail = email ? `<a href="mailto:${escape(email)}">${escape(email)}</a>` : missing('LEGAL_EMAIL');

  const page = (title, body) => `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title} · Destinova</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; background: #0f1115; color: #e6e8ec; font: 16px/1.6 system-ui, -apple-system, Segoe UI, Roboto, sans-serif; }
  main { max-width: 760px; margin: 0 auto; padding: 32px 20px 64px; }
  h1 { font-size: 30px; margin: 0 0 4px; }
  h2 { font-size: 20px; margin: 32px 0 8px; }
  p, li { color: #c9cdd4; }
  a { color: #7cc4ff; }
  .muted { color: #8b919b; font-size: 14px; }
  mark { background: #5a1d1d; color: #ffb4b4; padding: 0 4px; border-radius: 4px; }
  nav { margin-bottom: 24px; font-size: 14px; }
  table { border-collapse: collapse; width: 100%; font-size: 14px; }
  td, th { border: 1px solid #2a2f38; padding: 6px 8px; text-align: left; vertical-align: top; }
</style>
</head>
<body><main>
<nav><a href="/">Destinova</a> · <a href="/privacy">Privacy policy</a> · <a href="/terms">Terms of use</a></nav>
${body}
</main></body>
</html>`;

  const privacy = page('Privacy policy', `
<h1>Privacy policy</h1>
<p class="muted">Last updated: ${LEGAL_UPDATED}</p>
<p>Destinova is a voice and text chat app for gamers, on the web, Android, iOS and Windows. This policy explains what
personal data we use, why, for how long, who else handles it, and the rights you have. It is written to meet the EU
General Data Protection Regulation (GDPR) and similar laws.</p>

<h2>1. Who is responsible</h2>
<p>The controller of your personal data is ${who}${where}. Contact for anything about privacy, including using your
rights: ${mail}.</p>

<h2>2. What we use, and why</h2>
<table>
<tr><th>Data</th><th>Why</th><th>Legal basis (GDPR art. 6)</th></tr>
<tr><td>Email address, username, password (stored only as a salted scrypt hash)</td><td>Your account: signing in, sign-up
and password reset codes</td><td>Contract (b)</td></tr>
<tr><td>Profile picture, status (online / do not disturb / offline), when you were last active</td><td>Showing you to
the people you chat with</td><td>Contract (b)</td></tr>
<tr><td>Servers, rooms, text channels, friends, group chats and who is in them, roles, blocks</td><td>Running the
service as you use it</td><td>Contract (b)</td></tr>
<tr><td>Messages, pictures and reactions in servers' text channels</td><td>Delivering them to the server's members and
keeping the history</td><td>Contract (b)</td></tr>
<tr><td>Messages and pictures in direct messages and group chats</td><td>Delivering them. They are end-to-end encrypted
(see section 4): we store them only in a form we cannot read</td><td>Contract (b)</td></tr>
<tr><td>Your encryption keys: a public key, and your private key locked with your password</td><td>End-to-end
encryption</td><td>Contract (b)</td></tr>
<tr><td>Who reacted, who has read up to where, who is typing, when messages were sent</td><td>Showing reactions,
"Seen", typing and times</td><td>Contract (b)</td></tr>
<tr><td>Voice: your voice while you are in a voice room or call</td><td>Carrying it live to the others. Voice is
<strong>never recorded or stored</strong></td><td>Contract (b)</td></tr>
<tr><td>Web addresses in messages (also in encrypted chats, when the app shows a link preview)</td><td>Our server fetches
the page to show a link preview, so the website doesn't see your IP address. Previews are kept in memory for a few
hours, not stored</td><td>Contract (b)</td></tr>
<tr><td>Reports you make or that are made about you, with the reason chosen, a copy of the reported message or
picture, any screenshots the reporter adds, and any suspension of your account and its reason. When a message is
reported because a child may be at risk, every picture and video in it is kept with the report, and so is the reported
person's email address, even if they delete the message or their account. When someone is
reported, our team can look at the reports about them and their recent messages in servers (not their end-to-end
encrypted messages, which we cannot read)</td><td>Keeping the community safe, handling illegal content</td>
<td>Legitimate interest (f) and legal obligation (c)</td></tr>
<tr><td>Pictures that are not end-to-end encrypted (profile pictures, pictures in server channels)</td><td>Checked
automatically when sent, on our own server, for sexual content: clearly sexual pictures are refused, borderline ones
are sent and shown to a person on our team to check. Nothing is sent to anyone else for this, and the check makes no
other decision about you</td><td>Legitimate interest (f): protecting users, many of them young</td></tr>
<tr><td>IP address, kept in memory only, for at most an hour</td><td>Limiting sign-in attempts to stop password guessing
and abuse</td><td>Legitimate interest (f)</td></tr>
<tr><td>Which days you used Destinova and whether you joined voice that day, kept 31 days; after that only totals
(how many people per day), with nobody's name</td><td>Counting how many people use Destinova, to plan the server and see
how it grows</td><td>Legitimate interest (f)</td></tr>
<tr><td>When you accepted these terms</td><td>Proof of agreement</td><td>Legitimate interest (f)</td></tr>
</table>
<p>We do not sell your data, show ads, use your data for profiling or train AI on it, and we do not use tracking
cookies or third-party analytics. The app stores only what it needs on your device (your sign-in, your encryption key, settings and
recently opened chats); this is strictly necessary for the service, so no cookie consent is needed.</p>

<h2>3. Who else handles it</h2>
<p>Only service providers that help us run Destinova, under data processing agreements, and only for that:</p>
<ul>
<li><strong>Hosting</strong> (Hetzner, in Finland, EU): runs our server, which stores the database and its backups and
also carries voice, video and shared screens between people in a voice room or call (with open-source LiveKit software
on our own server). Calls are not recorded. Hetzner keeps daily copies of the server for backup.</li>
<li><strong>Email</strong> (our mail host): sends sign-up and password reset codes to your address.</li>
</ul>
<p>We may disclose data when the law requires it (for example a valid order from a court or authority), and only what
is asked for. End-to-end encrypted messages cannot be disclosed in readable form, as we cannot read them.</p>

<h2>4. End-to-end encryption</h2>
<p>Direct messages and group chats are end-to-end encrypted: messages and pictures are locked on your device with a key
that only the people in the conversation have, so our server, our hosting provider and anyone who obtains a copy of
the database see only scrambled data. Your private key is stored on our server only locked with a key made from your
password on your device. Some information is still visible to us, because the service needs it: who is in a
conversation, when messages are sent, reactions, the size of pictures, and web addresses the app asks a link preview
for. If you reset a forgotten password, messages
encrypted before can no longer be opened on your account. Text channels in servers are not end-to-end encrypted.</p>

<h2>5. How long we keep it</h2>
<ul>
<li>Your account and what you shared: until you delete it, or delete the account. Deleting your account (Settings → Your
account → Delete account) closes it at once: you are signed out everywhere and get no more notifications. 7 days later
it is deleted for good: your profile, your messages, pictures and reactions, your memberships, and the servers you own.
Signing in again within those 7 days cancels the deletion and brings everything back as it was.</li>
<li>A message or picture you delete for everyone is erased at once.</li>
<li>Pictures uploaded but never sent: 1 day. Sign-up and reset codes: 15 minutes. Sign-ins: 90 days without use.</li>
<li>Backups of the database: up to 14 days, after which deleted data is gone from them too.</li>
<li>Reports and the copies kept with them: until they are handled, and then as long as needed for safety or legal
reasons, at most 1 year unless required longer by law. A suspension is kept while it lasts.</li>
<li>Reports that a child may be at risk, with the pictures, videos and email address kept with them: as long as the
police or a court may need them for an investigation. They are passed on only to the police or Child Focus, Belgium's
hotline for child sexual abuse material.</li>
</ul>

<h2>6. Your rights</h2>
<p>You have the right to access your data and receive a copy (Settings → Privacy &amp; Security → Download your data), to
correct it, to have it erased (delete your account), to restrict or object to its use, and to data portability. To use
any of them, or if something else is wrong, contact ${mail}. We answer within one month. You also have the right to
complain to a data protection authority, in particular in the country where you live or work.</p>

<h2>7. Children</h2>
<p>Destinova is not for children under 13. Where the law of your country sets a higher age to agree to this yourself
(up to 16 in parts of the EU), you need your parent's or guardian's permission until that age. If you believe a child
under 13 has an account, contact us and we will delete it.</p>

<h2>8. Security</h2>
<p>All connections use HTTPS (TLS). Passwords are stored as salted hashes, sign-ins as hashed tokens, and direct
messages are end-to-end encrypted. If a data breach is likely to put your rights at risk, we will tell you and the
authority as the law requires.</p>

<h2>9. Changes</h2>
<p>We will update this policy when the service changes, with a new date above, and tell you in the app about important
changes.</p>
`);

  const terms = page('Terms of use', `
<h1>Terms of use</h1>
<p class="muted">Last updated: ${LEGAL_UPDATED}</p>
<p>These terms are the agreement between you and ${who}${where} ("we"), the provider of Destinova. By creating an
account you accept them, together with the <a href="/privacy">privacy policy</a>. Contact: ${mail}.</p>

<h2>1. Who can use Destinova</h2>
<p>You must be at least 13 years old. If the law where you live sets a higher age to accept these terms yourself, you
need your parent's or guardian's permission until that age. You need one account per person, and you are responsible
for keeping your password secret and for what happens on your account.</p>

<h2>2. Community rules</h2>
<p>Do not use Destinova to:</p>
<ul>
<li>harass, bully, threaten or dox anyone, or encourage violence or self-harm;</li>
<li>share graphic violence or gore;</li>
<li>post hate speech or attack people for who they are;</li>
<li>share sexual content, and never any sexual content involving minors (which we report to the authorities);</li>
<li>share anything illegal, including terrorist content, or content that infringes others' rights such as copyright;</li>
<li>spam, scam, impersonate others, spread malware or phishing links;</li>
<li>break, overload or get around the security of the service, or access other people's accounts.</li>
</ul>

<h2>3. Your content</h2>
<p>What you send stays yours. You give us only the permission we need to store it and deliver it to the people you send
it to, for as long as it is on the service. You confirm you have the right to share it.</p>

<h2>4. Reporting and moderation</h2>
<p>Anyone can block or report someone from their profile card, and report a message by holding or right-clicking it;
you can see what came of your reports in Settings → Privacy &amp; Security. Server owners and moderators can delete
messages, remove and ban members in their servers. Pictures that are not end-to-end encrypted are checked
automatically, and clearly sexual ones are refused. A message with pictures or videos that is reported because a
child may be at risk is hidden for everyone at once, before an admin looks at it. You can also report illegal content
to us at ${mail}: say what the content is, where
it is, and why you believe it is illegal. We handle reports carefully and without delay. If we remove content or
restrict an account, we tell the person concerned why, unless the law forbids it, and they can contest the decision by
replying to ${mail}; a person reviews it. Because direct messages are end-to-end encrypted, we can only see such messages
if someone in the conversation sends them to us with a report (the message itself, or screenshots).</p>
<p>Single point of contact for authorities and users under the EU Digital Services Act: ${mail} (in English).</p>

<h2>5. Ending your account</h2>
<p>You can delete your account at any time in Settings. We may remove content, and suspend an account for a time or for
good (a ban), when it seriously or repeatedly breaks these terms or the law, after a warning where reasonable; threats,
and anything sexual involving minors, lead to a ban straight away. Someone suspended is told why and until when when they
try to sign in, and can contest it at ${mail}.</p>

<h2>6. The service</h2>
<p>Destinova is free. We work to keep it running, but cannot promise it is always available or without faults, and we
may change or stop features. If we stop the service entirely, we will tell you in advance where possible so you can
download your data.</p>

<h2>7. Liability</h2>
<p>We are not liable for content other people send, or for losses that were not foreseeable. Nothing in these terms
limits liability that cannot be limited by law, such as for intent or gross negligence, or your rights as a consumer.</p>

<h2>8. Changes and law</h2>
<p>We may update these terms; we will tell you in the app about important changes before they apply. The law of the
country where we are established applies, without taking away the protection that the mandatory consumer law of the
country where you live gives you. EU consumers can also use the courts of their own country.</p>
`);

  // The App Store asks for a support page with a way to reach us (its Support URL).
  const support = page('Support', `
<h1>Support</h1>
<p>Need help with Destinova, found a bug, or have an idea? Here is how to reach us.</p>

<h2>Contact</h2>
<p>Write to ${mail}. We usually answer within a few days, in English.</p>

<h2>Common questions</h2>
<ul>
<li><b>My game goes quiet when I join a call.</b> Check that game audio mode is on in Settings → Voice &amp; audio on your
phone (it is on by default). Headphones are recommended, so your friends don't hear your game.</li>
<li><b>I forgot my password.</b> Tap "Forgot password?" on the sign-in screen and we email you a code.</li>
<li><b>Someone is bothering me.</b> Open their profile card to block or report them, or hold a message to report it.
Server owners can remove and ban members.</li>
<li><b>I want to delete my account.</b> Settings → Your account → Delete account. Settings → Privacy &amp; Security →
Download your data gives you a copy of everything first.</li>
<li><b>I deleted my account by mistake.</b> Sign in again within 7 days: the deletion is cancelled and everything is back
as it was. Can't sign in? Email ${mail} from the address you signed up with.</li>
</ul>
`);

  return { privacy, terms, support };
}

export function legalRoutes(app, details) {
  const pages = legalPages(details);
  for (const path of ['privacy', 'terms', 'support']) {
    app.get(`/${path}`, (_req, res) => res.type('html').set('cache-control', 'no-cache').send(pages[path]));
  }
}

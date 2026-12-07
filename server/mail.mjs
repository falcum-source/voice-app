// Sends the app's emails (sign-up and password-reset codes) through an ordinary mailbox over SMTP, for example
// noreply@destinovacall.com at Hostinger. Without SMTP settings the server runs without email: sign-up then needs
// no code and password reset is unavailable.
import { appendFileSync } from 'node:fs';
import nodemailer from 'nodemailer';

const escape = value => String(value).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

export function mailer(env) {
  // For tests only: write each email to a file instead of sending it.
  if (env.MAIL_OUTBOX_FILE) {
    return { ready: true, send: async message => { appendFileSync(env.MAIL_OUTBOX_FILE, JSON.stringify(message) + '\n'); } };
  }
  const user = env.SMTP_USER?.trim();
  const pass = env.SMTP_PASS?.trim();
  if (!user || !pass) return { ready: false, send: async () => { throw new Error('Email is not set up on this server.'); } };
  const port = Number(env.SMTP_PORT) || 465;
  const transport = nodemailer.createTransport({
    host: env.SMTP_HOST?.trim() || 'smtp.hostinger.com',
    port,
    secure: port === 465,
    auth: { user, pass },
    connectionTimeout: 10000,
  });
  const from = env.MAIL_FROM?.trim() || `Destinova <${user}>`;
  return { ready: true, send: message => transport.sendMail({ from, ...message }) };
}

/// A short email with one code in it.
export function codeEmail({ to, subject, heading, code, note }) {
  const text = `${heading}\n\nYour code: ${code}\n\n${note}\n\n— Destinova`;
  const html = `<!doctype html><html><body style="margin:0;background:#111215;font-family:Arial,Helvetica,sans-serif;color:#f5f6f7">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#111215;padding:32px 12px"><tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:440px;background:#191b20;border-radius:16px;padding:32px">
<tr><td style="font-size:20px;font-weight:700;color:#c9f569;padding-bottom:16px">Destinova</td></tr>
<tr><td style="font-size:16px;line-height:1.5;padding-bottom:20px">${escape(heading)}</td></tr>
<tr><td align="center" style="padding-bottom:20px"><div style="display:inline-block;background:#c9f569;color:#182509;font-size:32px;font-weight:800;letter-spacing:8px;padding:14px 24px;border-radius:12px">${escape(code)}</div></td></tr>
<tr><td style="font-size:13px;line-height:1.5;color:#b6bbc5">${escape(note)}</td></tr>
</table></td></tr></table></body></html>`;
  return { to, subject, text, html };
}

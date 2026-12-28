// Feed a new, unique store review password through stdin. Only the server-side hash goes to stdout.
import { randomBytes, scryptSync } from 'node:crypto';
if (process.stdin.isTTY) throw new Error('Provide the password over standard input from a password manager.');
let password = '';
process.stdin.setEncoding('utf8');
for await (const chunk of process.stdin) password += chunk;
password = password.replace(/\r?\n$/, '');
if (password.length < 20 || password.length > 200 || /[\r\n]/.test(password)) {
  throw new Error('Use a unique 20–200 character password on one line.');
}
const salt = randomBytes(16);
const key = scryptSync(password, salt, 64);
console.log(['scrypt', salt.toString('base64url'), key.toString('base64url')].join('$'));

// Store reviewers have no mailbox. Never ship a shared password or password hash with a build.
// Keep disabled entries so an existing database also retires their credentials on restart.
export const REVIEW_ACCOUNT = { username: 'applereview', email: 'applereview@review.invalid' };
export const MICROSOFT_REVIEW_ACCOUNT = { username: 'msreview', email: 'msreview@review.invalid' };

export const GOOGLE_REVIEW_ACCOUNT = { username: 'googlereview', email: 'googlereview@review.invalid' };

export function reviewAccounts(env) {
  function configure(account, name) {
    const password = env[name]?.trim();
    if (password && !/^scrypt\$[\w-]{22}\$[\w-]{86}$/.test(password)) throw new Error('Invalid hash for ' + name);
    return { ...account, password: password || null };
  }
  return [
    configure(REVIEW_ACCOUNT, 'APPLE_REVIEW_HASH'),
    configure(MICROSOFT_REVIEW_ACCOUNT, 'MICROSOFT_REVIEW_HASH'),
    configure(GOOGLE_REVIEW_ACCOUNT, 'GOOGLE_REVIEW_HASH'),
  ];
}

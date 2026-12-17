// The app review account: the one account made without an email address. Apple (and Google) need a sign-in to
// review the app, so every server makes this account when it starts, if no one has that name yet. Its email is a
// placeholder that can't get mail (.invalid), so no code is sent for it and its password can't be reset by email.
// Only the password's hash is kept here; the password itself goes in App Store Connect's review information.
export const REVIEW_ACCOUNT = {
  username: 'applereview',
  email: 'applereview@review.invalid',
  password: 'scrypt$_Hri4kB0w9rHju6CLomGJA$l3KIacnquPe8vFkE4h_HE41mpXEfnpjXgySRqNzQZqK9fsnjVimvn0N-vCwiPoKcVD3cY_oAbzssKGK0LR2bJw',
};

// The same for Microsoft's testers (the Microsoft Store), so each store has its own sign-in; its password goes in
// Partner Center (the submission's Additional Testing Information → Credentials).
export const MICROSOFT_REVIEW_ACCOUNT = {
  username: 'msreview',
  email: 'msreview@review.invalid',
  password: 'scrypt$iIaPnmHbPMxjOdGRSNAkPQ$5d7f8WwRhcHVsrmZiU4jse4JmzTmrhsLiQuMtJQK9fhAv7QIygE2PVffO8i8S5TFfU3-kuYlrEFdg9NAipr6Gg',
};

// The same for Google Play's reviewers; its password goes in Play Console (App content → App access).
export const GOOGLE_REVIEW_ACCOUNT = {
  username: 'googlereview',
  email: 'googlereview@review.invalid',
  password: 'scrypt$VMUsLSTPfoMWnOEfDbutAg$hp2-Ll8SrGy-uFhHKrl2-1lSB9G4K6YuJMi5sO_fXoqYAp2qa0E6kq1UkkFIY3oH-aIfwpZK7q0exRDMtQiRFw',
};

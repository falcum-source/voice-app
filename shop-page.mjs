import { swatches } from './shop-swatches.mjs';
import { MEMBERSHIP, SUPPORTER } from './shop.mjs';

const escape = value => String(value).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const euros = cents => '€' + (cents / 100).toFixed(2);
const styleName = id => escape(swatches[id]?.name ?? id.replace(/[-_]/g, ' ').replace(/^./, c => c.toUpperCase()));

export function shopPage(view, at, email, showSupporter = false) {
  const cards = view.ids.filter(id => view.forSale(id, at)).map(id => `
    <li class="card">
      <span class="swatch" style="--colors: ${swatches[id]?.palette || '#a4ca53, #202a1a'}" aria-hidden="true"></span>
      <span>${styleName(id)}</span>
      <strong>${euros(view.entry(id).price ?? view.prices.style)}</strong>
    </li>`);
  const bundles = [];
  for (const bundle of view.bundles) {
    if (!view.bundleForSale(bundle.id, at)) continue;
    const ids = view.bundleNow(bundle.id);
    // Omit the entire pack if listing its exact contents would reveal a private style.
    if (!ids.length || ids.some(id => !view.known(id) || view.hidden(id) || view.beta(id))) continue;
    bundles.push(`
      <article class="card">
        <h3>${escape(bundle.name)} <strong>${euros(bundle.price ?? view.prices.bundle)}</strong></h3>
        <p>${ids.map(styleName).join(' · ')}</p>
      </article>`);
  }

  const plan = ({ name, days, price, perks }) => `<section class="plan" id="${name.toLowerCase()}">
        <h2>${name}</h2>
        <div class="card">
          <h3>${days} days of access <strong>${euros(price)}</strong></h3>
          <p>One payment on the web or Windows. Access ends after ${days} days with no automatic renewal.</p>
          <ul>${perks.map(perk => `<li>${escape(perk)}</li>`).join('')}</ul>
        </div>
      </section>`;
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Destinova shop — Profile cards, bundles and plans</title>
  <meta name="description" content="Browse Destinova profile card styles, bundle contents and streaming benefits. See web prices, refund information and support.">
  <link rel="canonical" href="https://destinovacall.com/shop">
  <link rel="icon" href="/favicon.png">
  <link rel="stylesheet" href="/site.css">
  <link rel="stylesheet" href="/public.css">
  <link rel="stylesheet" href="/features.css">
  <link rel="stylesheet" href="/shop.css">
  <script src="/public.js" defer></script>
</head>
<body>
  <a class="skip" href="#main">Skip to content</a>
  <header>
    <div class="wrap">
      <a class="brand" href="/"><img src="/icons/Icon-192.png" alt="">Destinova</a>
      <nav aria-label="Main">
        <a class="link" href="/features">Features</a>
        <a class="link" href="/download">Download</a>
        <a class="btn small ghost" id="open" href="/app">Sign in</a>
      </nav>
    </div>
  </header>
  <main id="main">
    <div class="page-head">
      <div class="wrap">
        <span class="eyebrow">Preview only · Checkout disabled</span>
        <h1>Destinova shop</h1>
        <p class="lead">Personalize your profile card or upgrade your streams. All products are digital and linked to your Destinova account. Web prices are in euros (EUR).</p>
        <nav class="jump" aria-label="Shop">
          <a href="#cards">Individual cards</a>
          <a href="#bundles">Bundles</a>
          ${showSupporter ? '<a href="#supporter">Supporter</a>' : ''}
          <a href="#streamer">Streamer</a>
          <a href="#refunds">Refunds &amp; support</a>
        </nav>
      </div>
    </div>
    <div class="wrap">
      <section id="cards">
        <h2>Individual cards</h2>
        <p class="sub">Each style changes the look of your profile card. Buy a style once and keep it for good.</p>
        ${cards.length ? `<ul class="styles">${cards.join('')}</ul>` : '<p>No individual styles are currently listed.</p>'}
      </section>
      <section id="bundles">
        <h2>Card bundles</h2>
        <p class="sub">One payment permanently unlocks every style listed in the pack.</p>
        ${bundles.length ? `<div class="grid">${bundles.join('')}</div>` : '<p>No bundles are currently listed.</p>'}
      </section>
      ${showSupporter ? plan(SUPPORTER) : ''}
      ${plan(MEMBERSHIP)}
      <section id="refunds">
        <h2>Refunds &amp; support</h2>
        <p>To request a refund for a web purchase, <a href="/support">contact Destinova support</a>${email ? ` or email <a href="mailto:${escape(email)}">${escape(email)}</a>` : ''}.
        Include your order reference, purchase date and the reason for your request. Please leave out payment card details.</p>
        <p>A full refund removes access granted by that purchase. A partial refund leaves access unchanged.
        For purchases through Apple or Google Play, request a refund through the store that billed you.</p>
      </section>
    </div>
  </main>
  <footer>
    <div class="wrap">
      <span>© <span id="year">${new Date(at).getFullYear()}</span> Destinova</span>
      <nav aria-label="Footer">
        <a href="/features">Features</a>
        <a href="/download">Download</a>
        <a href="/support">Support</a>
        <a href="/privacy">Privacy policy</a>
        <a href="/terms">Terms of use</a>
      </nav>
    </div>
  </footer>
</body>
</html>`;
}

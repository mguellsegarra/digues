// i.digues.me: Digues on iPhone opens these links itself (Universal Links). Anyone who reaches the page gets the
// same invite on i.delta.chat, which other apps open. The invite stays in the fragment, so it never reaches us.
// The icon, the Minai and the fonts are static assets in public/, served before this worker runs.

import { STRINGS } from "./strings.js";
import { APP_ID, DOWNLOADS, GET, capName, device, escapeAttr, pickLang } from "./invite.js";

const AASA = JSON.stringify({ applinks: { details: [{ appIDs: [APP_ID], components: [{ "/": "/*" }] }] } });

// The invite sits in the fragment, so link previews can only show the generic invite, in the fetcher's language.
const page = (lang) => {
    const t = STRINGS[lang];
    const title = escapeAttr(t.title_no_name);
    const description = escapeAttr(t.body);
    return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<meta name="theme-color" content="#FAFAFB" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#111113" media="(prefers-color-scheme: dark)">
<title>${escapeAttr(t.page_title)}</title>
<meta name="description" content="${description}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Digues">
<meta property="og:title" content="${title}">
<meta property="og:description" content="${description}">
<meta property="og:url" content="https://i.digues.me/">
<meta property="og:image" content="https://i.digues.me/og.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="Digues">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" type="image/png" href="/icon.png">
<link rel="preload" href="/dm-sans-latin.woff2" as="font" type="font/woff2" crossorigin>
<style>
@font-face {
  font-family: 'DM Sans'; font-style: normal; font-weight: 400 700; font-display: optional;
  src: url('/dm-sans-latin-ext.woff2') format('woff2-variations');
  unicode-range: U+0100-02BA, U+02BD-02C5, U+02C7-02CC, U+02CE-02D7, U+02DD-02FF, U+0304, U+0308, U+0329, U+1D00-1DBF, U+1E00-1E9F, U+1EF2-1EFF, U+2020, U+20A0-20AB, U+20AD-20C0, U+2113, U+2C60-2C7F, U+A720-A7FF;
}
@font-face {
  font-family: 'DM Sans'; font-style: normal; font-weight: 400 700; font-display: optional;
  src: url('/dm-sans-latin.woff2') format('woff2-variations');
  unicode-range: U+0000-00FF, U+0131, U+0152-0153, U+02BB-02BC, U+02C6, U+02DA, U+02DC, U+0304, U+0308, U+0329, U+2000-206F, U+20AC, U+2122, U+2191, U+2193, U+2212, U+2215, U+FEFF, U+FFFD;
}
@font-face {
  font-family: 'DM Sans Fallback'; src: local('Helvetica Neue'), local('Arial');
  size-adjust: 101%; ascent-override: 98%; descent-override: 24%; line-gap-override: 0%;
}
:root {
  color-scheme: light dark;
  --bg: #FAFAFB; --surface: #FFFFFF; --ink: #18181B; --ink-soft: #52525B; --border: #E4E4E7;
  --brand: #8B2FC9; --brand-hover: #7122A6; --brand-dark: #7122A6; --link-line: rgba(113, 34, 166, 0.35);
  --shadow-icon: 0 6px 18px rgba(24, 24, 27, 0.12);
  --sans: 'DM Sans', 'DM Sans Fallback', -apple-system, BlinkMacSystemFont, sans-serif;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #111113; --surface: #18181B; --ink: #F4F4F5; --ink-soft: #A1A1AA; --border: #27272A;
    --brand-dark: #C084FC; --link-line: rgba(192, 132, 252, 0.4);
    --shadow-icon: 0 6px 18px rgba(0, 0, 0, 0.45);
  }
}
* { box-sizing: border-box; margin: 0; padding: 0; }
[hidden] { display: none !important; }
html { -webkit-text-size-adjust: 100%; }
body {
  min-height: calc(100svh - 64px); display: flex; flex-direction: column; align-items: center; padding: 8px 24px 12px;
  background: var(--bg); color: var(--ink); font-family: var(--sans); font-size: 15px; line-height: 1.6;
  text-align: center; -webkit-font-smoothing: antialiased;
}
a:focus-visible { outline: 2px solid var(--brand); outline-offset: 2px; }
.brand {
  position: relative; z-index: 1; display: inline-flex; align-items: center; gap: 8px; min-height: 44px;
  color: var(--ink); font-size: 16px; font-weight: 700; letter-spacing: -0.015em; text-decoration: none;
}
.brand img { width: 28px; height: 28px; border-radius: 23.4%; box-shadow: var(--shadow-icon); display: block; }
/* A real background under the Minai: blending against the page canvas is unreliable across browsers. */
main {
  width: 100%; max-width: 400px; margin: auto 0; padding: 4px 0 6px; background: var(--bg);
  display: flex; flex-direction: column; align-items: center;
}
.minai {
  width: 76px; height: 104px; background: url('/minai-light.png') no-repeat center / contain; mix-blend-mode: multiply;
}
@media (prefers-color-scheme: dark) {
  /* The dark image's ground (#0D1117) is bluer than --bg; the contrast pulls it under so lighten hides it. */
  .minai { background-image: url('/minai-dark.png'); mix-blend-mode: lighten; filter: contrast(1.08); }
}
h1 {
  margin-top: 12px; font-size: 32px; font-weight: 700; letter-spacing: -0.03em; line-height: 1.1;
  text-wrap: balance; overflow-wrap: anywhere;
}
#body { margin-top: 12px; max-width: 36ch; font-size: 16.5px; line-height: 1.5; color: var(--ink-soft); text-wrap: balance; }
.actions { width: 100%; margin-top: 20px; display: flex; flex-direction: column; gap: 8px; }
.primary, .secondary {
  display: flex; align-items: center; justify-content: center; min-height: 48px; padding: 10px 20px;
  border-radius: 10px; border: 1px solid var(--brand); background: var(--brand); color: #FFFFFF;
  font-size: 16px; font-weight: 600; line-height: 1.25; text-decoration: none;
  transition: background-color 140ms ease, border-color 140ms ease, transform 120ms ease;
}
.primary:hover { background: var(--brand-hover); border-color: var(--brand-hover); }
.primary:active, .secondary:active { transform: translateY(1px); }
.secondary { background: var(--surface); border-color: var(--border); color: var(--ink); }
.secondary:hover { border-color: var(--ink-soft); }
#note { font-size: 13px; line-height: 1.5; color: var(--ink-soft); text-wrap: balance; }
/* The last choice is a text link until the page promotes it to .primary (redirect). */
#other.secondary {
  align-self: center; min-height: 44px; padding: 0 12px; border: 0; background: none;
  color: var(--brand-dark); font-size: 14.5px; font-weight: 500;
  text-decoration: underline; text-decoration-color: var(--link-line); text-underline-offset: 3px;
}
#other.secondary:hover { text-decoration-color: var(--brand-dark); }
footer { display: flex; flex-direction: column; align-items: center; }
footer > a {
  display: inline-flex; align-items: center; gap: 8px; min-height: 38px; padding: 0 12px;
  color: var(--brand-dark); font-size: 13px; font-weight: 500;
  text-decoration-color: var(--link-line); text-underline-offset: 3px;
}
.credit { display: flex; align-items: center; gap: 8px; min-height: 38px; color: var(--ink-soft); font-size: 13px; }
.credit img { width: 20px; height: 20px; display: block; }
.credit a { color: inherit; text-underline-offset: 3px; }
.credit a:hover { color: var(--ink); }
footer > a:hover { text-decoration-color: var(--brand-dark); }
/* shortcut: phones leave 64px for Safari's app banner (52px at the default text size); a page taller than Safari's
   view tucks the banner away. Revisit if the banner grows. */
@media (min-width: 780px) {
  body { min-height: 100svh; padding: 24px; }
  .minai { width: 109px; height: 149px; }
  h1 { font-size: 36px; }
}
</style>
</head>
<body>
<a class="brand" href="https://digues.me">
  <img src="/icon.png" alt="" width="28" height="28">
  <span>Digues</span>
</a>
<main>
  <div class="minai" aria-hidden="true"></div>
  <h1 id="title"></h1>
  <p id="body"></p>
  <div class="actions">
    <a id="app" class="primary" hidden></a>
    <a id="get" class="primary" href="${GET}"></a>
    <p id="note"></p>
    <a id="other" class="secondary" href="https://i.delta.chat/"></a>
  </div>
</main>
<footer>
  <p class="credit"><img src="/delta-chat.svg" alt="" width="20" height="20"><span id="credits"></span></p>
  <a href="https://digues.me">digues.me</a>
</footer>
<script>
const STRINGS = ${JSON.stringify(STRINGS)};
${device.toString()}
${capName.toString()}
const lang = [...navigator.languages, "en"].map((l) => (/^zh/i.test(l) ? "zh-Hans" : l.split("-")[0].toLowerCase()))
  .find((l) => STRINGS[l]);
const t = STRINGS[lang];
document.documentElement.lang = lang;
document.title = t.page_title;
const el = (id, text) => { const e = document.getElementById(id); e.textContent = text; return e; };
const hash = location.hash;
const params = new URLSearchParams(hash.slice(1));
const name = capName(params.get("n")) || capName(params.get("g"));
el("title", name ? t.title_name.replace("{name}", () => name) : t.title_no_name);
el("get", t.get);
el("note", t.get_note);
const CREDIT_LINKS = { "Delta Chat": "https://delta.chat", chatmail: "https://chatmail.at" };
for (const part of t.credits.split(/(Delta Chat|chatmail)/)) {
  const href = CREDIT_LINKS[part];
  document.getElementById("credits").append(href ? Object.assign(document.createElement("a"), { href, textContent: part }) : part);
}
const other = el("other", t.other);
const kind = device(navigator.userAgent, navigator.platform, navigator.maxTouchPoints);
if (hash.length > 1) {
  el("body", t.body);
  other.href = "https://i.delta.chat/" + hash;
  if (kind === "other") {
    document.getElementById("get").hidden = document.getElementById("note").hidden = true;
    other.className = "primary";
    other.textContent = t.android_open;
    location.replace(other.href);
  } else {
    // Built-in browsers of other apps never hand i.digues.me links to Digues, and the Mac app has no Universal Link;
    // the app's own scheme opens it on both.
    const app = el("app", t.open_app);
    app.href = "digues://invite" + hash;
    app.hidden = false;
    const get = document.getElementById("get");
    get.className = "secondary";
    if (kind === "mac") get.textContent = t.download_mac;
  }
} else {
  el("body", t.incomplete);
  other.hidden = document.getElementById("note").hidden = true;
}
</script>
</body>
</html>
`;
};

// Device detection needs the browser (an iPad asks for the desktop site), so get.digues.me redirects from a script.
const GET_PAGE = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Digues</title>
<script>
const DOWNLOADS = ${JSON.stringify(DOWNLOADS)};
${device.toString()}
location.replace(DOWNLOADS[device(navigator.userAgent, navigator.platform, navigator.maxTouchPoints)]);
</script>
</head>
<body><a href="${DOWNLOADS.other}">digues.me</a></body>
</html>
`;

const SECURITY = {
    "content-security-policy":
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    "referrer-policy": "no-referrer",
    "strict-transport-security": "max-age=31536000; includeSubDomains",
    "x-content-type-options": "nosniff",
};

export default {
    async fetch(request) {
        const { hostname, pathname } = new URL(request.url);
        if (request.method !== "GET" && request.method !== "HEAD") {
            return new Response(null, { status: 405, headers: { allow: "GET, HEAD", ...SECURITY } });
        }
        if (hostname === "get.digues.me") {
            return new Response(GET_PAGE, {
                headers: { "content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300", ...SECURITY },
            });
        }
        if (pathname === "/.well-known/apple-app-site-association") {
            return new Response(AASA, { headers: { "content-type": "application/json", ...SECURITY } });
        }
        return new Response(page(pickLang(request.headers.get("accept-language"), STRINGS)), {
            headers: {
                "content-type": "text/html; charset=utf-8",
                "cache-control": "public, max-age=300",
                vary: "accept-language",
                ...SECURITY,
            },
        });
    },
};

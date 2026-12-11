// i.digues.me: Digues on iPhone opens these links itself (Universal Links). Anyone who reaches the page gets the
// same invite on i.delta.chat, which other apps open. The invite stays in the fragment, so it never reaches us.

import { STRINGS } from "./strings.js";

export const APP_ID = "6626TRP9F2.dev.ondori.Digues";
export const TESTFLIGHT = "https://testflight.apple.com/join/54qKKrTZ";

const AASA = JSON.stringify({ applinks: { details: [{ appIDs: [APP_ID], components: [{ "/": "/*" }] }] } });

const PAGE = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Digues invite</title>
<style>
:root { color-scheme: light dark; --bg: #f2f2f7; --card: #fff; --text: #000; --muted: #6c6c70; --accent: #0a84ff; }
@media (prefers-color-scheme: dark) { :root { --bg: #000; --card: #1c1c1e; --text: #fff; --muted: #98989f; } }
* { box-sizing: border-box; }
body { margin: 0; min-height: 100vh; display: grid; place-items: center; padding: 16px;
  background: var(--bg); color: var(--text); font: 17px/1.4 -apple-system, system-ui, sans-serif; }
main { width: 100%; max-width: 400px; background: var(--card); border-radius: 20px; padding: 32px 24px; text-align: center; }
h1 { font-size: 24px; margin: 0 0 8px; }
p { color: var(--muted); margin: 0 0 24px; }
#note { font-size: 13px; margin: 8px 0 0; }
a { display: block; padding: 14px; border-radius: 14px; text-decoration: none; font-weight: 600; }
.primary { background: var(--accent); color: #fff; }
.secondary { color: var(--accent); margin-top: 8px; }
[hidden] { display: none; }
</style>
</head>
<body>
<main>
<h1 id="title"></h1>
<p id="body"></p>
<a id="app" class="primary" hidden></a>
<a id="get" class="primary" href="${TESTFLIGHT}"></a>
<p id="note"></p>
<a id="other" class="secondary" href="https://i.delta.chat/"></a>
</main>
<script>
const STRINGS = ${JSON.stringify(STRINGS)};
const lang = [...navigator.languages, "en"].map((l) => (/^zh/i.test(l) ? "zh-Hans" : l.split("-")[0].toLowerCase()))
  .find((l) => STRINGS[l]);
const t = STRINGS[lang];
document.documentElement.lang = lang;
document.title = t.page_title;
const el = (id, text) => { const e = document.getElementById(id); e.textContent = text; return e; };
const hash = location.hash;
const params = new URLSearchParams(hash.slice(1));
const name = params.get("n") || params.get("g");
el("title", name ? t.title_name.replace("{name}", () => name) : t.title_no_name);
el("get", t.get);
el("note", t.get_note);
const other = el("other", t.other);
if (hash.length > 1) {
  el("body", t.body);
  other.href = "https://i.delta.chat/" + hash;
  // Built-in browsers of other apps never hand i.digues.me links to Digues; its own scheme still opens it.
  if (/iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1)) {
    const app = el("app", t.open_app);
    app.href = "digues://invite" + hash;
    app.hidden = false;
    document.getElementById("get").className = "secondary";
  }
  if (/Android/i.test(navigator.userAgent)) {
    document.getElementById("get").hidden = document.getElementById("note").hidden = true;
    other.className = "primary";
    other.textContent = t.android_open;
    location.replace(other.href);
  }
} else {
  el("body", t.incomplete);
  other.hidden = document.getElementById("note").hidden = true;
}
</script>
</body>
</html>
`;

const SECURITY = {
    "content-security-policy":
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    "referrer-policy": "no-referrer",
    "x-content-type-options": "nosniff",
};

export default {
    async fetch(request) {
        const { pathname } = new URL(request.url);
        if (request.method !== "GET" && request.method !== "HEAD") return new Response(null, { status: 405 });
        if (pathname === "/.well-known/apple-app-site-association") {
            return new Response(AASA, { headers: { "content-type": "application/json", ...SECURITY } });
        }
        return new Response(PAGE, {
            headers: { "content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300", ...SECURITY },
        });
    },
};

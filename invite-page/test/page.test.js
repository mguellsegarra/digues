import { test } from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { APP_ID, DOWNLOADS, capName, device } from "../src/invite.js";

const get = (path, method = "GET") => worker.fetch(new Request(`https://i.digues.me${path}`, { method }));

test("serves the association file Apple fetches as JSON", async () => {
    const res = await get("/.well-known/apple-app-site-association");
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "application/json");
    const body = await res.json();
    assert.deepEqual(body.applinks.details[0].appIDs, [APP_ID]);
});

test("any other path is the invite page, which hands the fragment to i.delta.chat", async () => {
    const res = await get("/anything");
    assert.match(res.headers.get("content-type"), /text\/html/);
    const html = await res.text();
    assert.match(html, /"https:\/\/i\.delta\.chat\/" \+ hash/);
    assert.doesNotMatch(html, /innerHTML/);
});

test("refuses writes with an Allow header", async () => {
    const res = await get("/", "POST");
    assert.equal(res.status, 405);
    assert.equal(res.headers.get("allow"), "GET, HEAD");
    assert.equal(res.headers.get("strict-transport-security"), "max-age=31536000; includeSubDomains");
});

test("sets HSTS alongside existing security and caching headers", async () => {
    const responses = [
        { res: await get("/"), cache: "public, max-age=300" },
        { res: await worker.fetch(new Request("https://get.digues.me/")), cache: "public, max-age=300" },
        { res: await get("/.well-known/apple-app-site-association"), cache: null },
    ];
    for (const { res, cache } of responses) {
        assert.equal(res.headers.get("strict-transport-security"), "max-age=31536000; includeSubDomains");
        assert.match(res.headers.get("content-security-policy"), /default-src 'none'/);
        assert.equal(res.headers.get("referrer-policy"), "no-referrer");
        assert.equal(res.headers.get("x-content-type-options"), "nosniff");
        assert.equal(res.headers.get("cache-control"), cache);
    }
});

test("caps the invited name to 64 characters with an ellipsis", async () => {
    assert.equal(capName(null), "");
    assert.equal(capName("   "), "");
    assert.equal(capName("Alice"), "Alice");
    const exact = "a".repeat(64);
    assert.equal(capName(exact), exact);
    const over = "a".repeat(80);
    assert.equal(capName(over), "a".repeat(63) + "…");
    assert.equal([...capName(over)].length, 64);
    const emojis = "🎉".repeat(70);
    assert.equal(capName(emojis), "🎉".repeat(63) + "…");
    const html = await (await get("/")).text();
    assert.match(html, /capName\(params\.get\("n"\)\) \|\| capName\(params\.get\("g"\)\)/);
    assert.match(html, /e\.textContent = text/);
    assert.doesNotMatch(html, /innerHTML/);
});

test("every language has every string, and keeps the name placeholder", async () => {
    const { STRINGS } = await import("../src/strings.js");
    const keys = Object.keys(STRINGS.en).sort();
    for (const [lang, t] of Object.entries(STRINGS)) {
        assert.deepEqual(Object.keys(t).sort(), keys, lang);
        assert.match(t.title_name, /\{name\}/, lang);
        assert.match(t.credits, /Delta Chat.*chatmail/, lang); // both names become links
        assert.doesNotMatch(Object.values(t).join(" "), /<\//, lang);
    }
});

test("iPhone gets a button that opens the invite through the app's own scheme", async () => {
    const html = await (await get("/")).text();
    assert.match(html, /"digues:\/\/invite" \+ hash/);
});

test("only Apple devices stay on the page; the rest go to i.delta.chat", async () => {
    const ua = {
        iphone: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
        mac: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/26.1 Safari/605.1.15",
        android: "Mozilla/5.0 (Linux; Android 16; Pixel 10) AppleWebKit/537.36 Chrome/150.0 Mobile Safari/537.36",
        windows: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/150.0 Safari/537.36",
        linux: "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/150.0 Safari/537.36",
    };
    assert.equal(device(ua.iphone, "iPhone", 5), "ios");
    assert.equal(device(ua.mac, "MacIntel", 5), "ios"); // iPad asks for the desktop site
    assert.equal(device(ua.mac, "MacIntel", 0), "mac");
    for (const other of [ua.android, ua.windows, ua.linux]) assert.equal(device(other, "Win32", 0), "other");
});

test("Get Digues goes through get.digues.me, which sends each device to its download", async () => {
    assert.match(await (await get("/")).text(), /id="get" class="primary" href="https:\/\/get\.digues\.me\/"/);
    const res = await worker.fetch(new Request("https://get.digues.me/"));
    const html = await res.text();
    for (const url of Object.values(DOWNLOADS)) assert.ok(html.includes(JSON.stringify(url)), url);
    assert.match(html, /location\.replace\(DOWNLOADS\[device\(/);
});

test("link previews get the generic invite in the fetcher's language", async () => {
    const res = await worker.fetch(new Request("https://i.digues.me/", { headers: { "accept-language": "ca-ES,ca;q=0.9,en;q=0.8" } }));
    assert.equal(res.headers.get("vary"), "accept-language");
    const html = await res.text();
    assert.match(html, /<html lang="ca">/);
    assert.match(html, /<meta property="og:title" content="T&#39;han convidat a xerrar">/);
    assert.match(html, /<meta property="og:image" content="https:\/\/i\.digues\.me\/og\.png">/);
    const zh = await (await worker.fetch(new Request("https://i.digues.me/", { headers: { "accept-language": "zh-TW" } }))).text();
    assert.match(zh, /<html lang="zh-Hans">/);
    assert.match(await (await get("/")).text(), /<html lang="en">/);
});

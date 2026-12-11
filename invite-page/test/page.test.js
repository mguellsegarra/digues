import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { APP_ID } from "../src/index.js";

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

test("refuses writes", async () => {
    assert.equal((await get("/", "POST")).status, 405);
});

test("every language has every string, and keeps the name placeholder", async () => {
    const { STRINGS } = await import("../src/strings.js");
    const keys = Object.keys(STRINGS.en).sort();
    for (const [lang, t] of Object.entries(STRINGS)) {
        assert.deepEqual(Object.keys(t).sort(), keys, lang);
        assert.match(t.title_name, /\{name\}/, lang);
        assert.doesNotMatch(Object.values(t).join(" "), /<\//, lang);
    }
});

test("iPhone gets a button that opens the invite through the app's own scheme", async () => {
    const html = await (await get("/")).text();
    assert.match(html, /"digues:\/\/invite" \+ hash/);
});

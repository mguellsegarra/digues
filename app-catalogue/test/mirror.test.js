import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { BATCH, FIRST_PARTY, LIST, isName, sync } from "../src/index.js";

/// R2 stand-in: enough of get, head and put for the worker.
function bucket(files = {}) {
    const store = new Map(Object.entries(files));
    return {
        store,
        async head(name) {
            return store.has(name) ? {} : null;
        },
        async get(name) {
            if (!store.has(name)) return null;
            return { body: store.get(name), httpEtag: '"e"' };
        },
        async put(name, value) {
            store.set(name, typeof value === "string" ? value : new TextDecoder().decode(value));
        },
    };
}

const UPSTREAM = "https://up.example/";

function upstream(list, failing = []) {
    const calls = [];
    const fetcher = async (url) => {
        calls.push(url);
        const name = url.slice(UPSTREAM.length);
        if (name === LIST) return new Response(JSON.stringify(list));
        if (failing.includes(name)) return new Response("no", { status: 500 });
        return new Response(`file ${name}`);
    };
    return { fetcher, calls };
}

const app = (id, icon = `${id}.png`) => ({ app_id: id, name: id, cache_relname: `${id}.xdc`, icon_relname: icon });

test("copies the files and lists only the apps that are complete", async () => {
    const env = { UPSTREAM, APPS: bucket() };
    const { fetcher } = upstream([app("a"), app("b"), app("c", null)], ["b.png"]);
    const result = await sync(env, fetcher);
    assert.deepEqual(JSON.parse(env.APPS.store.get(LIST)).map((a) => a.app_id), ["a", "c"]);
    assert.equal(env.APPS.store.get("a.xdc"), "file a.xdc");
    assert.equal(result.listed, 2);
});

test("skips names that would leave the catalogue", async () => {
    const env = { UPSTREAM, APPS: bucket() };
    const { fetcher, calls } = upstream([{ ...app("x"), cache_relname: "../secret" }, app("ok")]);
    await sync(env, fetcher);
    assert.ok(calls.every((url) => !url.includes("..")));
    assert.deepEqual(JSON.parse(env.APPS.store.get(LIST)).map((a) => a.app_id), ["ok"]);
});

test("copies at most one batch per run and finishes on the next", async () => {
    const env = { UPSTREAM, APPS: bucket() };
    const list = Array.from({ length: BATCH }, (_, i) => app(`app${i}`));
    const first = await sync(env, upstream(list).fetcher);
    assert.equal(first.copied, BATCH);
    assert.equal(first.listed, BATCH / 2);
    const second = await sync(env, upstream(list).fetcher);
    assert.equal(second.listed, BATCH);
});

test("a broken upstream list keeps the published one", async () => {
    const env = { UPSTREAM, APPS: bucket({ [LIST]: "[1]" }) };
    await sync(env, async () => new Response("<html>", { status: 200 }));
    assert.equal(env.APPS.store.get(LIST), "[1]");
});

test("serves stored files with their type and refuses paths and writes", async () => {
    const env = { APPS: bucket({ "a.xdc": "zip", [LIST]: "[]" }) };
    const get = (path, method = "GET") => worker.fetch(new Request(`https://apps.digues.me${path}`, { method }), env);
    const res = await get("/a.xdc");
    assert.equal(res.status, 200);
    assert.equal(res.headers.get("content-type"), "application/zip");
    assert.match((await get(`/${LIST}`)).headers.get("cache-control"), /max-age=600/);
    assert.equal((await get("/..%2Fa.xdc")).status, 404);
    assert.equal((await get("/a.xdc", "PUT")).status, 405);
    assert.equal(isName(".hidden"), false);
});

test("merges complete first-party apps from R2 ahead of upstream apps", async () => {
    const custom = [app("digues-poll"), app("missing-file")];
    const env = {
        UPSTREAM,
        APPS: bucket({
            [FIRST_PARTY]: JSON.stringify(custom),
            "digues-poll.xdc": "zip",
            "digues-poll.png": "png",
        }),
    };
    const { fetcher } = upstream([app("upstream-a"), app("digues-poll")]);
    const result = await sync(env, fetcher);
    assert.deepEqual(JSON.parse(env.APPS.store.get(LIST)).map((a) => a.app_id), ["digues-poll", "upstream-a"]);
    assert.equal(result.listed, 2);
});

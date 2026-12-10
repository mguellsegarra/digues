import { test } from "node:test";
import assert from "node:assert/strict";
import { b64urlEncode, BUCKETS, checkVapid, decryptToken, heartbeat, limiterKey, register } from "../src/index.js";

const te = new TextEncoder();
const ecdh = { name: "ECDH", namedCurve: "P-256" };

// Same steps the app runs with CryptoKit.
async function encryptToken(text, bridgePublic) {
    const eph = await crypto.subtle.generateKey(ecdh, true, ["deriveBits"]);
    const shared = await crypto.subtle.deriveBits({ name: "ECDH", public: bridgePublic }, eph.privateKey, 256);
    const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
    const key = await crypto.subtle.deriveKey(
        { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: te.encode("digues-push-v1") },
        hkdf, { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const ct = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, te.encode(text));
    const pub = await crypto.subtle.exportKey("raw", eph.publicKey);
    return b64urlEncode(new Uint8Array([...new Uint8Array(pub), ...iv, ...new Uint8Array(ct)]));
}

test("decrypts what the app encrypts", async () => {
    const bridge = await crypto.subtle.generateKey(ecdh, true, ["deriveBits"]);
    const jwk = await crypto.subtle.exportKey("jwk", bridge.privateKey);
    const hex = "ab".repeat(32);
    assert.deepEqual(await decryptToken(await encryptToken(`sandbox:${hex}`, bridge.publicKey), jwk), { token: hex, sandbox: true });
    assert.deepEqual(await decryptToken(await encryptToken(hex, bridge.publicKey), jwk), { token: hex, sandbox: false });
    await assert.rejects(decryptToken(await encryptToken("not hex", bridge.publicKey), jwk));
    const other = await crypto.subtle.exportKey("jwk", (await crypto.subtle.generateKey(ecdh, true, ["deriveBits"])).privateKey);
    await assert.rejects(decryptToken(await encryptToken(hex, bridge.publicKey), other));
});

test("accepts only a valid VAPID header from the expected key", async () => {
    const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
    const k = b64urlEncode(await crypto.subtle.exportKey("raw", pair.publicKey));
    const jwt = async (claims) => {
        const h = b64urlEncode(te.encode(JSON.stringify({ typ: "JWT", alg: "ES256" })));
        const p = b64urlEncode(te.encode(JSON.stringify(claims)));
        const s = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, pair.privateKey, te.encode(`${h}.${p}`));
        return `${h}.${p}.${b64urlEncode(s)}`;
    };
    const origin = "https://push.example";
    const good = await jwt({ aud: origin, exp: 2000, sub: "x" });
    assert.equal(await checkVapid(`vapid t=${good}, k=${k}`, k, origin, 1000), true);
    assert.equal(await checkVapid(`vapid t=${good}, k=${k}`, "other", origin, 1000), false);
    assert.equal(await checkVapid(`vapid t=${good}, k=${k}`, k, "https://evil.example", 1000), false);
    assert.equal(await checkVapid(`vapid t=${good}, k=${k}`, k, origin, 3000), false);
    assert.equal(await checkVapid(null, k, origin, 1000), false);
    assert.equal(await checkVapid(`vapid t=a.b.!!!, k=${k}`, k, origin, 1000), false);
    const tooLong = await jwt({ aud: origin, exp: 1000 + 2 * 86400 });
    assert.equal(await checkVapid(`vapid t=${tooLong}, k=${k}`, k, origin, 1000), false);
});

test("heartbeat wakes this minute's bucket and forgets dead tokens", async () => {
    const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
    const pem = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
    const queries = [];
    const db = {
        prepare: (sql) => ({
            bind: (...args) => ({
                all: async () => {
                    queries.push([sql, args]);
                    return { results: [{ token: "aa", sandbox: 1 }, { token: "bb", sandbox: 0 }] };
                },
                run: async () => queries.push([sql, args]),
            }),
        }),
    };
    const sent = [];
    const realFetch = globalThis.fetch;
    globalThis.fetch = async (url, init) => {
        sent.push([url, init.headers["apns-push-type"], init.body]);
        return url.endsWith("/bb") ? new Response('{"reason":"Unregistered"}', { status: 410 }) : new Response(null, { status: 200 });
    };
    try {
        await heartbeat({ DB: db, APNS_KEY: pem, APNS_KEY_ID: "K", APNS_SANDBOX_KEY: pem, APNS_SANDBOX_KEY_ID: "S", APNS_TEAM_ID: "T", APNS_TOPIC: "dev.ondori.Digues" }, 7 * 60000);
    } finally {
        globalThis.fetch = realFetch;
    }
    assert.equal(queries[0][1][0], 7 % BUCKETS);
    assert.deepEqual(sent.map(([url]) => url).sort(), [
        "https://api.push.apple.com/3/device/bb", "https://api.sandbox.push.apple.com/3/device/aa"]);
    assert.ok(sent.every(([, type, body]) => type === "background" && body === '{"aps":{"content-available":1}}'));
    assert.deepEqual(queries.slice(1), [["DELETE FROM devices WHERE token IN (?)", ["bb"]]]);
});

test("limits IPv6 clients per /64", () => {
    assert.equal(limiterKey("2001:db8:1:2:aaaa::1"), limiterKey("2001:0db8:0001:0002:ffff:1:2:3"));
    assert.notEqual(limiterKey("2001:db8:1:2::1"), limiterKey("2001:db8:1:3::1"));
    assert.equal(limiterKey("1.2.3.4"), "1.2.3.4");
});

test("register stores only tokens APNs accepts, once", async () => {
    const bridge = await crypto.subtle.generateKey(ecdh, true, ["deriveBits"]);
    const jwk = JSON.stringify(await crypto.subtle.exportKey("jwk", bridge.privateKey));
    const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"]);
    const pem = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
    const sealed = await encryptToken("AB".repeat(32), bridge.publicKey);
    const run = async ({ allowed = true, exists = false, apns = 200, body = sealed } = {}) => {
        const inserts = [];
        let pushes = 0;
        const env = {
            REGISTER_LIMITER: { limit: async () => ({ success: allowed }) },
            DB: { prepare: (sql) => ({ bind: (...args) => ({
                first: async () => (exists ? { 1: 1 } : null),
                run: async () => inserts.push([sql, args]),
            }) }) },
            BRIDGE_PRIVATE_JWK: jwk, APNS_KEY: pem, APNS_KEY_ID: "K", APNS_SANDBOX_KEY: pem, APNS_SANDBOX_KEY_ID: "S", APNS_TEAM_ID: "T", APNS_TOPIC: "dev.ondori.Digues",
        };
        const realFetch = globalThis.fetch;
        globalThis.fetch = async () => {
            pushes++;
            return apns === 200 ? new Response(null, { status: 200 }) : new Response('{"reason":"DeviceTokenNotForTopic"}', { status: apns });
        };
        try {
            const res = await register(new Request("https://bridge/register", { method: "POST", body }), env);
            return { status: res.status, inserts, pushes };
        } finally {
            globalThis.fetch = realFetch;
        }
    };
    assert.equal((await run({ allowed: false })).status, 429);
    assert.equal((await run({ body: "x".repeat(2000) })).status, 413);
    assert.equal((await run({ body: "garbage" })).status, 400);
    const foreign = await run({ apns: 400 });
    assert.deepEqual([foreign.status, foreign.inserts.length], [422, 0]);
    const known = await run({ exists: true });
    assert.deepEqual([known.status, known.pushes, known.inserts.length], [204, 0, 0]);
    const fresh = await run();
    assert.equal(fresh.status, 204);
    assert.equal(fresh.inserts[0][1][0], "ab".repeat(32));
});

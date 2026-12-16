import { test } from "node:test";
import assert from "node:assert/strict";
import worker, { b64urlEncode, BUCKETS, checkBearer, checkVapid, day, decryptToken, heartbeat, limiterKey, REGISTER_INFO } from "../src/index.js";

const te = new TextEncoder();
const ecdh = { name: "ECDH", namedCurve: "P-256" };

// Same steps the app runs with CryptoKit.
async function encryptToken(text, bridgePublic, info = "digues-push-v1") {
    const eph = await crypto.subtle.generateKey(ecdh, true, ["deriveBits"]);
    const shared = await crypto.subtle.deriveBits({ name: "ECDH", public: bridgePublic }, eph.privateKey, 256);
    const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
    const key = await crypto.subtle.deriveKey(
        { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: te.encode(info) },
        hkdf, { name: "AES-GCM", length: 256 }, false, ["encrypt"]);
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const ct = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, te.encode(text));
    const pub = await crypto.subtle.exportKey("raw", eph.publicKey);
    return b64urlEncode(new Uint8Array([...new Uint8Array(pub), ...iv, ...new Uint8Array(ct)]));
}

test("decrypts what the app encrypts", async () => {
    const bridge = await crypto.subtle.generateKey(ecdh, true, ["deriveBits"]);
    const jwk = bridge.privateKey;
    const hex = "ab".repeat(32);
    assert.deepEqual(await decryptToken(await encryptToken(`sandbox:${hex}`, bridge.publicKey), jwk), { token: hex, sandbox: true });
    assert.deepEqual(await decryptToken(await encryptToken(hex, bridge.publicKey), jwk), { token: hex, sandbox: false });
    await assert.rejects(decryptToken(await encryptToken("not hex", bridge.publicKey), jwk));
    const other = (await crypto.subtle.generateKey(ecdh, true, ["deriveBits"])).privateKey;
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
    const tooLong = await jwt({ aud: origin, exp: 1000 + 86400 + 301 });
    assert.equal(await checkVapid(`vapid t=${tooLong}, k=${k}`, k, origin, 1000), false);
    const skewed = await jwt({ aud: origin, exp: 1000 + 86400 + 300 });
    assert.equal(await checkVapid(`vapid t=${skewed}, k=${k}`, k, origin, 1000), true);
    assert.equal(await checkVapid(`vapid k=${k},t=${good}`, k, origin, 1000), true);
    assert.equal(await checkVapid(`VAPID  t = ${good} ,  k = ${k}`, k, origin, 1000), true);
    assert.equal(await checkVapid(`vapid k=${k}`, k, origin, 1000), false);
});

test("accepts a matching bearer token for our own relay", async () => {
    const sealed = await encryptToken(HEX, bridge.publicKey);
    const env = makeEnv({ RELAY_PUSH_SECRET: "s3cr3t-relay-token" });
    assert.equal(await checkBearer("Bearer s3cr3t-relay-token", "s3cr3t-relay-token"), true);
    assert.equal(await checkBearer("bearer s3cr3t-relay-token", "s3cr3t-relay-token"), true);
    assert.equal(await checkBearer("Bearer wrong", "s3cr3t-relay-token"), false);
    assert.equal(await checkBearer("Bearer s3cr3t-relay-token", undefined), false);
    assert.equal(await checkBearer(null, "s3cr3t-relay-token"), false);
    const sent = await webPush(sealed, { env, auth: "Bearer s3cr3t-relay-token" });
    assert.deepEqual([sent.status, sent.urls], [201, [`https://api.push.apple.com/3/device/${HEX}`]]);
    assert.equal((await webPush(sealed, { env, auth: "Bearer wrong" })).status, 503);
    assert.equal((await webPush(sealed, { env: makeEnv(), auth: "Bearer s3cr3t-relay-token" })).status, 503);
});

test("limits IPv6 clients per /64", () => {
    assert.equal(limiterKey("2001:db8:1:2:aaaa::1"), limiterKey("2001:0db8:0001:0002:ffff:1:2:3"));
    assert.notEqual(limiterKey("2001:db8:1:2::1"), limiterKey("2001:db8:1:3::1"));
    assert.equal(limiterKey("1.2.3.4"), "1.2.3.4");
});


// The D1 statements the Worker runs, over an in-memory table.
function fakeDB(rows = []) {
    const table = new Map(rows.map((r) => [r.token, { ...r }]));
    const sent = new Map();
    const marks = (sql) => sql.includes("IN (");
    return {
        table,
        sent,
        prepare: (sql) => ({
            bind: (...args) => ({
                first: async () => {
                    assert.match(sql, /^INSERT INTO sent \(device, copy, at\)/);
                    const [device, copy, at, before] = args;
                    const held = sent.get(device);
                    if (held && held.at > before && held.copy !== copy) return null;
                    sent.set(device, { copy, at });
                    return { at };
                },
                all: async () => {
                    assert.match(sql, /^SELECT token, sandbox FROM devices WHERE bucket = \?/);
                    return { results: [...table.values()].filter((r) => r.bucket === args[0]).slice(0, args[1]) };
                },
                run: async () => {
                    let changes = 0;
                    const each = (pick, fn) => [...table.values()].filter(pick).forEach((r) => { changes++; fn(r); });
                    if (sql === "UPDATE devices SET seen = ? WHERE token = ?") each((r) => r.token === args[1], (r) => { r.seen = args[0]; });
                    else if (sql.startsWith("INSERT INTO devices (token, sandbox, bucket, seen)")) {
                        if (!table.has(args[0])) { table.set(args[0], { token: args[0], sandbox: args[1], bucket: args[2], seen: args[3] }); changes++; }
                    } else if (sql === "DELETE FROM devices WHERE token = ?") each((r) => r.token === args[0], (r) => table.delete(r.token));
                    else if (sql === "DELETE FROM devices WHERE seen < ?") each((r) => r.seen < args[0], (r) => table.delete(r.token));
                    else if (sql === "DELETE FROM sent WHERE device = ? AND at = ?") { if (sent.get(args[0])?.at === args[1]) sent.delete(args[0]); }
                    else if (sql === "DELETE FROM sent WHERE at < ?") [...sent].filter(([, { at }]) => at < args[0]).forEach(([t]) => sent.delete(t));
                    else if (sql.startsWith("DELETE FROM devices WHERE token IN") && marks(sql)) each((r) => args.includes(r.token), (r) => table.delete(r.token));
                    else if (sql.startsWith("UPDATE devices SET sandbox = 1 - sandbox WHERE token IN")) each((r) => args.includes(r.token), (r) => { r.sandbox = 1 - r.sandbox; });
                    else assert.fail(`unexpected SQL: ${sql}`);
                    return { meta: { changes } };
                },
            }),
        }),
    };
}

const bridge = await crypto.subtle.generateKey(ecdh, true, ["deriveBits"]);
const vapid = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const vapidKey = b64urlEncode(await crypto.subtle.exportKey("raw", vapid.publicKey));
const apnsPem = Buffer.from(await crypto.subtle.exportKey("pkcs8",
    (await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign"])).privateKey)).toString("base64");
const ORIGIN = "https://push.digues.me";
const HEX = "ab".repeat(32);

function makeEnv({ db = fakeDB(), allowed = true, ...rest } = {}) {
    return {
        DB: db, REGISTER_LIMITER: { limit: async () => ({ success: allowed }) },
        BRIDGE_PRIVATE_JWK: JSON.stringify(bridgeJwk), NOTIFIERS_VAPID_KEY: vapidKey,
        APNS_KEY: apnsPem, APNS_KEY_ID: "K", APNS_SANDBOX_KEY: apnsPem, APNS_SANDBOX_KEY_ID: "S", APNS_TEAM_ID: "T", APNS_TOPIC: "dev.ondori.Digues",
        ...rest,
    };
}
const bridgeJwk = await crypto.subtle.exportKey("jwk", bridge.privateKey);

async function vapidHeader({ order = "tk" } = {}) {
    const h = b64urlEncode(te.encode(JSON.stringify({ typ: "JWT", alg: "ES256" })));
    const p = b64urlEncode(te.encode(JSON.stringify({ aud: ORIGIN, exp: Math.floor(Date.now() / 1000) + 3600, sub: "x" })));
    const s = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, vapid.privateKey, te.encode(`${h}.${p}`));
    const t = `${h}.${p}.${b64urlEncode(s)}`;
    return order === "tk" ? `vapid t=${t}, k=${vapidKey}` : `vapid k=${vapidKey}, t=${t}`;
}

// Stubs APNs: `answer(url)` returns [status, reason]. Records every URL pushed to.
async function withAPNs(answer, body) {
    const urls = [];
    const realFetch = globalThis.fetch;
    globalThis.fetch = async (url) => {
        urls.push(url);
        const [status, reason] = answer(url);
        return new Response(reason ? JSON.stringify({ reason }) : null, { status });
    };
    try {
        return { result: await body(), urls };
    } finally {
        globalThis.fetch = realFetch;
    }
}
const ok = () => [200];

async function webPush(path, { env = makeEnv(), answer = ok, auth } = {}) {
    const authorization = auth ?? (await vapidHeader());
    const { result, urls } = await withAPNs(answer, () =>
        worker.fetch(new Request(`${ORIGIN}/${path}`, { method: "POST", headers: { authorization } }), env));
    return { status: result.status, urls };
}

test("GET answers with a short text", async () => {
    const res = await worker.fetch(new Request(`${ORIGIN}/`), makeEnv());
    assert.equal(res.status, 200);
    assert.equal(await res.text(), "Digues push bridge\n");
});

test("Web Push: only a dead or unknown token gets a 4xx", async () => {
    const sealed = await encryptToken(HEX, bridge.publicKey);
    assert.equal((await webPush(sealed, { auth: "vapid t=a.b.c, k=nope" })).status, 503);
    for (const BRIDGE_PRIVATE_JWK of [undefined, "{not json", '{"kty":"EC"}']) {
        const { status } = await webPush(sealed, { env: makeEnv({ BRIDGE_PRIVATE_JWK }) });
        assert.ok(status >= 500, `${BRIDGE_PRIVATE_JWK} -> ${status}`);
    }
    assert.equal((await webPush("garbage")).status, 404);
    assert.equal((await webPush(await encryptToken(HEX, bridge.publicKey, REGISTER_INFO))).status, 404);
    assert.equal((await webPush(sealed, { answer: () => [410, "Unregistered"] })).status, 404);
    assert.equal((await webPush(sealed, { answer: () => [500, "InternalServerError"] })).status, 502);
    const sent = await webPush(sealed);
    assert.deepEqual([sent.status, sent.urls], [201, [`https://api.push.apple.com/3/device/${HEX}`]]);
    assert.equal((await webPush(sealed, { auth: await vapidHeader({ order: "kt" }) })).status, 201);
});

test("Web Push retries BadDeviceToken once on the other environment", async () => {
    const sealed = await encryptToken(`sandbox:${HEX}`, bridge.publicKey);
    const sandboxOnly = (url) => (url.includes("sandbox") ? [400, "BadDeviceToken"] : [200]);
    const moved = await webPush(sealed, { answer: sandboxOnly });
    assert.deepEqual([moved.status, moved.urls.length], [201, 2]);
    assert.ok(moved.urls[1].startsWith("https://api.push.apple.com/"));
    assert.equal((await webPush(sealed, { answer: () => [400, "BadDeviceToken"] })).status, 404);
    assert.equal((await webPush(sealed, { answer: (url) => (url.includes("sandbox") ? [400, "BadDeviceToken"] : [503]) })).status, 502);
});

test("Web Push alerts a device once per message, whichever copies of its token the relay holds", async () => {
    const env = makeEnv();
    const [one, two] = [await encryptToken(HEX, bridge.publicKey), await encryptToken(`sandbox:${HEX}`, bridge.publicKey)];
    const sends = async (path, opts) => (await webPush(path, { env, ...opts })).urls.length;
    // Message 1 and, a second later, message 2: each reaches both copies; only the first copy alerts, both times.
    assert.deepEqual([await sends(one), await sends(two), await sends(two), await sends(one)], [1, 0, 0, 1]);
    // Once that copy has been quiet for the gap, another copy may take over.
    const [device] = env.DB.sent.keys();
    env.DB.sent.get(device).at = Date.now() - 2001;
    assert.deepEqual([await sends(two), await sends(one)], [1, 0]);
    // A failed send frees the claim for the next copy.
    assert.equal((await webPush(two, { env, answer: () => [500, "InternalServerError"] })).status, 502);
    assert.equal(await sends(one), 1);
    const broken = makeEnv({ db: { prepare: () => ({ bind: () => ({ first: async () => { throw new Error("D1 down"); } }) }) } });
    assert.equal((await webPush(one, { env: broken })).urls.length, 1);
});

async function post(path, body, { env, answer = ok, headers = {} } = {}) {
    const { result, urls } = await withAPNs(answer, () =>
        worker.fetch(new Request(`${ORIGIN}${path}`, { method: "POST", body, headers, duplex: "half" }), env));
    return { status: result.status, urls };
}

test("register stores only tokens APNs accepts, once, and refreshes seen", async () => {
    const sealed = await encryptToken(`sandbox:${"AB".repeat(32)}`, bridge.publicKey, REGISTER_INFO);
    const env = makeEnv();
    assert.equal((await post("/register", sealed, { env: makeEnv({ allowed: false }) })).status, 429);
    assert.equal((await post("/register", "x".repeat(2000), { env })).status, 413);
    assert.equal((await post("/register", "garbage", { env })).status, 400);
    // A Web Push URL replayed here doesn't decrypt.
    assert.equal((await post("/register", await encryptToken(HEX, bridge.publicKey), { env })).status, 400);
    assert.equal((await post("/register", sealed, { env: makeEnv({ BRIDGE_PRIVATE_JWK: undefined }) })).status, 500);
    const foreign = await post("/register", sealed, { env, answer: () => [400, "DeviceTokenNotForTopic"] });
    assert.deepEqual([foreign.status, env.DB.table.size], [422, 0]);
    const fresh = await post("/register", sealed, { env });
    assert.equal(fresh.status, 204);
    assert.deepEqual({ ...env.DB.table.get(HEX), bucket: 0 }, { token: HEX, sandbox: 1, bucket: 0, seen: day() });
    env.DB.table.get(HEX).seen = 5;
    const known = await post("/register", sealed, { env });
    assert.deepEqual([known.status, known.urls.length, env.DB.table.get(HEX).seen], [204, 0, day()]);
});

test("register keeps the environment where the BadDeviceToken retry worked", async () => {
    const env = makeEnv();
    const sealed = await encryptToken(`sandbox:${HEX}`, bridge.publicKey, REGISTER_INFO);
    const res = await post("/register", sealed, { env, answer: (url) => (url.includes("sandbox") ? [400, "BadDeviceToken"] : [200]) });
    assert.deepEqual([res.status, env.DB.table.get(HEX).sandbox], [204, 0]);
});

test("register caps a streamed body without Content-Length", async () => {
    const chunk = te.encode("x".repeat(600));
    const stream = () => new ReadableStream({ start(c) { c.enqueue(chunk); c.enqueue(chunk); c.close(); } });
    const req = new Request(`${ORIGIN}/register`, { method: "POST", body: stream(), duplex: "half" });
    assert.equal(req.headers.get("content-length"), null);
    assert.equal((await worker.fetch(req, makeEnv())).status, 413);
});

test("unregister deletes the row and answers 204 either way", async () => {
    const env = makeEnv({ db: fakeDB([{ token: HEX, sandbox: 0, bucket: 3, seen: day() }, { token: "cd".repeat(32), sandbox: 0, bucket: 3, seen: day() }]) });
    const sealed = await encryptToken(HEX, bridge.publicKey, REGISTER_INFO);
    assert.equal((await post("/unregister", await encryptToken(HEX, bridge.publicKey), { env })).status, 400);
    assert.equal((await post("/unregister", sealed, { env })).status, 204);
    assert.deepEqual([...env.DB.table.keys()], ["cd".repeat(32)]);
    assert.equal((await post("/unregister", sealed, { env })).status, 204);
    assert.equal((await post("/unregister", sealed, { env: makeEnv({ allowed: false }) })).status, 429);
});

test("heartbeat drops stale rows, wakes this minute's bucket, forgets dead tokens and fixes moved ones", async () => {
    const now = 7 * 60000 + 100 * 86400000;
    const today = day(now);
    const row = (token, sandbox, bucket, seen = today) => ({ token, sandbox, bucket, seen });
    const db = fakeDB([row("aa", 1, 7), row("bb", 0, 7), row("cc", 1, 7), row("dd", 0, 8), row("ee", 0, 7, today - 31), row("ff", 0, 8, today - 30)]);
    const { urls } = await withAPNs((url) => {
        if (url.endsWith("/bb")) return [410, "Unregistered"];
        if (url.endsWith("/cc") && url.includes("sandbox")) return [400, "BadDeviceToken"];
        return [200];
    }, () => heartbeat(makeEnv({ db }), now));
    assert.deepEqual(urls.sort(), [
        "https://api.push.apple.com/3/device/bb", "https://api.push.apple.com/3/device/cc",
        "https://api.sandbox.push.apple.com/3/device/aa", "https://api.sandbox.push.apple.com/3/device/cc"]);
    assert.deepEqual([...db.table.keys()].sort(), ["aa", "cc", "dd", "ff"]);
    assert.equal(db.table.get("cc").sandbox, 0);
});

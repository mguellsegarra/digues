// Push bridge: turns the Web Push "ping" that notifications.delta.chat sends into an APNs alert for Digues.
// The APNs token travels sealed in the URL path. Message pushes keep only hashes, for a minute, to alert a device once
// per message (D1 `sent`). Heartbeats keep the APNs tokens of devices that registered (D1 `devices`) and see their IP
// when they do.

const te = new TextEncoder();
const td = new TextDecoder();

export function b64urlDecode(s) {
    const b = atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));
    return Uint8Array.from(b, (c) => c.charCodeAt(0));
}

export function b64urlEncode(bytes) {
    return btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export const PUSH_INFO = "digues-push-v1";
// A different HKDF info, so the notifications server can't replay Web Push URLs to /register or /unregister.
export const REGISTER_INFO = "digues-register-v1";

// Imported once per isolate; a missing or broken key is our fault (5xx), never a dead token (404).
let cachedBridgeKey; // [jwk string, Promise<CryptoKey>]

export function bridgeKey(env) {
    if (!cachedBridgeKey || cachedBridgeKey[0] !== env.BRIDGE_PRIVATE_JWK) {
        const key = (async () => crypto.subtle.importKey("jwk", JSON.parse(env.BRIDGE_PRIVATE_JWK),
            { name: "ECDH", namedCurve: "P-256" }, false, ["deriveBits"]))();
        cachedBridgeKey = [env.BRIDGE_PRIVATE_JWK, key];
        key.catch(() => { if (cachedBridgeKey?.[1] === key) cachedBridgeKey = undefined; });
    }
    return cachedBridgeKey[1];
}

// Sealed = ephemeral P-256 public key (65) || AES-GCM nonce (12) || ciphertext+tag. Plaintext: "[sandbox:]<hex token>".
export async function decryptToken(sealed, privateKey, info = PUSH_INFO) {
    const raw = b64urlDecode(sealed);
    if (raw.length < 65 + 12 + 16 + 1) throw new Error("short token");
    const ephemeral = await crypto.subtle.importKey("raw", raw.slice(0, 65), { name: "ECDH", namedCurve: "P-256" }, false, []);
    const shared = await crypto.subtle.deriveBits({ name: "ECDH", public: ephemeral }, privateKey, 256);
    const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
    const key = await crypto.subtle.deriveKey(
        { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: te.encode(info) },
        hkdf, { name: "AES-GCM", length: 256 }, false, ["decrypt"]);
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: raw.slice(65, 77) }, key, raw.slice(77));
    const text = td.decode(plain);
    const sandbox = text.startsWith("sandbox:");
    // Lowercase, so case variants of one token can't become separate rows.
    const token = (sandbox ? text.slice(8) : text).toLowerCase();
    if (!/^[0-9a-f]{32,200}$/.test(token)) throw new Error("bad token");
    return { token, sandbox };
}

// Constant-time check for a shared bearer token used by our own chatmail relay.
export async function checkBearer(header, secret) {
    if (!secret || !header) return false;
    const m = /^bearer\s+(\S+)$/i.exec(header.trim());
    if (!m) return false;
    const [a, b] = await Promise.all([
        crypto.subtle.digest("SHA-256", te.encode(m[1])),
        crypto.subtle.digest("SHA-256", te.encode(secret)),
    ]);
    const va = new Uint8Array(a);
    const vb = new Uint8Array(b);
    let diff = 0;
    for (let i = 0; i < va.length; i++) diff |= va[i] ^ vb[i];
    return diff === 0;
}

// RFC 8292: "vapid t=<jwt>, k=<key>" (either order), signed by the key we expect, for our origin, not expired.
// RFC 8292 also caps exp at 24 hours from now; 5 minutes of slack absorb clock skew. Anything malformed is a rejection.
export async function checkVapid(header, expectedKey, origin, now = Date.now() / 1000) {
    try {
        const m = /^vapid\s+(.+)$/i.exec(header ?? "");
        if (!m) return false;
        const params = Object.fromEntries(m[1].split(",").map((p) => {
            const i = p.indexOf("=");
            return [p.slice(0, i).trim().toLowerCase(), p.slice(i + 1).trim()];
        }));
        if (params.k !== expectedKey) return false;
        const parts = (params.t ?? "").split(".");
        if (parts.length !== 3) return false;
        const [h, p, s] = parts;
        const key = await crypto.subtle.importKey("raw", b64urlDecode(params.k), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
        const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, b64urlDecode(s), te.encode(`${h}.${p}`));
        if (!ok) return false;
        const claims = JSON.parse(td.decode(b64urlDecode(p)));
        return claims.aud === origin && typeof claims.exp === "number" && claims.exp > now && claims.exp <= now + 86400 + 300;
    } catch {
        return false;
    }
}

// APNs wants one provider token per key reused for 20 to 60 minutes; concurrent callers share the one being made.
// Each environment has its own key, limited to the Digues topic.
const cachedJwts = new Map(); // sandbox -> { issuedAt, jwt: Promise<string> }

function apnsJwt(env, sandbox) {
    const now = Math.floor(Date.now() / 1000);
    const cached = cachedJwts.get(sandbox);
    if (cached && now - cached.issuedAt < 45 * 60) return cached.jwt;
    const key = sandbox ? { pem: env.APNS_SANDBOX_KEY, id: env.APNS_SANDBOX_KEY_ID } : { pem: env.APNS_KEY, id: env.APNS_KEY_ID };
    const jwt = makeJwt(env.APNS_TEAM_ID, key, now);
    cachedJwts.set(sandbox, { issuedAt: now, jwt });
    jwt.catch(() => { if (cachedJwts.get(sandbox)?.jwt === jwt) cachedJwts.delete(sandbox); });
    return jwt;
}

async function makeJwt(teamId, { pem: keyPem, id }, now) {
    const pem = keyPem.replace(/-----[^-]+-----|\s/g, "");
    const key = await crypto.subtle.importKey("pkcs8", b64urlDecode(pem),
        { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
    const head = b64urlEncode(te.encode(JSON.stringify({ alg: "ES256", kid: id })));
    const body = b64urlEncode(te.encode(JSON.stringify({ iss: teamId, iat: now })));
    const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, te.encode(`${head}.${body}`));
    return `${head}.${body}.${b64urlEncode(sig)}`;
}

const ALERT = { aps: { alert: { "loc-key": "New message" }, sound: "default", "mutable-content": 1 } };
const WAKE = { aps: { "content-available": 1 } };
export const BUCKETS = 30; // Each device gets a heartbeat every 30 minutes.
// shortcut: the free plan allows 50 outgoing fetches per run, so at most 1500 devices get heartbeats; raise on Workers Paid.
// shortcut: BadDeviceToken retries also count, so a run with many of them can run out and leave a few as "error".
export const PER_RUN = 40; // Leaves room under the 50 subrequests of a run for the D1 queries and a few retries.
export const STALE_DAYS = 30; // A device that hasn't registered for this long is forgotten.

export const day = (ms = Date.now()) => Math.floor(ms / 86400000);
// The relay sends one Web Push per copy of a device's token it holds, all within a second or two, for each message.
export const ALERT_GAP_MS = 2000;

const sha256 = async (text) => b64urlEncode(await crypto.subtle.digest("SHA-256", te.encode(text)));

// The copy that alerted a device keeps alerting it, so each message alerts once, even two messages a second apart;
// another copy takes over once none came for ALERT_GAP_MS. Returns the claim's time, null if another copy holds it, or
// 0 on a database error, which sends rather than drop an alert.
async function claimAlert(env, device, copy, now = Date.now()) {
    try {
        const row = await env.DB.prepare(
            "INSERT INTO sent (device, copy, at) VALUES (?, ?, ?) ON CONFLICT (device) DO UPDATE SET copy = excluded.copy, " +
            "at = excluded.at WHERE sent.at <= ? OR sent.copy = excluded.copy RETURNING at")
            .bind(device, copy, now, now - ALERT_GAP_MS).first();
        return row ? now : null;
    } catch {
        return 0;
    }
}

// Reasons that mean this token will never work for this app.
const DEAD = new Set(["DeviceTokenNotForTopic", "Unregistered", "ExpiredToken"]);

// Returns "sent", "flipped" (sent, but on the other APNs environment), "dead" (the token is gone) or "error".
async function sendAPNs(env, device, payload) {
    const first = await postAPNs(env, device.token, device.sandbox, payload);
    if (first !== "BadDeviceToken") return first;
    // The token may belong to the other environment (a debug build vs TestFlight), so try there once before dropping it.
    const other = await postAPNs(env, device.token, !device.sandbox, payload);
    return other === "sent" ? "flipped" : other === "error" ? "error" : "dead";
}

// Returns "sent", "BadDeviceToken", "dead" or "error".
async function postAPNs(env, token, sandbox, payload) {
    const host = sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const wake = payload === WAKE;
    const res = await fetch(`https://${host}/3/device/${token}`, {
        method: "POST",
        headers: {
            authorization: `bearer ${await apnsJwt(env, sandbox)}`,
            "apns-topic": env.APNS_TOPIC,
            "apns-push-type": wake ? "background" : "alert",
            "apns-priority": wake ? "5" : "10",
            // A stale banner is dropped after a day.
            ...(wake ? {} : { "apns-expiration": String(Math.floor(Date.now() / 1000) + 86400) }),
        },
        body: JSON.stringify(payload),
    });
    if (res.ok) return "sent";
    const reason = await res.json().then((b) => b.reason, () => "");
    console.log("apns", res.status, reason);
    if (reason === "BadDeviceToken") return reason;
    return res.status === 410 || DEAD.has(reason) ? "dead" : "error";
}

// Silent pushes to this minute's bucket, so the app fetches mail from servers without push.
export async function heartbeat(env, now = Date.now()) {
    await env.DB.prepare("DELETE FROM devices WHERE seen < ?").bind(day(now) - STALE_DAYS).run();
    await env.DB.prepare("DELETE FROM sent WHERE at < ?").bind(now - 60000).run().catch(() => {});
    const bucket = Math.floor(now / 60000) % BUCKETS;
    const { results } = await env.DB.prepare(
        "SELECT token, sandbox FROM devices WHERE bucket = ? ORDER BY random() LIMIT ?").bind(bucket, PER_RUN).all();
    const sent = await Promise.allSettled(results.map((row) => sendAPNs(env, { token: row.token, sandbox: row.sandbox === 1 }, WAKE)));
    const tokens = (result) => results.filter((_, i) => sent[i].value === result).map((row) => row.token);
    const marks = (list) => list.map(() => "?").join(",");
    const dead = tokens("dead");
    if (dead.length) await env.DB.prepare(`DELETE FROM devices WHERE token IN (${marks(dead)})`).bind(...dead).run();
    const flipped = tokens("flipped");
    if (flipped.length) {
        await env.DB.prepare(`UPDATE devices SET sandbox = 1 - sandbox WHERE token IN (${marks(flipped)})`).bind(...flipped).run();
    }
}

// IPv6 clients usually own a whole /64, so the limit counts per /64.
export function limiterKey(ip) {
    if (!ip?.includes(":")) return ip ?? "unknown";
    const [head, tail] = ip.split("::");
    const left = head ? head.split(":") : [];
    const right = tail ? tail.split(":") : [];
    const groups = tail === undefined ? left : [...left, ...Array(8 - left.length - right.length).fill("0"), ...right];
    return groups.slice(0, 4).map((g) => parseInt(g, 16).toString(16)).join(":") + "::/64";
}

// Reads at most `max` bytes, even when the client sends no Content-Length; null if the body is larger.
async function readCapped(request, max) {
    if (Number(request.headers.get("content-length") ?? 0) > max) return null;
    const chunks = [];
    let size = 0;
    for await (const chunk of request.body ?? []) {
        size += chunk.byteLength;
        if (size > max) return null;
        chunks.push(chunk);
    }
    return new Blob(chunks).text();
}

// The rate limit, size cap and decryption that /register and /unregister share. Returns a device or an error Response.
async function registrationDevice(request, env) {
    // Per Cloudflare location and approximate, which is enough to stop one client from flooding.
    const { success } = await env.REGISTER_LIMITER.limit({ key: limiterKey(request.headers.get("cf-connecting-ip")) });
    if (!success) return new Response("slow down", { status: 429 });
    const body = await readCapped(request, 1024);
    if (body === null) return new Response("too large", { status: 413 });
    const key = await bridgeKey(env).catch(() => null);
    if (!key) return new Response("bridge key unavailable", { status: 500 });
    try {
        return await decryptToken(body.trim(), key, REGISTER_INFO);
    } catch {
        return new Response("bad token", { status: 400 });
    }
}

// shortcut: a token APNs accepts is a real device of this app, but one client can still register many real tokens it
// owns; App Attest would bind registrations to genuine installs if that ever happens.
export async function register(request, env) {
    const device = await registrationDevice(request, env);
    if (device instanceof Response) return device;
    const known = await env.DB.prepare("UPDATE devices SET seen = ? WHERE token = ?").bind(day(), device.token).run();
    if (known.meta.changes) return new Response(null, { status: 204 });
    // Only a token APNs accepts for this app gets a row, so made-up or foreign tokens never fill the table.
    const probe = await sendAPNs(env, device, WAKE);
    if (probe !== "sent" && probe !== "flipped") return new Response("rejected by APNs", { status: 422 });
    const sandbox = probe === "flipped" ? !device.sandbox : device.sandbox;
    // A token keeps its bucket, so re-registering on every launch doesn't shift its heartbeat.
    await env.DB.prepare("INSERT INTO devices (token, sandbox, bucket, seen) VALUES (?, ?, ?, ?) ON CONFLICT (token) DO NOTHING")
        .bind(device.token, sandbox ? 1 : 0, Math.floor(Math.random() * BUCKETS), day()).run();
    return new Response(null, { status: 204 });
}

export async function unregister(request, env) {
    const device = await registrationDevice(request, env);
    if (device instanceof Response) return device;
    await env.DB.prepare("DELETE FROM devices WHERE token = ?").bind(device.token).run();
    return new Response(null, { status: 204 });
}

export default {
    async fetch(request, env) {
        const url = new URL(request.url);
        if (request.method !== "POST") return new Response("Digues push bridge\n");
        if (url.pathname === "/register") return register(request, env);
        if (url.pathname === "/unregister") return unregister(request, env);
        const auth = request.headers.get("authorization");
        if (!(await checkBearer(auth, env.RELAY_PUSH_SECRET)) &&
            !(await checkVapid(auth, env.NOTIFIERS_VAPID_KEY, url.origin))) {
            // Not a 4xx: notifiers turns those into 410 and the relay would drop a good token if our key were wrong.
            return new Response("unauthorized", { status: 503 });
        }

        const key = await bridgeKey(env).catch(() => null);
        if (!key) return new Response("bridge key unavailable", { status: 500 });
        let device;
        try {
            device = await decryptToken(url.pathname.slice(1), key);
        } catch {
            // 404 makes notifiers answer 410, so the relay forgets this token.
            return new Response("unknown token", { status: 404 });
        }
        const hashed = await sha256(device.token);
        const claimed = await claimAlert(env, hashed, await sha256(url.pathname));
        if (claimed === null) return new Response(null, { status: 201 });
        const result = await sendAPNs(env, device, ALERT);
        if (result === "sent" || result === "flipped") return new Response(null, { status: 201 });
        // Nothing reached the device, so the next copy or the relay's retry gets its turn.
        if (claimed) await env.DB.prepare("DELETE FROM sent WHERE device = ? AND at = ?").bind(hashed, claimed).run().catch(() => {});
        // The token is dead: 404 lets the relay drop it.
        return result === "dead" ? new Response("gone", { status: 404 }) : new Response("apns error", { status: 502 });
    },

    async scheduled(_controller, env, ctx) {
        ctx.waitUntil(heartbeat(env));
    },
};

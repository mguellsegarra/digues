// Push bridge: turns the Web Push "ping" that notifications.delta.chat sends into an APNs alert for Digues.
// The APNs token travels sealed in the URL path, so message pushes need no state. Heartbeats keep the APNs tokens of
// devices that registered (D1 `devices`) and see their IP when they do.

const te = new TextEncoder();
const td = new TextDecoder();

export function b64urlDecode(s) {
    const b = atob(s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4));
    return Uint8Array.from(b, (c) => c.charCodeAt(0));
}

export function b64urlEncode(bytes) {
    return btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// Path = ephemeral P-256 public key (65) || AES-GCM nonce (12) || ciphertext+tag. Plaintext: "[sandbox:]<hex token>".
export async function decryptToken(path, bridgePrivateJwk) {
    const raw = b64urlDecode(path);
    if (raw.length < 65 + 12 + 16 + 1) throw new Error("short token");
    const privateKey = await crypto.subtle.importKey("jwk", bridgePrivateJwk, { name: "ECDH", namedCurve: "P-256" }, false, ["deriveBits"]);
    const ephemeral = await crypto.subtle.importKey("raw", raw.slice(0, 65), { name: "ECDH", namedCurve: "P-256" }, false, []);
    const shared = await crypto.subtle.deriveBits({ name: "ECDH", public: ephemeral }, privateKey, 256);
    const hkdf = await crypto.subtle.importKey("raw", shared, "HKDF", false, ["deriveKey"]);
    const key = await crypto.subtle.deriveKey(
        { name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: te.encode("digues-push-v1") },
        hkdf, { name: "AES-GCM", length: 256 }, false, ["decrypt"]);
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: raw.slice(65, 77) }, key, raw.slice(77));
    const text = td.decode(plain);
    const sandbox = text.startsWith("sandbox:");
    // Lowercase, so case variants of one token can't become separate rows.
    const token = (sandbox ? text.slice(8) : text).toLowerCase();
    if (!/^[0-9a-f]{32,200}$/.test(token)) throw new Error("bad token");
    return { token, sandbox };
}

// RFC 8292: "vapid t=<jwt>, k=<key>", signed by the key we expect, for our origin, not expired.
// RFC 8292 also caps exp at 24 hours from now. Anything malformed is a rejection, not a crash.
export async function checkVapid(header, expectedKey, origin, now = Date.now() / 1000) {
    try {
        const m = /^vapid\s+t=([^,\s]+),\s*k=([^,\s]+)/i.exec(header ?? "");
        if (!m || m[2] !== expectedKey) return false;
        const parts = m[1].split(".");
        if (parts.length !== 3) return false;
        const [h, p, s] = parts;
        const key = await crypto.subtle.importKey("raw", b64urlDecode(m[2]), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
        const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, b64urlDecode(s), te.encode(`${h}.${p}`));
        if (!ok) return false;
        const claims = JSON.parse(td.decode(b64urlDecode(p)));
        return claims.aud === origin && typeof claims.exp === "number" && claims.exp > now && claims.exp <= now + 86400;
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
export const PER_RUN = 40; // Leaves room under the 50 subrequests of a run for the SELECT and the DELETE.

// Reasons that mean this token will never work for this app.
const DEAD = new Set(["BadDeviceToken", "DeviceTokenNotForTopic", "Unregistered", "ExpiredToken"]);

// Returns "sent", "dead" (APNs says the token is gone) or "error".
async function sendAPNs(env, device, payload) {
    const host = device.sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const wake = payload === WAKE;
    const res = await fetch(`https://${host}/3/device/${device.token}`, {
        method: "POST",
        headers: {
            authorization: `bearer ${await apnsJwt(env, device.sandbox)}`,
            "apns-topic": env.APNS_TOPIC,
            "apns-push-type": wake ? "background" : "alert",
            "apns-priority": wake ? "5" : "10",
            // A burst shows one banner, and a stale one is dropped after a day.
            ...(wake ? {} : { "apns-collapse-id": "new-message", "apns-expiration": String(Math.floor(Date.now() / 1000) + 86400) }),
        },
        body: JSON.stringify(payload),
    });
    if (res.ok) return "sent";
    const reason = await res.json().then((b) => b.reason, () => "");
    console.log("apns", res.status, reason);
    return res.status === 410 || DEAD.has(reason) ? "dead" : "error";
}

// Silent pushes to this minute's bucket, so the app fetches mail from servers without push.
export async function heartbeat(env, now = Date.now()) {
    const bucket = Math.floor(now / 60000) % BUCKETS;
    const { results } = await env.DB.prepare(
        "SELECT token, sandbox FROM devices WHERE bucket = ? ORDER BY random() LIMIT ?").bind(bucket, PER_RUN).all();
    const sent = await Promise.allSettled(results.map((row) => sendAPNs(env, { token: row.token, sandbox: row.sandbox === 1 }, WAKE)));
    const dead = results.filter((_, i) => sent[i].value === "dead").map((row) => row.token);
    if (dead.length) {
        await env.DB.prepare(`DELETE FROM devices WHERE token IN (${dead.map(() => "?").join(",")})`).bind(...dead).run();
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

// shortcut: a token APNs accepts is a real device of this app, but one client can still register many real tokens it
// owns; App Attest would bind registrations to genuine installs if that ever happens.
export async function register(request, env) {
    // Per Cloudflare location and approximate, which is enough to stop one client from flooding.
    const { success } = await env.REGISTER_LIMITER.limit({ key: limiterKey(request.headers.get("cf-connecting-ip")) });
    if (!success) return new Response("slow down", { status: 429 });
    if (Number(request.headers.get("content-length") ?? 0) > 1024) return new Response("too large", { status: 413 });
    let device;
    try {
        const body = await request.text();
        if (body.length > 1024) return new Response("too large", { status: 413 });
        device = await decryptToken(body.trim(), JSON.parse(env.BRIDGE_PRIVATE_JWK));
    } catch {
        return new Response("bad token", { status: 400 });
    }
    if (await env.DB.prepare("SELECT 1 FROM devices WHERE token = ?").bind(device.token).first()) {
        return new Response(null, { status: 204 });
    }
    // Only a token APNs accepts for this app gets a row, so made-up or foreign tokens never fill the table.
    if ((await sendAPNs(env, device, WAKE)) !== "sent") return new Response("rejected by APNs", { status: 422 });
    // A token keeps its bucket, so re-registering on every launch doesn't shift its heartbeat.
    await env.DB.prepare("INSERT INTO devices (token, sandbox, bucket) VALUES (?, ?, ?) ON CONFLICT (token) DO NOTHING")
        .bind(device.token, device.sandbox ? 1 : 0, Math.floor(Math.random() * BUCKETS)).run();
    return new Response(null, { status: 204 });
}

export default {
    async fetch(request, env) {
        const url = new URL(request.url);
        if (request.method !== "POST") return new Response("Digues push bridge\n");
        if (url.pathname === "/register") return register(request, env);
        if (!(await checkVapid(request.headers.get("authorization"), env.NOTIFIERS_VAPID_KEY, url.origin))) {
            // Not a 4xx: notifiers turns those into 410 and the relay would drop a good token if our key were wrong.
            return new Response("unauthorized", { status: 503 });
        }

        let device;
        try {
            device = await decryptToken(url.pathname.slice(1), JSON.parse(env.BRIDGE_PRIVATE_JWK));
        } catch {
            // 404 makes notifiers answer 410, so the relay forgets this token.
            return new Response("unknown token", { status: 404 });
        }
        const result = await sendAPNs(env, device, ALERT);
        if (result === "sent") return new Response(null, { status: 201 });
        // The token is dead: 404 lets the relay drop it.
        return result === "dead" ? new Response("gone", { status: 404 }) : new Response("apns error", { status: 502 });
    },

    async scheduled(_controller, env, ctx) {
        ctx.waitUntil(heartbeat(env));
    },
};

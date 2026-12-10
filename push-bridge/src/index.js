// Push bridge: turns the Web Push "ping" that notifications.delta.chat sends into an APNs alert for Digues.
// The APNs token travels encrypted in the URL path, so the bridge keeps no state.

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
    const token = sandbox ? text.slice(8) : text;
    if (!/^[0-9a-f]{32,200}$/i.test(token)) throw new Error("bad token");
    return { token, sandbox };
}

// RFC 8292: "vapid t=<jwt>, k=<key>", signed by the key we expect, for our origin, not expired.
export async function checkVapid(header, expectedKey, origin, now = Date.now() / 1000) {
    const m = /^vapid\s+t=([^,\s]+),\s*k=([^,\s]+)/i.exec(header ?? "");
    if (!m || m[2] !== expectedKey) return false;
    const [h, p, s] = m[1].split(".");
    if (!s) return false;
    const key = await crypto.subtle.importKey("raw", b64urlDecode(m[2]), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
    const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, b64urlDecode(s), te.encode(`${h}.${p}`));
    if (!ok) return false;
    const claims = JSON.parse(td.decode(b64urlDecode(p)));
    return claims.aud === origin && claims.exp > now;
}

let cachedJwt = null; // { jwt, issuedAt }; APNs wants it refreshed between 20 and 60 minutes.

async function apnsJwt(env) {
    const now = Math.floor(Date.now() / 1000);
    if (cachedJwt && now - cachedJwt.issuedAt < 30 * 60) return cachedJwt.jwt;
    const pem = env.APNS_KEY.replace(/-----[^-]+-----|\s/g, "");
    const key = await crypto.subtle.importKey("pkcs8", b64urlDecode(pem),
        { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
    const head = b64urlEncode(te.encode(JSON.stringify({ alg: "ES256", kid: env.APNS_KEY_ID })));
    const body = b64urlEncode(te.encode(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: now })));
    const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, te.encode(`${head}.${body}`));
    cachedJwt = { jwt: `${head}.${body}.${b64urlEncode(sig)}`, issuedAt: now };
    return cachedJwt.jwt;
}

const ALERT = { aps: { alert: { "loc-key": "New message" }, sound: "default", "mutable-content": 1 } };
const WAKE = { aps: { "content-available": 1 } };
export const BUCKETS = 30; // Each device gets a heartbeat every 30 minutes.
// shortcut: the free plan allows 50 outgoing fetches per run, so at most 1500 devices get heartbeats; raise on Workers Paid.
export const PER_RUN = 50;

// Returns "sent", "dead" (APNs says the token is gone) or "error".
async function sendAPNs(env, device, payload) {
    const host = device.sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const wake = payload === WAKE;
    const res = await fetch(`https://${host}/3/device/${device.token}`, {
        method: "POST",
        headers: {
            authorization: `bearer ${await apnsJwt(env)}`,
            "apns-topic": env.APNS_TOPIC,
            "apns-push-type": wake ? "background" : "alert",
            "apns-priority": wake ? "5" : "10",
        },
        body: JSON.stringify(payload),
    });
    if (res.ok) return "sent";
    const reason = await res.text();
    console.log("apns", res.status, reason);
    return res.status === 410 || reason.includes("BadDeviceToken") ? "dead" : "error";
}

// Silent pushes to this minute's bucket, so the app fetches mail from servers without push.
export async function heartbeat(env, now = Date.now()) {
    const bucket = Math.floor(now / 60000) % BUCKETS;
    const { results } = await env.DB.prepare(
        "SELECT token, sandbox FROM devices WHERE bucket = ? ORDER BY random() LIMIT ?").bind(bucket, PER_RUN).all();
    await Promise.all(results.map(async (row) => {
        const device = { token: row.token, sandbox: row.sandbox === 1 };
        if ((await sendAPNs(env, device, WAKE)) === "dead") {
            await env.DB.prepare("DELETE FROM devices WHERE token = ?").bind(row.token).run();
        }
    }));
}

async function register(request, env) {
    let device;
    try {
        device = await decryptToken((await request.text()).trim(), JSON.parse(env.BRIDGE_PRIVATE_JWK));
    } catch {
        return new Response("bad token", { status: 400 });
    }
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
            // The key notifiers signs with is only in its startup log; this is how we learn it.
            console.log("vapid rejected", /k=([^,\s]+)/.exec(request.headers.get("authorization") ?? "")?.[1]);
            return new Response("unauthorized", { status: 401 });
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

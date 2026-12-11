// Mirror of the webxdc app catalogue that xdcget exports: the same files, under apps.digues.me.
// The list is only republished with the apps whose icon and file are already here, so a client never gets a dead link.

export const LIST = "xdcget-lock.json";
export const FIRST_PARTY = "digues-apps.json";
/// Files copied per run; the rest follow on the next runs.
export const BATCH = 40;

const TYPES = { json: "application/json", png: "image/png", jpg: "image/jpeg", svg: "image/svg+xml", xdc: "application/zip" };
const HEADERS = { "strict-transport-security": "max-age=31536000; includeSubDomains", "x-content-type-options": "nosniff" };

/// A plain file name inside the catalogue, never a path.
export const isName = (name) => typeof name === "string" && /^[A-Za-z0-9._-]+$/.test(name) && !name.startsWith(".");

export default {
    async fetch(request, env) {
        if (request.method !== "GET" && request.method !== "HEAD") {
            return new Response(null, { status: 405, headers: { ...HEADERS, allow: "GET, HEAD" } });
        }
        const name = decodeURIComponent(new URL(request.url).pathname.slice(1));
        const object = isName(name) ? await env.APPS.get(name) : null;
        if (!object) return new Response("Not found", { status: 404, headers: HEADERS });
        const ext = name.split(".").pop().toLowerCase();
        return new Response(request.method === "HEAD" ? null : object.body, {
            headers: {
                ...HEADERS,
                "content-type": TYPES[ext] ?? "application/octet-stream",
                // The list changes; icons and apps carry their version in the name.
                "cache-control": name === LIST ? "public, max-age=600" : "public, max-age=604800, immutable",
                etag: object.httpEtag,
            },
        });
    },

    async scheduled(_event, env, ctx) {
        ctx.waitUntil(sync(env, fetch));
    },
};

/// Copies what is missing, then publishes the list of complete apps. A failed upstream read changes nothing.
export async function sync(env, fetcher) {
    const res = await fetcher(env.UPSTREAM + LIST);
    if (!res.ok) return { copied: 0, listed: null };
    let apps;
    try {
        apps = await res.json();
    } catch {
        return { copied: 0, listed: null };
    }
    if (!Array.isArray(apps)) return { copied: 0, listed: null };

    let copied = 0;
    const complete = [];
    for (const app of apps) {
        const names = [app?.cache_relname, app?.icon_relname].filter((n) => n != null);
        if (!isName(app?.cache_relname) || !names.every(isName)) continue;
        let ready = true;
        for (const name of names) {
            if (await env.APPS.head(name)) continue;
            if (copied >= BATCH) {
                ready = false;
                continue;
            }
            copied += 1;
            const file = await fetcher(env.UPSTREAM + name);
            if (!file.ok || !file.body) {
                ready = false;
                continue;
            }
            await env.APPS.put(name, await file.arrayBuffer());
        }
        if (ready) complete.push(app);
    }
    // First-party Digues apps stored directly in R2 stay ahead of upstream apps and are never overwritten.
    const custom = await firstPartyApps(env);
    const seen = new Set(custom.map((a) => a.app_id));
    const merged = [...custom, ...complete.filter((a) => !seen.has(a.app_id))];

    // An empty list would wipe the catalogue in every client; keep the last good one instead.
    if (merged.length > 0) {
        await env.APPS.put(LIST, JSON.stringify(merged), { httpMetadata: { contentType: TYPES.json } });
    }
    return { copied, listed: merged.length };
}

async function firstPartyApps(env) {
    const object = await env.APPS.get(FIRST_PARTY);
    if (!object) return [];
    let apps;
    try {
        const text = typeof object.body === "string" ? object.body : await new Response(object.body).text();
        apps = JSON.parse(text);
    } catch {
        return [];
    }
    if (!Array.isArray(apps)) return [];
    const ready = [];
    for (const app of apps) {
        const names = [app?.cache_relname, app?.icon_relname].filter((n) => n != null);
        if (!app?.app_id || !isName(app?.cache_relname) || !names.every(isName)) continue;
        let ok = true;
        for (const name of names) {
            if (!(await env.APPS.head(name))) ok = false;
        }
        if (ok) ready.push(app);
    }
    return ready;
}

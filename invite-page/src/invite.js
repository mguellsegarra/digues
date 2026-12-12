// Kept out of index.js: a Worker with static assets only accepts handlers as named exports.

export const APP_ID = "6626TRP9F2.dev.ondori.Digues";
export const GET = "https://get.digues.me/";

// Where get.digues.me sends each device; iPhone moves to the App Store once Digues is there.
export const DOWNLOADS = {
    ios: "https://testflight.apple.com/join/54qKKrTZ",
    mac: "https://github.com/mguellsegarra/digues/releases/latest",
    other: "https://digues.me/",
};

// Digues only exists on Apple devices; everyone else goes straight to i.delta.chat.
export function device(userAgent, platform, touchPoints) {
    if (/iPhone|iPad|iPod/.test(userAgent) || (platform === "MacIntel" && touchPoints > 1)) return "ios";
    if (/Macintosh/.test(userAgent)) return "mac";
    return "other";
}

// Keep attacker-controlled fragment names from turning the heading into a paragraph.
export function capName(name, max = 64) {
    if (!name) return "";
    const chars = [...name.trim()];
    return chars.length > max ? chars.slice(0, max - 1).join("").trimEnd() + "…" : chars.join("");
}

// Same choice as the page's script, from the header the preview fetcher sends (usually the sender's language).
export function pickLang(acceptLanguage, known) {
    const tags = (acceptLanguage || "").split(",").map((part) => part.split(";")[0].trim()).filter(Boolean);
    return [...tags, "en"].map((l) => (/^zh/i.test(l) ? "zh-Hans" : l.split("-")[0].toLowerCase())).find((l) => known[l]);
}

export const escapeAttr = (text) =>
    text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

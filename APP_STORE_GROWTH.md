# App Store, Product & Growth Playbook

Working notes adapted from Greg Isenberg's guide (*"How to build a 1 person $80M iOS app company with AI agents"*, based on the `heyyyy` case study of 3 people at $80M/year adapted to 1 person running 6 file-coordinated agents — scout, researcher, builder, tester, pricing, growth — with `complaints.md` as the central file).

Digues already covers the development workflow (`AGENTS.md`, `PRE_TESTFLIGHT_REVIEW.md` dual review, simulator verification with `agent-device` + `scripts/test-peer`, `scripts/check-strings.py` across 25 languages, `unslop`). Below are the parts worth adopting for Digues, what is ruled out, and a compact summary of the reference guide.

## What to adopt for Digues

### 1. Product (native iOS 26 / macOS 26)

- **Apple Foundation Models (on-device AI, 100% private, free):** fits Digues's privacy model (nothing leaves the device, works offline, zero cost). Candidate features: summarize long chats or unread messages, summarize transcribed voice notes, or quick structured extractions, with a clean fallback on devices without Apple Intelligence.
- **App Intents (Siri, Shortcuts, Spotlight):** none in the repo yet. Expose core actions: send a message, open a chat, toggle Go Offline, read unread messages.
- **`complaints.md` for Delta Chat iOS and privacy messengers:** scrape 1-3 star App Store reviews and Reddit/forum threads to document real user friction (onboarding, second device setup, notifications, UI) and use it to prioritize product work and App Store copy.

### 2. App Store launch prep (graduating from TestFlight)

- **Automated screenshots across all app languages:** implemented in `scripts/appstore-screenshots/` (`README.md`, `locales.json`, `prepare_locale_db.py`, `mock_transcribe.py`, `render_slides.py`, `upload_asc_screenshots.py`) for all 13 App Store locales across `APP_IPHONE_67` (`1290x2796`) and `APP_IPHONE_DUO` (`2853x2007`), using the Valls demo seed in `build/appstore-screenshots-seed/`.
- **Free ASO:** fill all 10 locale slots indexed by the US App Store and set up Custom Product Pages tied to concrete search intents (native Delta Chat client vs. private messaging without a phone number).
- **App Store Connect CLI (`asc`):** manage metadata, screenshots, and TestFlight notes while strictly keeping the `whatsNew` upload order documented in `AGENTS.md`.
- **Production App Review checklist:** extend `PRE_TESTFLIGHT_REVIEW.md` with permission strings, legal links, account deletion, and a clear reviewer note explaining how to test a chat over `chatmail` in 30 seconds.

### 3. Distribution and post-launch (lightweight)

- **Short demo videos (visible product, not protocol):** 10-second clips or slideshows showing concrete features (account without a phone number in 2 taps, link tracking & EXIF stripping, native speed, animations, Minai) and tracking what drives real interest.
- **Periodic feedback loop:** collect App Store reviews, TestFlight feedback, and GitHub issues, update `complaints.md`, and draft replies.

## Ruled out for Digues

- **Hard paywall, Superwall, aggressive trials, web quiz funnels:** incompatible with GPL-3.0 and the Delta Chat community (if monetized later, optional support or donations only).
- **Sentry / TelemetryDeck:** conflicts with "The app keeps no logs" (`AGENTS.md`); stick to Apple's opt-in crash logs.
- **Paid UGC creators, Spark Ads, AI avatars:** poor fit for an open-source privacy audience; favor authentic demos and communities (Delta Chat, Reddit, Mastodon, Hacker News).

## Reference summary of the original guide

- **Setup:** Mac + Xcode + Apple Developer Program ($99/year) + Apple Small Business Program (15% commission + free access to Apple Private Cloud Compute). Agents connected via `xcrun mcpbridge`, `XcodeBuildMCP`, `SwiftUI Pro` skill, and App Store Connect CLI (`asc`).
- **Scout:** find opportunities in aging apps with real revenue, rating < 3.5, and > 6 months without updates; check keywords, Meta Ad Library, and watch for traps.
- **Researcher:** scrape reviews (US, UK, CA, AU) with `app-store-scraper`, cluster 1-2 star reviews into the top 5 literal complaints (`complaints.md`), check 3-star reviews (what is missing) and 4-5 star reviews (what not to break), and search Reddit for `"alternative to [app]"` threads.
- **Builder:** build SwiftUI screen by screen addressing `complaints.md`, visually verify in the simulator after every change, keep a `taste/` folder of reference screenshots, use native controls, `unslop`, cross-model review, on-device AI (Apple Foundation Models), App Intents, and an import button.
- **Tester:** one Maestro flow per complaint across multiple screen sizes, count taps in the core flow, recruit early TestFlight testers from Reddit, and run a pre-submission App Review audit.
- **Pricing:** RevenueCat + Superwall, paywall after the first win, hard paywall, annual plan by default, clear trial timeline with reminder, win-back offers.
- **Growth:**
  - *Content format fit:* scrape TikTok outlier videos every Monday (Apify MCP), 80/20 rule, post daily, log results in `formats.md`.
  - *Creators:* hire small creators on fresh dedicated app accounts once a format works 3 times in a row.
  - *ASO:* automated screenshots (`fastlane snapshot` + `frameit`) where each screenshot answers a complaint, early localization (~10 languages), use all 10 US App Store locale slots, and Custom Product Pages tied to keywords.
  - *Paid / web:* Spark Ads only on validated videos, Apple Ads pointing to Custom Product Pages, web quiz on Framer.
- **Post-launch:** 3 recurring agent departments (customers/reviews, content, App Store) backed by a 3-file memory (`facts`, `logbook`, `lessons`, `gbrain` style), reviewed ~20 min/day.

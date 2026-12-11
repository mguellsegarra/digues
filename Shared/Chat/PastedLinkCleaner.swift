import Chatmail
import Foundation

enum PastedLinkCleaner {
    static let preferenceKey = "cleanPastedLinks"
    static let receivedKey = "cleanReceivedLinks"

    /// Received text with tracking removed, or nil when nothing changes. Only the display changes; core keeps the original.
    @MainActor static func cleanedReceived(_ message: ChatMessage, enabled: Bool) -> String? {
        message.isOutgoing || message.isInfo ? nil : cleanedShown(message.text, enabled: enabled)
    }

    /// Received text for display (quotes, previews) without tracking, or nil when nothing changes. Code stays as sent.
    @MainActor static func cleanedShown(_ text: String, enabled: Bool) -> String? {
        guard enabled, text.contains("://"), text.contains("?") || text.contains("/ref=") else { return nil }
        // A row reads this many times per pass; a new filter list empties the cache.
        let key = text
        if let cached = receivedCache[key] { return cached }
        let cleaned = clean(text, filter: TrackingFilterStore.shared.filter, skipping: codeRanges(text))
        let result = cleaned == text ? nil : cleaned
        if receivedCache.count > 500 { receivedCache.removeAll() }
        receivedCache.updateValue(result, forKey: key)
        return result
    }

    @MainActor private static var receivedCache: [String: String?] = [:]

    /// A refreshed list may clean differently, even at the same address.
    @MainActor static func forgetReceived() { receivedCache.removeAll() }

    /// Parts of `original`'s links that cleaning removes, for highlighting: whole `?name=value` / `&name=value` items.
    /// A link that changed otherwise (an unwrapped redirect, a cut path) is marked whole.
    static func removedRanges(in original: String, filter: TrackingFilter? = nil) -> [Range<String.Index>] {
        let code = codeRanges(original)
        return MessageLinks.matches(in: original).flatMap { match -> [Range<String.Index>] in
            guard !code.contains(where: { NSIntersectionRange($0, match.range).length > 0 }),
                let range = Range(match.range, in: original)
            else { return [] }
            let link = original[range]
            let cleaned = clean(String(link), filter: filter)
            guard cleaned != link else { return [] }
            let kept = parts(cleaned[...])
            var next = 0
            var removed: [Range<String.Index>] = []
            for part in parts(link) {
                // The first kept item takes over the `?` of a removed one, so compare without the separator.
                if next < kept.count,
                    part.dropFirst(part.first == "?" || part.first == "&" ? 1 : 0)
                        == kept[next].dropFirst(kept[next].first == "?" || kept[next].first == "&" ? 1 : 0)
                {
                    next += 1
                } else {
                    removed.append(part.startIndex..<part.endIndex)
                }
            }
            return next == kept.count && removed.allSatisfy({ $0.lowerBound > link.startIndex }) ? removed : [range]
        }
    }

    /// Inline code and fenced blocks, whose links are shown as sent.
    static func codeRanges(_ text: String) -> [NSRange] {
        guard text.contains("`") else { return [] }
        var ranges = MessageMarkup.sourceStyles(text).styles.filter { $0.1.contains(.code) }.map(\.0)
        let source = text as NSString
        var fence: Int?
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length), options: .byLines) { line, range, _, _ in
            guard line?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true else { return }
            if let start = fence {
                ranges.append(NSRange(location: start, length: NSMaxRange(range) - start))
                fence = nil
            } else {
                fence = range.location
            }
        }
        if let fence { ranges.append(NSRange(location: fence, length: source.length - fence)) }
        return ranges
    }

    /// The address, then each query item and the fragment, every one starting with its `?`, `&` or `#`.
    private static func parts(_ link: Substring) -> [Substring] {
        var parts: [Substring] = []
        var start = link.startIndex
        for index in link.indices where index > link.startIndex && "?&#".contains(link[index]) {
            parts.append(link[start..<index])
            start = index
        }
        parts.append(link[start...])
        return parts
    }

    private struct Rule {
        let domains: [String]
        let names: Set<String>
        let prefixes: [String]

        init(_ domains: String, _ names: String, _ prefixes: String = "") {
            self.domains = domains.split(separator: " ").map(String.init)
            self.names = Set(names.split(separator: " ").map(String.init))
            self.prefixes = prefixes.split(separator: " ").map(String.init)
        }

        func removes(_ name: String) -> Bool {
            names.contains(name) || prefixes.contains(where: name.hasPrefix)
        }
    }

    private static let global = Rule(
        "",
        "fbclid gclid gclsrc dclid wbraid gbraid msclkid yclid twclid ttclid li_fat_id mc_cid mc_eid igshid srsltid s_cid _hsenc _hsmi _openstat vero_conv vero_id oly_anon_id oly_enc_id",
        "utm_ pk_ mtm_ piwik_ hsa_")
    private static let sites = [
        Rule(
            "youtube.com youtu.be",
            "si is feature pp ab_channel embeds_referring_euri embeds_referring_origin source_ve_path"),
        Rule("x.com twitter.com", "s t ref_src refsrc ref_url cxt"),
        // Instagram rotates its share token name; scoped here so short keys survive elsewhere.
        Rule(
            "instagram.com",
            "igsh igsi ig_rid ig_mid xmt stkn ndid click_source avpt bqrl cnvx cplk dlrf dmpr evlk exln fqnt gwpx hvrq jplx knvt lqvp mdxt obrf psln rpxt srtk vrfl xtok"
        ),
        Rule("threads.net threads.com", "igsh ig_rid ig_mid xmt stkn"),
        Rule(
            "facebook.com fb.com fb.watch fb.me messenger.com",
            "mibextid rdid share_url refid ref fref hc_ref sfnsn wtsid paipv eav comment_tracking notif_id notif_t extid xmt fb_ref fb_source fb_action_ids fb_action_types",
            "__"),
        Rule("linkedin.com lnkd.in", "trk trackingid lipi midtoken midsig trkemail ebp refid otptoken original_referer rcm"),
        Rule(
            "tiktok.com",
            "_t _r is_from_webapp sender_device sender_web_id web_id u_code tt_from is_copy_url share_app_id share_link_id share_iid ug_btm checksum _d share_region share_author_id social_share_type trackparams"
        ),
        Rule(
            "reddit.com redd.it",
            "share_id ref ref_source ref_campaign entry_point rdt correlation_id _branch_match_id _branch_referrer"),
        Rule("spotify.com", "si nd _branch_match_id _branch_referrer dlsi sp_cid"),
        Rule("music.apple.com", "itsct itscg"),
        Rule("netflix.com", "trackid tctx"),
        Rule("imdb.com", "ref_"),
        Rule("nytimes.com", "smid referringsource sgrp impression_id"),
        Rule("github.com", "reference_location email_source"),
        Rule(
            "bilibili.com b23.tv",
            "share_session_id share_source share_medium share_plat share_tag spm_id_from vd_source buvid unique_k"),
        Rule("twitch.tv", "tt_content tt_medium"),
        Rule("substack.com", "r"),
        Rule("ytimg.com", "sqp rs usqp"),
        Rule(
            "amazon.com amazon.ca amazon.com.mx amazon.com.br amazon.co.uk amazon.ie amazon.de amazon.fr amazon.es amazon.it amazon.nl amazon.se amazon.pl amazon.com.be amazon.co.za amazon.eg amazon.ae amazon.sa amazon.com.tr amazon.in amazon.sg amazon.co.jp amazon.com.au",
            "tag ref ref_ ascsubtag linkcode linkid camp creative creativeasin qid sr sprefix crid dib dib_tag content-id social_share",
            "pf_rd_ pd_rd_"),
        Rule(
            "ebay.com ebay.co.uk ebay.de ebay.es ebay.fr ebay.it ebay.ca ebay.com.au ebay.at ebay.ch ebay.ie ebay.be ebay.nl ebay.pl ebay.com.sg ebay.com.hk ebay.com.my ebay.ph",
            "mkcid mkevt mkrid ssspo sssrc ssuid campid toolid customid mkpid ul_noapp amdata"),
        Rule(
            "aliexpress.com aliexpress.us aliexpress.ru",
            "spm scm aff_platform aff_trace_key aff_fcid aff_fsk terminal_id pdp_npi gatewayadapt algo_pvid algo_exp_id utparam-url"
        ),
    ]
    // Lowercased host + path of known redirect wrappers → query names that carry the destination.
    private static let redirects: [(String, [String])] = [
        (#"^(www\.)?google\.(com|cat|(com?\.)?[a-z]{2})/url$"#, ["url", "q"]),
        (#"^(www\.|m\.)?youtube\.com/redirect$"#, ["q"]),
        (#"^lm?\.facebook\.com/l\.php$"#, ["u"]),
        (#"^l\.instagram\.com/?$"#, ["u"]),
        (#"^out\.reddit\.com/"#, ["url"]),
        (#"^duckduckgo\.com/l/?$"#, ["uddg"]),
        (#"^steamcommunity\.com/linkfilter/?$"#, ["url", "u"]),
        (#"^(www\.)?linkedin\.com/(redir/redirect|safety/go)/?$"#, ["url"]),
        (#"^[a-z0-9-]+\.safelinks\.protection\.outlook\.com/"#, ["url"]),
    ]

    private static func unwrapped(_ raw: String) -> String? {
        guard let parts = URLComponents(string: raw), let host = parts.host?.lowercased() else { return nil }
        let place = host + parts.path.lowercased()
        guard let names = redirects.first(where: { place.range(of: $0.0, options: .regularExpression) != nil })?.1,
            let target = parts.queryItems?.lazy.compactMap({ names.contains($0.name) ? $0.value : nil }).first(where: {
                // Printable ASCII only: no other schemes, spaces or bidi tricks in the destination.
                $0.range(of: #"^https?://[!-~]+$"#, options: [.regularExpression, .caseInsensitive]) != nil
            }),
            // The recipient's link detector must still see the whole destination as one link.
            MessageLinks.matches(in: target).map(\.range) == [NSRange(target.startIndex..., in: target)],
            URL(string: target, encodingInvalidCharacters: false)?.host(percentEncoded: false)?.isEmpty == false
        else { return nil }
        // Browsers carry the wrapper's fragment across the redirect when the destination has none.
        guard let fragment = parts.percentEncodedFragment, !target.contains("#") else { return target }
        return target + "#" + fragment
    }

    static func clean(_ text: String, filter: TrackingFilter? = nil, skipping: [NSRange] = []) -> String {
        guard text.contains("?") || text.contains("/ref=") else { return text }
        let source = text as NSString
        let result = NSMutableString(string: text)
        for match in MessageLinks.matches(in: text).reversed()
        where !skipping.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
            let original = source.substring(with: match.range)
            guard original.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
            var raw = original
            for _ in 0..<3 {
                guard let next = unwrapped(raw) else { break }
                raw = next
            }
            guard let host = (raw == original ? match.url : URL(string: raw))?.host()?.lowercased() else { continue }
            let afterFilter = filter?.clean(raw, host: host) ?? raw
            let site = sites.first { rule in
                rule.domains.contains { host == $0 || host.hasSuffix("." + $0) }
            }
            let fragment = afterFilter.firstIndex(of: "#") ?? afterFilter.endIndex
            let address = afterFilter[..<fragment]
            let query = address.firstIndex(of: "?") ?? address.endIndex
            var base = address[..<query]
            if site?.domains.contains("amazon.com") == true, let ref = base.range(of: "/ref=") {
                base = base[..<ref.lowerBound]
            }
            var cleaned = String(base)
            if query < address.endIndex {
                let items = address[address.index(after: query)...].split(separator: "&", omittingEmptySubsequences: false)
                let kept = items.filter { item in
                    let name = item.prefix { $0 != "=" }.lowercased()
                    return !global.removes(name) && site?.removes(name) != true
                }
                if !kept.isEmpty { cleaned += "?" + kept.joined(separator: "&") }
            }
            cleaned += afterFilter[fragment...]
            if cleaned != original { result.replaceCharacters(in: match.range, with: cleaned) }
        }
        return result as String
    }
}

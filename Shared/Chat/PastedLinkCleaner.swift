import Foundation

enum PastedLinkCleaner {
    static let preferenceKey = "cleanPastedLinks"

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
        Rule("youtube.com youtu.be", "si feature pp ab_channel embeds_referring_euri source_ve_path"),
        Rule("x.com twitter.com", "s t ref_src ref_url"),
        Rule("instagram.com threads.net threads.com", "igsh ig_rid ig_mid xmt"),
        Rule(
            "facebook.com fb.com fb.watch fb.me messenger.com",
            "mibextid rdid share_url refid ref fref hc_ref sfnsn wtsid paipv eav comment_tracking notif_id notif_t", "__"),
        Rule("linkedin.com lnkd.in", "trk trackingid lipi midtoken midsig trkemail ebp refid otptoken original_referer rcm"),
        Rule(
            "tiktok.com",
            "_t _r is_from_webapp sender_device sender_web_id web_id u_code tt_from is_copy_url share_app_id share_link_id share_iid ug_btm checksum"
        ),
        Rule("reddit.com redd.it", "share_id ref ref_source rdt correlation_id"),
        Rule("spotify.com", "si nd _branch_match_id _branch_referrer"),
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

    static func clean(_ text: String, filter: TrackingFilter? = nil) -> String {
        guard text.contains("?") || text.contains("/ref=") else { return text }
        let source = text as NSString
        let result = NSMutableString(string: text)
        for match in MessageLinks.matches(in: text).reversed() {
            let raw = source.substring(with: match.range)
            guard raw.range(of: #"^https?://"#, options: [.regularExpression, .caseInsensitive]) != nil,
                let host = match.url.host()?.lowercased()
            else { continue }
            if let filter {
                result.replaceCharacters(in: match.range, with: filter.clean(raw, host: host))
                continue
            }
            let site = sites.first { rule in
                rule.domains.contains { host == $0 || host.hasSuffix("." + $0) }
            }
            let fragment = raw.firstIndex(of: "#") ?? raw.endIndex
            let address = raw[..<fragment]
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
            cleaned += raw[fragment...]
            if cleaned != raw { result.replaceCharacters(in: match.range, with: cleaned) }
        }
        return result as String
    }
}

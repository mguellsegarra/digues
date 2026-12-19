package dev.ondori.digues.domain

internal val parameterRules = listOf(
    ParameterRule("", "fbclid gclid gclsrc dclid wbraid gbraid msclkid yclid twclid ttclid li_fat_id mc_cid mc_eid igshid srsltid s_cid _hsenc _hsmi _openstat vero_conv vero_id oly_anon_id oly_enc_id", "utm_ pk_ mtm_ piwik_ hsa_"),
    ParameterRule("youtube.com youtu.be", "si is feature pp ab_channel embeds_referring_euri embeds_referring_origin source_ve_path"),
    ParameterRule("x.com twitter.com", "s t ref_src refsrc ref_url cxt"),
    ParameterRule("instagram.com", "igsh igsi ig_rid ig_mid xmt stkn ndid click_source avpt bqrl cnvx cplk dlrf dmpr evlk exln fqnt gwpx hvrq jplx knvt lqvp mdxt obrf psln rpxt srtk vrfl xtok"),
    ParameterRule("threads.net threads.com", "igsh ig_rid ig_mid xmt stkn"),
    ParameterRule("facebook.com fb.com fb.watch fb.me messenger.com", "mibextid rdid share_url refid ref fref hc_ref sfnsn wtsid paipv eav comment_tracking notif_id notif_t extid xmt fb_ref fb_source fb_action_ids fb_action_types", "__"),
    ParameterRule("linkedin.com lnkd.in", "trk trackingid lipi midtoken midsig trkemail ebp refid otptoken original_referer rcm"),
    ParameterRule("tiktok.com", "_t _r is_from_webapp sender_device sender_web_id web_id u_code tt_from is_copy_url share_app_id share_link_id share_iid ug_btm checksum _d share_region share_author_id social_share_type trackparams"),
    ParameterRule("reddit.com redd.it", "share_id ref ref_source ref_campaign entry_point rdt correlation_id _branch_match_id _branch_referrer"),
    ParameterRule("spotify.com", "si nd _branch_match_id _branch_referrer dlsi sp_cid"),
    ParameterRule("music.apple.com", "itsct itscg"),
    ParameterRule("netflix.com", "trackid tctx"),
    ParameterRule("imdb.com", "ref_"),
    ParameterRule("nytimes.com", "smid referringsource sgrp impression_id"),
    ParameterRule("github.com", "reference_location email_source"),
    ParameterRule("bilibili.com b23.tv", "share_session_id share_source share_medium share_plat share_tag spm_id_from vd_source buvid unique_k"),
    ParameterRule("twitch.tv", "tt_content tt_medium"),
    ParameterRule("substack.com", "r"),
    ParameterRule("ytimg.com", "sqp rs usqp"),
    ParameterRule("amazon.com amazon.ca amazon.com.mx amazon.com.br amazon.co.uk amazon.ie amazon.de amazon.fr amazon.es amazon.it amazon.nl amazon.se amazon.pl amazon.com.be amazon.co.za amazon.eg amazon.ae amazon.sa amazon.com.tr amazon.in amazon.sg amazon.co.jp amazon.com.au", "tag ref ref_ ascsubtag linkcode linkid camp creative creativeasin qid sr sprefix crid dib dib_tag content-id social_share", "pf_rd_ pd_rd_"),
    ParameterRule("ebay.com ebay.co.uk ebay.de ebay.es ebay.fr ebay.it ebay.ca ebay.com.au ebay.at ebay.ch ebay.ie ebay.be ebay.nl ebay.pl ebay.com.sg ebay.com.hk ebay.com.my ebay.ph", "mkcid mkevt mkrid ssspo sssrc ssuid campid toolid customid mkpid ul_noapp amdata"),
    ParameterRule("aliexpress.com aliexpress.us aliexpress.ru", "spm scm aff_platform aff_trace_key aff_fcid aff_fsk terminal_id pdp_npi gatewayadapt algo_pvid algo_exp_id utparam-url"),
)

internal val redirectWrappers = listOf(
    Regex("^(www\\.)?google\\.(com|cat|(com?\\.)?[a-z]{2})/url$") to setOf("url", "q"),
    Regex("^(www\\.|m\\.)?youtube\\.com/redirect$") to setOf("q"),
    Regex("^lm?\\.facebook\\.com/l\\.php$") to setOf("u"),
    Regex("^l\\.instagram\\.com/?$") to setOf("u"),
    Regex("^out\\.reddit\\.com/") to setOf("url"),
    Regex("^duckduckgo\\.com/l/?$") to setOf("uddg"),
    Regex("^steamcommunity\\.com/linkfilter/?$") to setOf("url", "u"),
    Regex("^(www\\.)?linkedin\\.com/(redir/redirect|safety/go)/?$") to setOf("url"),
    Regex("^[a-z0-9-]+\\.safelinks\\.protection\\.outlook\\.com/") to setOf("url"),
)

package dev.ondori.digues.domain

import kotlinx.serialization.Serializable

@Serializable
internal data class Appearance(
    val preset: String = "default",
    val accent: Int? = null,
    val outgoing: Int? = null,
    val incoming: Int? = null,
    val radius: Float = 17f,
    val wallpaper: String = "pattern",
    val topColor: Int? = null,
    val bottomColor: Int? = null,
    val image: String? = null,
    val blurred: Boolean = false,
    val dimmed: Boolean = false,
    val intensity: Float? = null,
    val backgroundColors: List<Int> = emptyList(),
    val messageColors: List<Int> = emptyList(),
    val customMessageColors: Boolean = false
)

@Serializable
internal data class UserOptions(
    val language: String = "",
    val voicePlaybackSpeed: Float = 1f,
    val night: String = "system",
    val nightFrom: Int = 1320,
    val nightUntil: Int = 420,
    val brightnessThreshold: Float = .25f,
    val lightPalette: String = "classic",
    val darkPalette: String = "nightBlue",
    val themeId: String = "home",
    val themes: List<SavedTheme> = emptyList(),
    val overrides: Map<String, Appearance> = emptyMap(),
    val wallpaperGallery: Map<String, List<Appearance>> = emptyMap(),
    val messageSize: Int? = null,
    val largeEmoji: Boolean = true,
    val tapEdges: Boolean = true,
    val launcher: String = "Default",
    val style: Appearance = Appearance(),
    val contactsTab: Boolean = true,
    val bottomBar: Boolean = true,
    val offline: Boolean = false,
    val hideInRecents: Boolean = false,
    val relayCalls: Boolean = false,
    val notifications: Boolean = true,
    val notificationPrompted: Boolean = false,
    val notificationPreview: Boolean = true,
    val notificationSound: Boolean = true,
    val notificationBadge: Boolean = true,
    val background: Boolean = false,
    val linkCleaner: Boolean = false,
    val cleanReceived: Boolean = false,
    val stripMetadata: Boolean = true,
    val inAppBrowser: Boolean = true,
    val appLinks: Boolean = true,
    val loadPreviews: Boolean = false,
    val sendPreviews: Boolean = true,
    val trackingLists: List<String> = emptyList(),
    val reduceMotion: Boolean = false,
    val autoPlay: Boolean = true,
    val autoPlayVideos: Boolean = true,
    val preloadMedia: Boolean = true,
    val animateStickers: Boolean = true,
    val powerThreshold: Int = 15,
    val compression: String = "standard",
    val transcription: String = "device",
    val transcriptionUrl: String = "",
    val transcriptionModel: String = "whisper-large-v3-turbo",
    val transcriptionLanguage: String = "",
    val narrationOrigin: String? = null,
    val dictationEnabled: Boolean = false,
    val dictationMode: Boolean = false,
    val dictationCasual: Boolean = false,
    val customCatalog: String? = null,
    val catalogUrl: String = "https://apps.digues.me/",
    val profiles: Map<Long, ProfileOptions> = emptyMap()
) {
    fun profile(id: Long) = profiles[id] ?: ProfileOptions()
}

@Serializable
internal data class ProfileOptions(
    val lastBackup: Long? = null,
    val folders: List<Folder> = emptyList(),
    val allChatsPosition: Int = 0,
    val silentChats: Set<Long> = emptySet(),
    val showTags: Boolean = false,
    val folderRevision: Double? = null,
    val folderSync: FolderLink? = null,
    val archiveHidden: Boolean = false,
    val pinnedOrder: List<Long> = emptyList(),
    val chatStyles: Map<Long, Appearance> = emptyMap(),
    val darkChatStyles: Map<Long, Appearance> = emptyMap(),
    val savedWallpapers: Map<Long, List<Appearance>> = emptyMap(),
    val hiddenPreviews: List<Long> = emptyList(),
    val mentions: MentionUsage = MentionUsage(),
    val recentSearches: List<Long> = emptyList(),
    val recentEmoji: List<String> = emptyList(),
    val composerPage: Int = 0,
    val emojiUsage: Map<String, Int> = emptyMap(),
    val stickerOrder: List<String> = emptyList(),
    val stickerRevisions: Map<String, PackSource> = emptyMap(),
    val animatedEmoji: String? = null,
    val recentStickers: List<String> = emptyList(),
    val favoriteStickers: List<String> = emptyList(),
    val favoriteGifs: List<Long> = emptyList(),
    val liveUntil: Map<Long, Long> = emptyMap(),
    val pins: List<AppPin> = listOf(AppPin.poll),
    val recentApps: List<Long> = emptyList(),
    val pendingPolls: Map<Long, PollDraft> = emptyMap(),
    val anonymousPolls: Map<Long, String> = emptyMap()
)

internal object VoicePlaybackRate {
    private val rates = floatArrayOf(1f, 1.5f, 2f)
    fun valid(saved: Float) = rates.firstOrNull { it == saved } ?: rates.first()
    fun next(rate: Float) = rates.firstOrNull { it > rate } ?: rates.first()
}

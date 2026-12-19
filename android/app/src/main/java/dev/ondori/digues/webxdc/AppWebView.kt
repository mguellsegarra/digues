package dev.ondori.digues.webxdc

import android.app.Activity
import android.content.res.Configuration
import android.view.ContextThemeWrapper
import android.webkit.WebView
import dev.ondori.digues.R

// Each mini-app keeps its document (and unsent edits) across appearance changes.
internal class AppWebView(activity: Activity, private var night: Boolean) :
    WebView(ContextThemeWrapper(activity, themeFor(night))) {

    init {
        setBackgroundColor(if (night) android.graphics.Color.BLACK else android.graphics.Color.WHITE)
    }

    fun setAppearance(dark: Boolean) {
        if (night == dark) return
        night = dark
        context.setTheme(themeFor(dark))
        setBackgroundColor(if (dark) android.graphics.Color.BLACK else android.graphics.Color.WHITE)
        dispatchConfigurationChanged(Configuration(resources.configuration).apply {
            val mode = if (dark) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
            uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or mode
        })
    }

    companion object {
        private fun themeFor(dark: Boolean) = if (dark) R.style.Theme_Digues_WebDark else R.style.Theme_Digues_WebLight
    }
}

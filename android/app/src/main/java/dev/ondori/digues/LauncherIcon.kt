package dev.ondori.digues

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import kotlinx.coroutines.*

internal enum class LauncherIcon(val label: Int, val artwork: Int) {
    Default(R.string.d_default, R.drawable.minai),
    Aqua(R.string.d_aqua, R.drawable.icon_aqua),
    Sunset(R.string.d_sunset, R.drawable.icon_sunset),
    Mono(R.string.d_mono, R.drawable.icon_mono),
    Light(R.string.d_light, R.drawable.icon_light),
    Black(R.string.d_black, R.drawable.icon_black),
    Ocean(R.string.d_ocean, R.drawable.icon_ocean),
    Forest(R.string.d_forest, R.drawable.icon_forest),
    Dusk(R.string.d_dusk, R.drawable.icon_dusk),
    Aurora(R.string.d_aurora, R.drawable.icon_aurora),
    Ink(R.string.d_ink, R.drawable.icon_ink),
    Rainbow(R.string.d_rainbow, R.drawable.icon_rainbow),
    Pixel(R.string.d_pixel, R.drawable.icon_pixel),
    Neon(R.string.d_neon, R.drawable.icon_neon),
    Minai(R.string.d_minai, R.drawable.icon_minai);

    private fun component(app: Context) =
        ComponentName(app.packageName, app.packageName + ".Digues" + if (this == Default) "" else name)

    suspend fun activate(context: Context) = withContext(Dispatchers.IO) {
        val manager = context.packageManager
        val changes = (listOf(this@LauncherIcon) + entries.filterNot { it == this@LauncherIcon }).mapNotNull { icon ->
            val alias = icon.component(context)
            val state = manager.getComponentEnabledSetting(alias)
            val enabled = state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && icon == Default
            val show = icon == this@LauncherIcon
            if (show == enabled) null else alias to if (show) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        }
        if (changes.isNotEmpty()) {
            if (Build.VERSION.SDK_INT >= 33) manager.setComponentEnabledSettings(changes.map { (alias, state) ->
                PackageManager.ComponentEnabledSetting(alias, state, PackageManager.DONT_KILL_APP)
            }) else for ((alias, state) in changes) manager.setComponentEnabledSetting(alias, state, PackageManager.DONT_KILL_APP)
        }
    }
}

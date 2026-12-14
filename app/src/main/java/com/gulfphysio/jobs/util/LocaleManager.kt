package com.gulfphysio.jobs.util

import android.content.Context
import android.content.res.Configuration
import android.os.LocaleList
import androidx.appcompat.app.AppCompatDelegate
import androidx.core.os.LocaleListCompat
import java.util.Locale

/**
 * Instant in-app language switching. AppCompat applies the locale (and RTL/LTR direction) to every
 * activity in place; the choice is also mirrored to SharedPreferences so background work
 * (notifications after a reboot, etc.) can render text in the chosen language.
 */
object LocaleManager {
    const val ENGLISH = "en"
    const val ARABIC = "ar"
    private const val PREFS = "locale_prefs"
    private const val KEY = "app_language"

    fun setLanguage(context: Context, tag: String) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, tag).apply()
        AppCompatDelegate.setApplicationLocales(LocaleListCompat.forLanguageTags(tag))
    }

    fun currentLanguage(context: Context): String {
        val fromAppCompat = AppCompatDelegate.getApplicationLocales().get(0)?.language
        return fromAppCompat
            ?: context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
            ?: Locale.getDefault().language.takeIf { it == ARABIC }
            ?: ENGLISH
    }

    fun toggle(context: Context) =
        setLanguage(context, if (currentLanguage(context) == ARABIC) ENGLISH else ARABIC)

    /** A context whose resources use the app language; for notifications built in the background. */
    fun localizedContext(context: Context): Context {
        val lang = currentLanguage(context)
        val config = Configuration(context.resources.configuration)
        config.setLocales(LocaleList.forLanguageTags(lang))
        config.setLayoutDirection(Locale.forLanguageTag(lang))
        return context.createConfigurationContext(config)
    }
}

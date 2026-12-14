package com.gulfphysio.jobs.data.prefs

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.gulfphysio.jobs.BuildConfig
import dagger.hilt.android.qualifiers.ApplicationContext
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import javax.inject.Inject
import javax.inject.Singleton

private val Context.dataStore: DataStore<Preferences> by preferencesDataStore(name = "settings")

data class AppSettings(
    val backendUrl: String,
    val apiKey: String,
    val recipients: List<String>,
    val emailEnabled: Boolean,
    val notificationPermissionAsked: Boolean,
)

@Singleton
class SettingsRepository @Inject constructor(
    @ApplicationContext private val context: Context,
) {
    private object Keys {
        val BACKEND_URL = stringPreferencesKey("backend_url")
        val API_KEY = stringPreferencesKey("api_key")
        val RECIPIENTS = stringPreferencesKey("recipients")
        val EMAIL_ENABLED = booleanPreferencesKey("email_enabled")
        val NOTIF_ASKED = booleanPreferencesKey("notif_permission_asked")
    }

    val settings: Flow<AppSettings> = context.dataStore.data.map { p ->
        AppSettings(
            backendUrl = p[Keys.BACKEND_URL] ?: BuildConfig.BACKEND_BASE_URL,
            apiKey = p[Keys.API_KEY] ?: BuildConfig.BACKEND_API_KEY,
            recipients = p[Keys.RECIPIENTS]?.split('\n')?.filter { it.isNotBlank() } ?: DEFAULT_RECIPIENTS,
            emailEnabled = p[Keys.EMAIL_ENABLED] ?: true,
            notificationPermissionAsked = p[Keys.NOTIF_ASKED] ?: false,
        )
    }

    suspend fun updateServer(url: String, apiKey: String) = context.dataStore.edit {
        it[Keys.BACKEND_URL] = url.trim()
        it[Keys.API_KEY] = apiKey.trim()
    }

    suspend fun updateEmail(recipients: List<String>, enabled: Boolean) = context.dataStore.edit {
        it[Keys.RECIPIENTS] = recipients.map(String::trim).filter(String::isNotEmpty).distinct().joinToString("\n")
        it[Keys.EMAIL_ENABLED] = enabled
    }

    suspend fun markNotificationPermissionAsked() = context.dataStore.edit { it[Keys.NOTIF_ASKED] = true }

    companion object {
        /** Recipients live in the backend (GitHub secret EMAIL_RECIPIENTS); none are hard-coded here. */
        val DEFAULT_RECIPIENTS: List<String> = emptyList()
    }
}

package com.gulfphysio.jobs.data.remote

import com.gulfphysio.jobs.data.prefs.SettingsRepository
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException
import javax.inject.Inject
import javax.inject.Singleton

/**
 * Points every request at the server URL saved in Settings (so it can be changed without a rebuild)
 * and adds the API key header. Runs on OkHttp's background threads only.
 */
@Singleton
class BackendInterceptor @Inject constructor(
    private val settings: SettingsRepository,
) : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val current = runBlocking { settings.settings.first() }
        val base = current.backendUrl.trim().let { if (it.endsWith("/")) it else "$it/" }.toHttpUrlOrNull()
            ?: throw IOException("Invalid server URL: ${current.backendUrl}")
        val original = chain.request()
        val relative = original.url.encodedPath.removePrefix("/") +
            (original.url.encodedQuery?.let { "?$it" } ?: "")
        val target = base.resolve(relative) ?: throw IOException("Cannot resolve $relative")
        val request = original.newBuilder()
            .url(target)
            .header("X-Api-Key", current.apiKey)
            .header("Accept", "application/json")
            .build()
        return chain.proceed(request)
    }

    companion object {
        /** Placeholder base for Retrofit; replaced on every call by [BackendInterceptor]. */
        const val PLACEHOLDER_BASE_URL = "http://localhost/"
    }
}

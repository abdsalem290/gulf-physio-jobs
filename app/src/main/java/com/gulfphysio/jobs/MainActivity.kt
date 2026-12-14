package com.gulfphysio.jobs

import android.content.Intent
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.runtime.mutableStateOf
import com.gulfphysio.jobs.ui.navigation.AppNavHost
import com.gulfphysio.jobs.ui.theme.GulfPhysioTheme
import dagger.hilt.android.AndroidEntryPoint

/**
 * AppCompatActivity (not plain ComponentActivity) so AppCompatDelegate.setApplicationLocales can
 * switch English ⇄ Arabic and flip LTR ⇄ RTL in place on every Android version from 8.0 up.
 */
@AndroidEntryPoint
class MainActivity : AppCompatActivity() {

    /** Deep link from the 2:00 PM notification (gulfphysio://report/{id}). */
    private val pendingDeepLink = mutableStateOf<Intent?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) pendingDeepLink.value = intent
        setContent {
            GulfPhysioTheme {
                AppNavHost(
                    deepLinkIntent = pendingDeepLink.value,
                    onDeepLinkHandled = { pendingDeepLink.value = null },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingDeepLink.value = intent
    }
}

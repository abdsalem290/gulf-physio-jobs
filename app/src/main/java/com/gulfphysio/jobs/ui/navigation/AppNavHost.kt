package com.gulfphysio.jobs.ui.navigation

import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.gulfphysio.jobs.ui.dashboard.DashboardScreen
import com.gulfphysio.jobs.ui.detail.JobDetailScreen
import com.gulfphysio.jobs.ui.messages.DailyMessagesScreen
import com.gulfphysio.jobs.ui.report.DailyReportScreen
import com.gulfphysio.jobs.ui.settings.EmailReportSettingsScreen

object Routes {
    const val DASHBOARD = "dashboard"
    const val MESSAGES = "messages"
    const val SETTINGS = "settings"
    const val REPORT = "report/{reportId}"
    const val JOB = "job/{jobId}"
    const val LATEST = -1L

    fun report(id: Long) = "report/$id"
    fun job(id: Long) = "job/$id"
}

@Composable
fun AppNavHost(deepLinkIntent: Intent?, onDeepLinkHandled: () -> Unit) {
    val nav = rememberNavController()

    LaunchedEffect(deepLinkIntent) {
        val uri = deepLinkIntent?.data ?: return@LaunchedEffect
        if (uri.scheme == "gulfphysio" && uri.host == "report") {
            val id = uri.lastPathSegment?.toLongOrNull() ?: Routes.LATEST
            nav.navigate(Routes.report(id)) { launchSingleTop = true }
        }
        onDeepLinkHandled()
    }

    NavHost(navController = nav, startDestination = Routes.DASHBOARD) {
        composable(Routes.DASHBOARD) {
            DashboardScreen(
                onOpenJob = { nav.navigate(Routes.job(it)) },
                onOpenMessages = { nav.navigate(Routes.MESSAGES) },
                onOpenSettings = { nav.navigate(Routes.SETTINGS) },
            )
        }
        composable(
            Routes.REPORT,
            arguments = listOf(navArgument("reportId") { type = NavType.LongType }),
        ) {
            DailyReportScreen(
                onBack = { if (!nav.popBackStack()) nav.navigate(Routes.DASHBOARD) },
                onOpenJob = { nav.navigate(Routes.job(it)) },
            )
        }
        composable(
            Routes.JOB,
            arguments = listOf(navArgument("jobId") { type = NavType.LongType }),
        ) {
            JobDetailScreen(onBack = { nav.popBackStack() })
        }
        composable(Routes.MESSAGES) {
            DailyMessagesScreen(
                onBack = { nav.popBackStack() },
                onOpenReport = { nav.navigate(Routes.report(it)) },
            )
        }
        composable(Routes.SETTINGS) {
            EmailReportSettingsScreen(onBack = { nav.popBackStack() })
        }
    }
}

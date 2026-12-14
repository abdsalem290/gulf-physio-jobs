package com.gulfphysio.jobs.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val Teal = Color(0xFF0B5D6B)
private val TealLight = Color(0xFF7FCFD9)
private val Gold = Color(0xFFB8860B)
private val GoldLight = Color(0xFFF2C14E)

private val LightColors = lightColorScheme(
    primary = Teal,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFCDEDF1),
    onPrimaryContainer = Color(0xFF002A31),
    secondary = Gold,
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFFCEBC4),
    onSecondaryContainer = Color(0xFF3A2A00),
    background = Color(0xFFFAFCFC),
    surface = Color(0xFFFAFCFC),
    surfaceVariant = Color(0xFFE3ECEE),
)

private val DarkColors = darkColorScheme(
    primary = TealLight,
    onPrimary = Color(0xFF00363E),
    primaryContainer = Color(0xFF004E59),
    onPrimaryContainer = Color(0xFFCDEDF1),
    secondary = GoldLight,
    onSecondary = Color(0xFF3A2A00),
    secondaryContainer = Color(0xFF574000),
    onSecondaryContainer = Color(0xFFFCEBC4),
)

val SuccessGreen = Color(0xFF2E7D32)

@Composable
fun GulfPhysioTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = if (isSystemInDarkTheme()) DarkColors else LightColors,
        typography = Typography(),
        content = content,
    )
}

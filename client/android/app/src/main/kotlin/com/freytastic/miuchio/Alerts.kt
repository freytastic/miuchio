package com.freytastic.miuchio

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

// Turns the code in a push into one fixed sentence
object Alerts {
    const val OPEN_ACTIVITY = "com.freytastic.miuchio.OPEN_ACTIVITY"
    private const val CHANNEL = "alerts"
    private const val PREFS = "miuchio_alerts"
    private const val KEY_TYPES = "types"

    @Volatile
    private var appOpen = false

    // Codes and types match server/internal/push/push.go
    private fun sentence(code: String): Pair<String, Int>? = when (code) {
        "interaction" -> "interactions" to R.string.alert_interaction
        "photo" -> "photos" to R.string.alert_photo
        "added" -> "albums" to R.string.alert_added
        "owner" -> "albums" to R.string.alert_owner
        "request" -> "requests" to R.string.alert_request
        "members" -> "members" to R.string.alert_members
        "removed" -> "members" to R.string.alert_removed
        else -> null
    }

    // show checks this too, so a type turned off while offline is quiet at once
    fun allow(ctx: Context, types: Collection<String>) {
        prefs(ctx).edit().putStringSet(KEY_TYPES, types.toSet()).apply()
    }

    fun appOpened(ctx: Context) {
        appOpen = true
        NotificationManagerCompat.from(ctx).cancelAll()
    }

    fun appClosed() {
        appOpen = false
    }

    // notify does nothing when the permission is missing
    @SuppressLint("MissingPermission")
    fun show(ctx: Context, code: String) {
        val (type, text) = sentence(code) ?: return
        val allowed = prefs(ctx).getStringSet(KEY_TYPES, emptySet()).orEmpty()
        if (appOpen || type !in allowed) return
        val manager = NotificationManagerCompat.from(ctx)
        createChannel(ctx)
        val sentence = ctx.getString(text)
        val alert = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_alert)
            .setColor(ContextCompat.getColor(ctx, R.color.alert_accent))
            .setContentTitle(title(ctx))
            .setContentText(sentence)
            .setStyle(NotificationCompat.BigTextStyle().bigText(sentence).setBigContentTitle(""))
            .setContentIntent(openActivity(ctx))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .build()
        // One per type, so a newer alert replaces the one showing
        manager.notify(type, 0, alert)
        // The app may have opened since the check above
        if (appOpen) manager.cancelAll()
    }

    // Only the closed card since Android 12 has no app name of its own
    private fun title(ctx: Context): CharSequence? =
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) null
        else ctx.applicationInfo.loadLabel(ctx.packageManager)

    private fun createChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL,
            ctx.getString(R.string.alert_channel),
            NotificationManager.IMPORTANCE_HIGH
        ).apply { enableVibration(true) }
        ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun openActivity(ctx: Context): PendingIntent {
        val intent = Intent(ctx, MainActivity::class.java)
            .setAction(OPEN_ACTIVITY)
            // Reuses the open app, a second one would start its own engine
            .addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            )
        return PendingIntent.getActivity(ctx, 0, intent, PendingIntent.FLAG_IMMUTABLE)
    }

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}

package com.freytastic.miuchio

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.tasks.Task
import com.google.firebase.FirebaseApp
import com.google.firebase.installations.FirebaseInstallations
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class PushBridge(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "miuchio/push"
        private const val ASK_PERMISSION = 7301
    }

    private var asking: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "supported" -> result.success(supported())
                "permitted" -> result.success(permitted())
                "ask" -> ask(result)
                "openSettings" -> {
                    openSettings()
                    result.success(null)
                }

                "allow" -> {
                    Alerts.allow(activity, call.arguments<List<String>>()!!)
                    result.success(null)
                }

                "register" -> {
                    val address = FirebaseMessaging.getInstance().register()
                        .onSuccessTask { FirebaseInstallations.getInstance().id }
                    answer(address, result)
                }

                // Deletes the installation ID too, or the next opt in would reuse it
                "unregister" -> {
                    val gone = FirebaseMessaging.getInstance().unregister()
                        .onSuccessTask { FirebaseInstallations.getInstance().delete() }
                    answer(gone, result)
                }

                "takeTap" -> result.success(takeTap())
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("E_NATIVE", e.message, null)
        }
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != ASK_PERMISSION) return
        asking?.success(permitted())
        asking = null
    }

    // Not every phone that installs the APK has Play services, and not every
    // build has the Firebase values
    private fun supported() = FirebaseApp.getApps(activity).isNotEmpty() &&
        GoogleApiAvailability.getInstance()
            .isGooglePlayServicesAvailable(activity) == ConnectionResult.SUCCESS

    private fun permitted() = NotificationManagerCompat.from(activity).areNotificationsEnabled()

    private fun ask(result: MethodChannel.Result) {
        if (permitted() || asking != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(permitted())
            return
        }
        asking = result
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ASK_PERMISSION)
    }

    private fun openSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null)
            )
        }
        activity.startActivity(intent)
    }

    // True once per tapped alert
    private fun takeTap(): Boolean {
        val tapped = activity.intent?.action == Alerts.OPEN_ACTIVITY
        if (tapped) activity.intent.action = Intent.ACTION_MAIN
        return tapped
    }

    private fun <T> answer(task: Task<T>, result: MethodChannel.Result) {
        task.addOnCompleteListener {
            if (it.isSuccessful) {
                result.success(it.result)
            } else {
                result.error("E_PUSH", it.exception?.message, null)
            }
        }
    }
}

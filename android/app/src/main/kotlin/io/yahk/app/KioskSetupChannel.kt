package io.yahk.app

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Checks and deep-links Android kiosk-readiness settings & permissions so a
 * dedicated wall tablet stays on YAHK with background services uninterrupted.
 *
 * Channel: `io.yahk.app/kiosk_setup`
 */
class KioskSetupChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private var pendingPermissionResult: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(::onMethodCall)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingPermissionResult = null
    }

    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != REQ_PERMISSIONS) return false
        pendingPermissionResult?.success(readStatus())
        pendingPermissionResult = null
        return true
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> result.success(readStatus())
            "openSetting" -> {
                val key = call.argument<String>("key")
                if (key == null) {
                    result.error("bad_args", "Missing key", null)
                    return
                }
                if (key == "micAndNotifications") {
                    requestRuntimePermissions(result)
                } else {
                    val opened = openSystemSetting(key)
                    result.success(opened)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun readStatus(): Map<String, Boolean> {
        val pm = activity.packageManager
        val pkg = activity.packageName

        val homeIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        @Suppress("DEPRECATION")
        val resolvedHome = pm.resolveActivity(homeIntent, PackageManager.MATCH_DEFAULT_ONLY)
        val isDefaultHome = resolvedHome?.activityInfo?.packageName == pkg

        val screenSaverEnabled = try {
            Settings.Secure.getInt(activity.contentResolver, "screensaver_enabled", 0)
        } catch (_: Throwable) {
            0
        }
        val screenSaverOff = screenSaverEnabled == 0

        val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        val lockScreenOff = keyguard?.isDeviceSecure == false

        val power = activity.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val batteryUnrestricted = power?.isIgnoringBatteryOptimizations(pkg) == true

        val canDrawOverlays = Settings.canDrawOverlays(activity)
        val canInstallApps = pm.canRequestPackageInstalls()

        val hasMic = ContextCompat.checkSelfPermission(
            activity,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        val hasNotif = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            true
        }

        return mapOf(
            "isDefaultHome" to isDefaultHome,
            "screenSaverOff" to screenSaverOff,
            "lockScreenOff" to lockScreenOff,
            "batteryUnrestricted" to batteryUnrestricted,
            "canDrawOverlays" to canDrawOverlays,
            "canInstallApps" to canInstallApps,
            "micAndNotifications" to (hasMic && hasNotif),
        )
    }

    private fun requestRuntimePermissions(result: MethodChannel.Result) {
        val needed = mutableListOf<String>()
        if (ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.RECORD_AUDIO,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            needed.add(Manifest.permission.RECORD_AUDIO)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (needed.isEmpty()) {
            result.success(readStatus())
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(activity, needed.toTypedArray(), REQ_PERMISSIONS)
    }

    @SuppressLint("BatteryLife")
    private fun openSystemSetting(key: String): Boolean {
        val pkgUri = Uri.parse("package:${activity.packageName}")
        val intents: List<Intent> = when (key) {
            "isDefaultHome" -> listOf(
                Intent(Settings.ACTION_HOME_SETTINGS),
                Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS),
            )
            "screenSaverOff" -> listOf(
                Intent(Settings.ACTION_DREAM_SETTINGS),
                Intent(Settings.ACTION_DISPLAY_SETTINGS),
            )
            "lockScreenOff" -> listOf(
                Intent(Settings.ACTION_SECURITY_SETTINGS),
                Intent(Settings.ACTION_SETTINGS),
            )
            "batteryUnrestricted" -> listOf(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, pkgUri),
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            )
            "canDrawOverlays" -> listOf(
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, pkgUri),
                Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION),
            )
            "canInstallApps" -> listOf(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, pkgUri),
                Intent(Settings.ACTION_SECURITY_SETTINGS),
            )
            else -> emptyList()
        }
        for (intent in intents) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
                return true
            } catch (_: Throwable) {
                // Try fallback intent.
            }
        }
        return false
    }

    companion object {
        const val CHANNEL_NAME = "io.yahk.app/kiosk_setup"
        private const val REQ_PERMISSIONS = 4107
    }
}

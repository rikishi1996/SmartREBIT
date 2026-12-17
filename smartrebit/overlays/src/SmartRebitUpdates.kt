package com.carriez.flutter_hbb

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

class SmartRebitUpdateFileProvider : FileProvider()

internal object SmartRebitUpdates {
    fun prepare(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()) return true

        activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.fromParts("package", activity.packageName, null)))
        return false
    }

    @Suppress("DEPRECATION")
    fun install(activity: Activity, result: MethodChannel.Result) {
        thread(name = "smartrebit-update") {
            try {
                val packages = activity.packageManager
                val apk = File(activity.cacheDir, "smartrebit-updates/SmartREBIT-Android.apk")
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    PackageManager.GET_SIGNING_CERTIFICATES
                } else {
                    PackageManager.GET_SIGNATURES
                }
                val installed = packages.getPackageInfo(activity.packageName, flags)
                val update = requireNotNull(packages.getPackageArchiveInfo(apk.path, flags)) {
                    "Il pacchetto Android non è leggibile."
                }
                val signingCertificates = installed.signers()
                require(update.packageName == installed.packageName &&
                    update.buildNumber() > installed.buildNumber() &&
                    signingCertificates.isNotEmpty() && update.signers() == signingCertificates) {
                    "Identità, versione o firma del pacchetto Android non valide."
                }

                val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
                val intent = Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                val systemFlags = ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP
                val installer = packages.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
                    .map { it.activityInfo }
                    .firstOrNull { (it.applicationInfo.flags and systemFlags) != 0 }
                    ?: error("Programma di installazione Android non disponibile.")
                intent.component = ComponentName(installer.packageName, installer.name)
                activity.runOnUiThread {
                    try {
                        activity.startActivity(intent)
                        result.success(true)
                    } catch (error: Exception) {
                        result.error("android_installer", error.message, null)
                    }
                }
            } catch (error: Exception) {
                activity.runOnUiThread { result.error("android_update", error.message, null) }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.buildNumber(): Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        longVersionCode
    } else {
        versionCode.toLong()
    }

    @Suppress("DEPRECATION")
    private fun PackageInfo.signers(): Set<Signature> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        signingInfo?.apkContentsSigners.orEmpty().toSet()
    } else {
        signatures.orEmpty().toSet()
    }
}

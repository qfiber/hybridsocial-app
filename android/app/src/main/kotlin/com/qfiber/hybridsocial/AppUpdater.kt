package com.qfiber.hybridsocial

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Installs an update the app downloaded and checked against the release's SHA256SUMS.txt (lib/core/updates.dart),
 * after GT-SHARIK's updater. The APK must also be this app, signed with the same key as the installed copy, and newer.
 * Android then asks the person to confirm.
 */
class AppUpdater(private val ctx: Context, messenger: BinaryMessenger) {
    private val worker = Executors.newSingleThreadExecutor()

    init {
        MethodChannel(messenger, "hybridsocial/updates").setMethodCallHandler { call, result ->
            when (call.method) {
                "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull { it in ABIS } ?: "arm64-v8a")
                "install" -> {
                    val path = call.argument<String>("path") ?: return@setMethodCallHandler result.error("args", null, null)
                    worker.execute {
                        val answer = runCatching { install(File(path)) }.getOrElse { it.message ?: "install" }
                        android.os.Handler(ctx.mainLooper).post { result.success(answer) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** "ok" (Android shows its install screen), "permission" (the settings page opened), or why it was refused. */
    private fun install(file: File): String {
        val pm = ctx.packageManager
        if (!file.isFile) return "missing"
        val archive = pm.getPackageArchiveInfo(file.path, 0) ?: return "not-an-app"
        val mine = pm.getPackageInfo(ctx.packageName, 0)
        if (archive.packageName != ctx.packageName) return "other-app"
        val ours = signers(null)
        if (ours.isEmpty() || signers(file.path) != ours) return "signature"
        if (versionOf(archive) <= versionOf(mine)) return "not-newer"
        if (Build.VERSION.SDK_INT >= 26 && !pm.canRequestPackageInstalls()) {
            ctx.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            return "permission"
        }
        val installer = pm.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply { setAppPackageName(ctx.packageName) }
        val id = installer.createSession(params)
        installer.openSession(id).use { s ->
            file.inputStream().use { input -> s.openWrite("base.apk", 0, file.length()).use { out -> input.copyTo(out); s.fsync(out) } }
            val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT else PendingIntent.FLAG_UPDATE_CURRENT
            val answer = PendingIntent.getBroadcast(ctx, 7, Intent(ACTION).setPackage(ctx.packageName), flags)
            s.commit(answer.intentSender)
        }
        return "ok"
    }

    /** SHA-256 of the signing certificates of [apk], or of the installed app when null. */
    @Suppress("DEPRECATION")
    private fun signers(apk: String?): Set<String> {
        val pm = ctx.packageManager
        fun hex(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }
        return if (Build.VERSION.SDK_INT >= 28) {
            val info = if (apk != null) pm.getPackageArchiveInfo(apk, PackageManager.GET_SIGNING_CERTIFICATES)
            else pm.getPackageInfo(ctx.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
            info?.signingInfo?.apkContentsSigners?.map { hex(it.toByteArray()) }?.toSet() ?: emptySet()
        } else {
            val info = if (apk != null) pm.getPackageArchiveInfo(apk, PackageManager.GET_SIGNATURES)
            else pm.getPackageInfo(ctx.packageName, PackageManager.GET_SIGNATURES)
            info?.signatures?.map { hex(it.toByteArray()) }?.toSet() ?: emptySet()
        }
    }

    @Suppress("DEPRECATION")
    private fun versionOf(p: PackageInfo): Long = if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else p.versionCode.toLong()

    fun close() = worker.shutdown()

    companion object {
        const val ACTION = "com.qfiber.hybridsocial.INSTALL_RESULT"
        private val ABIS = setOf("arm64-v8a", "armeabi-v7a", "x86_64")
    }
}

/** Android's answer to the install session: it usually needs the person to confirm. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, -1) == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION") val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
            ctx.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}

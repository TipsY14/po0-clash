package com.follow.clash

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.io.File

class LauncherUpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            LauncherBranding.refresh(context)
            runCatching {
                val updatesDir = File(context.cacheDir, "updates")
                updatesDir.listFiles()?.forEach { file ->
                    val lower = file.name.lowercase()
                    if (file.isFile && (lower.endsWith(".apk") || lower.contains(".part"))) {
                        file.delete()
                    }
                }
            }
        }
    }
}

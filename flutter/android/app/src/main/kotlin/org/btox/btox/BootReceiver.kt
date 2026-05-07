package org.btox.btox

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Cihaz yeniden başladığında BTOX foreground service'i otomatik olarak başlatır.
 * Manifest'te RECEIVE_BOOT_COMPLETED izni ve <receiver> kaydı gereklidir.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == "android.intent.action.QUICKBOOT_POWERON"
        ) {
            try {
                BtoxForegroundService.start(context)
            } catch (_: Throwable) {}
        }
    }
}


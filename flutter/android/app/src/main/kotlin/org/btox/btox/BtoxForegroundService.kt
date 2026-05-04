package org.btox.btox

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * BTOX'u arka planda canl\u0131 tutan foreground service.
 * - Kal\u0131c\u0131 (low importance) bir bildirim g\u00f6sterir.
 * - Partial WakeLock + WifiLock al\u0131r → Doze / WiFi sleep s\u0131ras\u0131nda Tox iterate ve
 *   c-toxcore soketleri \u00e7al\u0131\u015fmaya devam eder, dosya transferi yar\u0131da kesilmez.
 */
class BtoxForegroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        ensureChannel()
        val notif = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIF_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(NOTIF_ID, notif)
        }

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "btox:tox-iterate").also {
            it.setReferenceCounted(false)
            try { it.acquire() } catch (_: Throwable) {}
        }

        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        wifiLock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "btox:wifi").also {
            it.setReferenceCounted(false)
            try { it.acquire() } catch (_: Throwable) {}
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        return START_STICKY
    }

    override fun onDestroy() {
        try { wakeLock?.release() } catch (_: Throwable) {}
        try { wifiLock?.release() } catch (_: Throwable) {}
        wakeLock = null
        wifiLock = null
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (nm.getNotificationChannel(CHAN_ID) == null) {
                val ch = NotificationChannel(
                    CHAN_ID,
                    "BTOX arka plan",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "BTOX'u canl\u0131 tutar (mesaj/dosya kesintisiz)."
                    setShowBadge(false)
                }
                nm.createNotificationChannel(ch)
            }
        }
    }

    private fun buildNotification(): Notification {
        val open = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(this, CHAN_ID)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("BTOX")
            .setContentText("Mesaj ve dosyalar i\u00e7in arka planda \u00e7al\u0131\u015f\u0131yor")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(pi)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        const val CHAN_ID = "btox_running"
        const val NOTIF_ID = 1001

        fun start(ctx: Context) {
            val i = Intent(ctx, BtoxForegroundService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.startForegroundService(i)
            } else {
                ctx.startService(i)
            }
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, BtoxForegroundService::class.java))
        }
    }
}

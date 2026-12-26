package com.socketagent.app

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/// Keeps the microphone during an agent call while the screen is off or
/// another app is in front. Android silences a background app's microphone
/// unless a foreground service of this type is running. Only the direct build
/// declares it, because Google Play reviews the permission separately.
class CallService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("On a call with ${intent?.getStringExtra(AGENT) ?: "an agent"}")
            .setCategory(Notification.CATEGORY_CALL)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(ID, notification)
            }
        } catch (e: RuntimeException) {
            // The call still works while the app is on screen.
            Log.w("CallService", "Could not hold the microphone", e)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    companion object {
        private const val AGENT = "agent"
        private const val ID = 0x5A02
        /// NotificationService.activeWorkChannelId, created when the app starts.
        private const val CHANNEL = "active_work_v2"

        fun start(context: Context, agent: String) {
            if (BuildConfig.DISTRIBUTION != "direct") return
            val intent = Intent(context, CallService::class.java).putExtra(AGENT, agent)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CallService::class.java))
        }
    }
}

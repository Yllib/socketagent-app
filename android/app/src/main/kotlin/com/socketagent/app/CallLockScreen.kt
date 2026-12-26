package com.socketagent.app

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.PowerManager
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager

/// Shows an agent's call on a locked phone, and nothing else of the app.
///
/// A ringing notification opens the activity over the lock screen. A black
/// view covers the app until Dart reports that the call is drawn, so a chat
/// left open never shows through. When the call is over the activity goes back
/// behind the lock screen.
class CallLockScreen(private val activity: Activity) {
    private var cover: View? = null
    private var overLockScreen = false

    private val giveUp = Runnable { if (cover != null) ended() }

    fun onIntent(intent: Intent?) {
        val payload = intent?.getStringExtra("payload") ?: return
        if (!payload.startsWith("agent_call:")) return
        val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        val power = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        // A phone that is off but not locked yet still needs its screen turned on.
        if (!keyguard.isKeyguardLocked && power.isInteractive) return
        if (cover == null) {
            cover = View(activity).also {
                it.setBackgroundColor(Color.BLACK)
                it.isClickable = true
                activity.addContentView(
                    it,
                    ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT
                    )
                )
                it.postDelayed(giveUp, 10_000)
            }
        }
        setOverLockScreen(true)
    }

    fun shown() = uncover()

    fun ended() {
        setOverLockScreen(false)
        uncover()
    }

    private fun uncover() {
        val view = cover ?: return
        cover = null
        view.removeCallbacks(giveUp)
        (view.parent as? ViewGroup)?.removeView(view)
    }

    private fun setOverLockScreen(show: Boolean) {
        if (overLockScreen == show) return
        overLockScreen = show
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            activity.setShowWhenLocked(show)
            activity.setTurnScreenOn(show)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (show) activity.window.addFlags(flags) else activity.window.clearFlags(flags)
        }
    }
}

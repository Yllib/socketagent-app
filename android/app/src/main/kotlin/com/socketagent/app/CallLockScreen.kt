package com.socketagent.app

import android.app.Activity
import android.app.Dialog
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import com.socketagent.callnotification.CallNotificationPlugin

/// Shows an agent's call on a locked phone, and nothing else of the app.
///
/// A ringing notification opens the activity over the lock screen. A black
/// view with the caller's name covers the app until Dart reports that the call
/// is drawn, so a chat left open never shows through. When the call is over the
/// activity goes back behind the lock screen, and stays black until Android has
/// hidden it.
///
/// The same view shows on an unlocked phone when the call starts the app,
/// which has nothing to draw for its first seconds. Flutter also holds back the
/// activity's own window until its first frame, so the view is then in a dialog.
class CallLockScreen(private val activity: Activity) {
    private var cover: View? = null
    private var startingDialog: Dialog? = null
    private var overLockScreen = false
    private var leaving = false

    private val giveUp = Runnable { if (cover != null) ended() }

    /// [starting] means this intent started the app.
    fun onIntent(intent: Intent?, starting: Boolean) {
        val payload = intent?.getStringExtra("payload") ?: return
        if (!payload.startsWith("agent_call:")) return
        CallNotificationPlugin.stopRepeating()
        val power = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        // A phone that is off but not locked yet still needs its screen turned on.
        val locked = isLocked() || !power.isInteractive
        val action = intent.getStringExtra("actionId")
        if (!locked && (!starting || action == "call_decline")) return
        if (locked) setOverLockScreen(true)
        leaving = false
        if (cover == null) {
            cover = callerView(callerName(payload), answered = action == "call_answer").also {
                if (starting) {
                    startingDialog = Dialog(activity, android.R.style.Theme_Black_NoTitleBar).apply {
                        setContentView(it)
                        setCancelable(false)
                        show()
                    }
                } else {
                    addOverApp(it)
                }
            }
        }
        giveUpAfter(10_000)
    }

    private fun isLocked() =
        (activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked

    private fun addOverApp(view: View) = activity.addContentView(
        view,
        ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT
        )
    )

    private fun giveUpAfter(ms: Long) {
        cover?.removeCallbacks(giveUp)
        cover?.postDelayed(giveUp, ms)
    }

    /// AgentCall.encode writes the payload as a query string.
    private fun callerName(payload: String): String =
        Uri.parse("call://?" + payload.substringAfter(':')).getQueryParameter("agent") ?: ""

    /// Laid out like the top of the app's own call screens, which replace it.
    private fun callerView(name: String, answered: Boolean): View {
        val density = activity.resources.displayMetrics.density
        fun line(text: String, size: Float, color: Int) = TextView(activity).apply {
            this.text = text
            textSize = size
            setTextColor(color)
            gravity = Gravity.CENTER_HORIZONTAL
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        }
        val gap = (12 * density).toInt()
        val side = (24 * density).toInt()
        return LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
            isClickable = true
            setPadding(side, (80 * density).toInt(), side, 0)
            addView(line(if (answered) "Connecting" else "Incoming call", 16f, Color.LTGRAY))
            addView(line(name, 34f, Color.WHITE).apply { setPadding(0, gap, 0, 0) })
        }
    }

    fun ended() {
        val hides = overLockScreen && isLocked()
        setOverLockScreen(false)
        if (!hides) return uncover()
        leaving = true
        if (cover == null) {
            cover = View(activity).also {
                it.setBackgroundColor(Color.BLACK)
                it.isClickable = true
                addOverApp(it)
            }
        }
        giveUpAfter(2_000)
    }

    /// The activity is no longer visible.
    fun onStop() {
        if (leaving) uncover()
    }

    fun uncover() {
        leaving = false
        val view = cover ?: return
        cover = null
        view.removeCallbacks(giveUp)
        startingDialog?.dismiss()
        startingDialog = null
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

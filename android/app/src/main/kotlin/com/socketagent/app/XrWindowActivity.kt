package com.socketagent.app

import android.app.Activity
import android.app.ActivityManager
import android.graphics.Color
import android.os.Bundle

/**
 * One extra SocketAgent window on Android XR, such as Sessions or Board.
 * It is an ordinary Android window, so the user moves, resizes and closes
 * it like any other app. Its content is a rectangle of the main window's
 * Flutter canvas; [XrBridge] opens it and supplies that view.
 */
class XrWindowActivity : Activity() {
    private var windowId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getStringExtra(EXTRA_ID)
        val view = id?.let { XrBridge.current?.attach(it, this) }
        if (id == null || view == null) {
            // The app restarted or the workspace closed; nothing to show.
            finishAndRemoveTask()
            return
        }
        windowId = id
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "SocketAgent"
        setTitle(title)
        setTaskDescription(ActivityManager.TaskDescription(title))
        window.decorView.setBackgroundColor(Color.BLACK)
        setContentView(view)
    }

    override fun onDestroy() {
        windowId?.let { XrBridge.current?.detach(it, this) }
        super.onDestroy()
    }

    companion object {
        const val EXTRA_ID = "id"
        const val EXTRA_TITLE = "title"
    }
}

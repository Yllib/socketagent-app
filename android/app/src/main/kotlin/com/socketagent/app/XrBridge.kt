package com.socketagent.app

import android.app.Activity
import android.app.ActivityOptions
import android.content.Context
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Rect
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.widget.FrameLayout
import androidx.xr.runtime.Session
import androidx.xr.runtime.SessionCreateSuccess
import androidx.xr.runtime.math.IntSize2d
import androidx.xr.scenecore.scene
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterImageView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.android.KeyboardManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.editing.TextInputPlugin

/**
 * Android XR support on channel `com.socketagent.app/xr`. On any other
 * device `available` answers false and nothing else runs.
 *
 * Minimize shrinks the app's own window to a status strip. Extra windows
 * are ordinary Android windows ([XrWindowActivity]) that sit among the
 * user's other apps in Home Space. Flutter draws one view per engine, so
 * while windows are open the engine draws one large canvas into an
 * ImageReader: the app's window shows its top-left corner and each extra
 * window shows its own rectangle and passes its input back with the
 * rectangle's offset. Dart lays the rectangles out
 * (`lib/services/xr_workspace.dart`).
 */
class XrBridge(
    private val activity: Activity,
    private val engine: () -> FlutterEngine?,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "com.socketagent.app/xr")
    private var session: Session? = null
    private var checked = false
    private var restoreSize: IntSize2d? = null
    private var canvas: CanvasMode? = null

    /** Dart's rectangle for each open window, by window id. */
    private val rects = linkedMapOf<String, Rect>()
    private val views = mutableMapOf<String, CanvasWindowView>()
    private val windows = mutableMapOf<String, XrWindowActivity>()

    /** Windows this app is closing, so their exit isn't reported as the user's. */
    private val closing = mutableSetOf<String>()

    init {
        channel.setMethodCallHandler(::onCall)
        current = this
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "available" -> result.success(session() != null)
                "minimize" -> result.success(minimize(call.intArg("width"), call.intArg("height")))
                "restore" -> result.success(restore())
                "enterWorkspace" -> result.success(enterWorkspace())
                "layout" -> result.success(layout(call))
                "exitWorkspace" -> result.success(exitWorkspace())
                "focus" -> result.success(focus(call.argument<String>("id") ?: "", call.argument<String>("title") ?: ""))
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            Log.w(TAG, "${call.method} failed", error)
            result.error("xr", error.message ?: error.javaClass.simpleName, null)
        }
    }

    /** The XR session, or null on a device without Android XR's spatial API. */
    private fun session(): Session? {
        if (checked) return session
        checked = true
        if (!activity.packageManager.hasSystemFeature(FEATURE_XR_SPATIAL)) return null
        session = try {
            (Session.create(activity) as? SessionCreateSuccess)?.session
        } catch (error: Exception) {
            Log.w(TAG, "No XR session", error)
            null
        }
        return session
    }

    /** Shrinks the app's window to [width] x [height] pixels; [restore] undoes it. */
    private fun minimize(width: Int, height: Int): Boolean {
        val main = session()?.scene?.mainPanelEntity ?: return false
        if (restoreSize == null) restoreSize = main.sizeInPixels
        main.sizeInPixels = IntSize2d(width, height)
        return true
    }

    private fun restore(): Boolean {
        val main = session()?.scene?.mainPanelEntity ?: return false
        restoreSize?.let { main.sizeInPixels = it }
        restoreSize = null
        return true
    }

    /**
     * Starts drawing to the canvas. Answers the app window's size in pixels,
     * which Dart keeps as the canvas's top-left rectangle. When the user
     * resizes the app window, `mainResized` reports the new size.
     */
    private fun enterWorkspace(): Map<String, Int>? {
        val engine = engine() ?: return null
        val mode = canvas ?: CanvasMode.enter(activity, engine) { width, height ->
            channel.invokeMethod("mainResized", mapOf("width" to width, "height" to height))
        }?.also { canvas = it } ?: return null
        return mapOf("width" to mode.mainWidth, "height" to mode.mainHeight)
    }

    /**
     * Applies Dart's layout: the canvas size and one rectangle per window.
     * Windows not in the list close; new ones open as their own Android
     * window at the rectangle's size.
     */
    private fun layout(call: MethodCall): Boolean {
        val mode = canvas ?: return false
        mode.resize(call.intArg("canvasWidth"), call.intArg("canvasHeight"))
        val specs = call.argument<List<Map<String, Any?>>>("windows") ?: emptyList()
        val keep = specs.mapNotNull { it["id"] as? String }.toSet()
        rects.keys.filter { it !in keep }.forEach(::close)
        for (spec in specs) {
            val id = spec["id"] as? String ?: continue
            val rect = Rect(
                spec.int("left"),
                spec.int("top"),
                spec.int("left") + spec.int("width"),
                spec.int("top") + spec.int("height"),
            )
            val isNew = id !in rects
            rects[id] = rect
            views[id]?.let {
                it.rect = Rect(rect)
                it.invalidate()
            }
            if (isNew && id !in windows) launch(id, spec["title"] as? String ?: id, rect)
        }
        return true
    }

    private fun launch(id: String, title: String, rect: Rect) {
        val intent = Intent(activity, XrWindowActivity::class.java)
            .setData(Uri.parse("socketagent-xr://window/$id"))
            .putExtra(XrWindowActivity.EXTRA_ID, id)
            .putExtra(XrWindowActivity.EXTRA_TITLE, title)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NEW_DOCUMENT)
        val options = ActivityOptions.makeBasic().setLaunchBounds(Rect(0, 0, rect.width(), rect.height()))
        activity.startActivity(intent, options.toBundle())
    }

    /** Brings an open window to the front by launching its document again. */
    private fun focus(id: String, title: String): Boolean {
        val rect = rects[id] ?: return false
        if (id !in windows) return false
        launch(id, title, rect)
        return true
    }

    private fun close(id: String) {
        rects.remove(id)
        windows[id]?.let {
            closing.add(id)
            it.finishAndRemoveTask()
        }
    }

    /** Closes every window and returns to the normal Flutter view. */
    private fun exitWorkspace(): Boolean {
        rects.keys.toList().forEach(::close)
        canvas?.exit()
        canvas = null
        return true
    }

    /**
     * Called by a window as it opens. Answers the view showing its
     * rectangle, or null when the workspace closed meanwhile.
     */
    internal fun attach(id: String, window: XrWindowActivity): View? {
        val mode = canvas ?: return null
        val rect = rects[id] ?: return null
        windows[id] = window
        val view = CanvasWindowView(window, mode, Rect(rect)) { width, height ->
            channel.invokeMethod("windowResized", mapOf("id" to id, "width" to width, "height" to height))
        }
        views[id] = view
        mode.mirrors.add(view)
        return view
    }

    /** Called by a window as it goes away; reports it when the user closed it. */
    internal fun detach(id: String, window: XrWindowActivity) {
        if (windows[id] !== window) return
        windows.remove(id)
        views.remove(id)?.let { canvas?.mirrors?.remove(it) }
        if (!closing.remove(id)) {
            rects.remove(id)
            channel.invokeMethod("windowClosed", mapOf("id" to id))
        }
    }

    companion object {
        private const val TAG = "XrBridge"
        private const val FEATURE_XR_SPATIAL = "android.software.xr.api.spatial"

        /** The bridge of the running app, for windows to find it. */
        internal var current: XrBridge? = null
    }
}

private fun MethodCall.intArg(name: String): Int =
    (argument<Number>(name) ?: throw IllegalArgumentException("$name is required")).toInt()

private fun Map<String, Any?>.int(name: String): Int =
    (this[name] as? Number ?: throw IllegalArgumentException("$name is required")).toInt()

/**
 * Draws [rect] of the canvas and forwards input into it. [onSize] reports
 * the view's size in pixels whenever the user resizes its window.
 */
private class CanvasWindowView(
    context: Context,
    val mode: CanvasMode,
    var rect: Rect,
    private val onSize: (Int, Int) -> Unit,
) : View(context) {
    init {
        isFocusable = true
        isFocusableInTouchMode = true
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0) onSize(w, h)
    }

    override fun onDraw(canvas: Canvas) {
        canvas.save()
        canvas.translate(-rect.left.toFloat(), -rect.top.toFloat())
        mode.image.draw(canvas)
        canvas.restore()
    }

    private fun shifted(event: MotionEvent, deliver: (MotionEvent) -> Boolean): Boolean {
        val copy = MotionEvent.obtain(event)
        copy.offsetLocation(rect.left.toFloat(), rect.top.toFloat())
        return try {
            deliver(copy)
        } finally {
            copy.recycle()
        }
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            requestFocus()
            // Before Flutter sees the tap, so a text field it focuses
            // brings the keyboard up in this window.
            mode.input.target(this)
        }
        return shifted(event, mode.view::onTouchEvent)
    }

    override fun onGenericMotionEvent(event: MotionEvent): Boolean =
        shifted(event, mode.view::onGenericMotionEvent)

    override fun onHoverEvent(event: MotionEvent): Boolean =
        shifted(event, mode.view::onHoverEvent)

    override fun dispatchKeyEvent(event: KeyEvent): Boolean =
        mode.view.dispatchKeyEvent(event)

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? =
        mode.input.connection(this, outAttrs) ?: mode.view.onCreateInputConnection(outAttrs)
}

/**
 * Points the engine's text input at the window the user last touched.
 *
 * Flutter's TextInputPlugin shows the keyboard for, and restarts input on,
 * the one view it was built with: the app window's FlutterView. The system
 * keyboard only serves the focused window, so in another window it never
 * appears. Swapping the plugin's view fixes that. The fields are private,
 * so this uses reflection (kept from R8 in proguard-rules.pro); if a Flutter
 * upgrade renames them, side windows lose the keyboard and nothing else.
 */
private class TextInputTarget(private val flutterView: FlutterView) {
    private val plugin: TextInputPlugin? = field(FlutterView::class.java, "textInputPlugin", flutterView)
    private val keyboard: KeyboardManager? = field(FlutterView::class.java, "keyboardManager", flutterView)
    private val pluginView = try {
        TextInputPlugin::class.java.getDeclaredField("mView").apply { isAccessible = true }
    } catch (error: ReflectiveOperationException) {
        Log.w(TAG, "No TextInputPlugin.mView; side windows get no keyboard", error)
        null
    }
    private var current: View = flutterView

    fun target(view: View) {
        val plugin = plugin ?: return
        val field = pluginView ?: return
        if (current === view) return
        try {
            field.set(plugin, view)
            current = view
        } catch (error: ReflectiveOperationException) {
            Log.w(TAG, "Could not move text input", error)
        }
    }

    /** An input connection that reports to [view]'s window, or null. */
    fun connection(view: View, outAttrs: EditorInfo): InputConnection? {
        val plugin = plugin ?: return null
        val keyboard = keyboard ?: return null
        return plugin.createInputConnection(view, keyboard, outAttrs)
    }

    companion object {
        private const val TAG = "XrBridge"

        private inline fun <reified T> field(owner: Class<*>, name: String, target: Any): T? = try {
            owner.getDeclaredField(name).apply { isAccessible = true }.get(target) as? T
        } catch (error: ReflectiveOperationException) {
            Log.w(TAG, "No FlutterView.$name; side windows get no keyboard", error)
            null
        }
    }
}

/**
 * The engine drawing into one large image instead of the app's window.
 * The app's own FlutterView is detached and hidden until [exit].
 * [onMainResized] reports the app window's new size when the user
 * resizes it.
 */
private class CanvasMode private constructor(
    private val engine: FlutterEngine,
    private val original: FlutterView,
    private val content: FrameLayout,
    val image: CanvasImageView,
    val view: FlutterView,
    var mainWidth: Int,
    var mainHeight: Int,
    private val onMainResized: (Int, Int) -> Unit,
) {
    val mirrors: MutableSet<View> get() = image.mirrors
    val input = TextInputTarget(view)

    private val layoutListener = View.OnLayoutChangeListener { _, left, top, right, bottom, _, _, _, _ ->
        val width = right - left
        val height = bottom - top
        if (width > 0 && height > 0 && (width != mainWidth || height != mainHeight)) {
            mainWidth = width
            mainHeight = height
            onMainResized(width, height)
        }
    }

    init {
        content.addOnLayoutChangeListener(layoutListener)
        // A tap in the app window takes the keyboard back from a side window.
        view.setOnTouchListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_DOWN) input.target(view)
            false
        }
    }

    fun resize(width: Int, height: Int) {
        val w = width.coerceAtLeast(mainWidth)
        val h = height.coerceAtLeast(mainHeight)
        val params = view.layoutParams
        if (params.width == w && params.height == h) return
        params.width = w
        params.height = h
        view.layoutParams = params
    }

    fun exit() {
        content.removeOnLayoutChangeListener(layoutListener)
        view.setOnTouchListener(null)
        input.target(view)
        view.detachFromFlutterEngine()
        content.removeView(view)
        original.visibility = View.VISIBLE
        original.attachToFlutterEngine(engine)
    }

    companion object {
        fun enter(activity: Activity, engine: FlutterEngine, onMainResized: (Int, Int) -> Unit): CanvasMode? {
            val original = activity.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID) ?: return null
            val content = activity.findViewById<FrameLayout>(android.R.id.content) ?: return null
            val width = content.width.coerceAtLeast(1)
            val height = content.height.coerceAtLeast(1)
            val image = CanvasImageView(activity, width, height)
            val view = FlutterView(activity, image)
            original.detachFromFlutterEngine()
            original.visibility = View.INVISIBLE
            content.addView(view, FrameLayout.LayoutParams(width, height))
            view.attachToFlutterEngine(engine)
            return CanvasMode(engine, original, content, image, view, width, height, onMainResized)
        }
    }
}

/**
 * A FlutterImageView that takes each frame as soon as the ImageReader has
 * it and redraws every window showing part of it. Flutter only pulls frames
 * into an image view itself while platform views are on screen.
 */
private class CanvasImageView(context: Context, width: Int, height: Int) :
    FlutterImageView(context, width, height, FlutterImageView.SurfaceKind.background) {
    val mirrors = mutableSetOf<View>()
    private var renderer: FlutterRenderer? = null
    private val main = Handler(Looper.getMainLooper())

    override fun attachToRenderer(flutterRenderer: FlutterRenderer) {
        renderer = flutterRenderer
        // The image view's own attach only swaps surfaces; the engine has none yet.
        flutterRenderer.startRenderingToSurface(imageReader.surface, false)
        super.attachToRenderer(flutterRenderer)
        listen()
    }

    override fun detachFromRenderer() {
        super.detachFromRenderer()
        imageReader.setOnImageAvailableListener(null, null)
        renderer = null
    }

    override fun resizeIfNeeded(width: Int, height: Int) {
        val before = imageReader
        super.resizeIfNeeded(width, height)
        // A new reader has a new surface; the engine must draw into it.
        if (imageReader !== before) {
            renderer?.swapSurface(imageReader.surface)
            listen()
        }
    }

    private fun listen() {
        imageReader.setOnImageAvailableListener({ acquireLatestImage() }, main)
    }

    override fun invalidate() {
        super.invalidate()
        mirrors.forEach(View::invalidate)
    }
}

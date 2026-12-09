package com.socketagent.app

import android.app.Activity
import android.content.Context
import android.graphics.Canvas
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.widget.FrameLayout
import androidx.core.content.ContextCompat
import androidx.xr.runtime.Session
import androidx.xr.runtime.SessionCreateSuccess
import androidx.xr.runtime.math.FloatSize2d
import androidx.xr.runtime.math.IntSize2d
import androidx.xr.runtime.math.Pose
import androidx.xr.runtime.math.Quaternion
import androidx.xr.runtime.math.Ray
import androidx.xr.runtime.math.Vector3
import androidx.xr.scenecore.Entity
import androidx.xr.scenecore.EntityMoveListener
import androidx.xr.scenecore.MovableComponent
import androidx.xr.scenecore.PanelEntity
import androidx.xr.scenecore.ResizableComponent
import androidx.xr.scenecore.ResizeEvent
import androidx.xr.scenecore.Space
import androidx.xr.scenecore.scene
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterImageView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * Android XR support on channel `com.socketagent.app/xr`. On any other
 * device `available` answers false and nothing else runs.
 *
 * Minimize shrinks the app's own window to a status strip. Extra windows
 * work around Flutter drawing one view per engine: while windows are open,
 * the engine draws one large canvas into an ImageReader, the app's window
 * shows its corner of it, and each XR panel shows its own rectangle and
 * passes its touches back with the rectangle's offset. Dart lays the
 * rectangles out (`lib/services/xr_workspace.dart`).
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
    private val windows = linkedMapOf<String, XrWindow>()

    init {
        channel.setMethodCallHandler(::onCall)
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
     * Switches to Full Space and starts drawing to the canvas. Answers the
     * app window's size in pixels, which Dart keeps as the canvas's top-left
     * rectangle.
     */
    private fun enterWorkspace(): Map<String, Int>? {
        val xr = session() ?: return null
        val engine = engine() ?: return null
        val mode = canvas ?: CanvasMode.enter(activity, engine)?.also { canvas = it } ?: return null
        xr.scene.requestFullSpace()
        return mapOf("width" to mode.mainWidth, "height" to mode.mainHeight)
    }

    /**
     * Applies Dart's layout: the canvas size and one rectangle per window.
     * Windows not in the list close; new ones open beside the app window,
     * or at the pose Dart saved for them.
     */
    private fun layout(call: MethodCall): Boolean {
        val xr = session() ?: return false
        val mode = canvas ?: return false
        mode.resize(call.intArg("canvasWidth"), call.intArg("canvasHeight"))
        val specs = (call.argument<List<Map<String, Any?>>>("windows") ?: emptyList()).map(::WindowSpec)
        val keep = specs.map { it.id }.toSet()
        windows.keys.filter { it !in keep }.forEach { id -> windows.remove(id)?.close() }
        for (spec in specs) {
            val window = windows[spec.id]
            if (window == null) {
                windows[spec.id] = XrWindow.open(xr, activity, mode, spec, ::onMoved, ::onResized)
            } else {
                window.update(spec)
            }
        }
        return true
    }

    /** Closes every window, returns to Home Space and the normal Flutter view. */
    private fun exitWorkspace(): Boolean {
        windows.values.forEach { it.close() }
        windows.clear()
        canvas?.exit()
        canvas = null
        session()?.scene?.requestHomeSpace()
        return true
    }

    /**
     * Snaps a window that was let go near another window's side, then
     * reports its pose relative to the app window so Dart can save the layout.
     */
    private fun onMoved(moved: XrWindow) {
        val xr = session() ?: return
        val main = xr.scene.mainPanelEntity
        reattach(moved.panel, main)
        val others = windows.values.filter { it !== moved }.map { it.panel } + main
        snap(moved.panel, main, others)
        channel.invokeMethod(
            "windowMoved",
            mapOf("id" to moved.id, "pose" to moved.panel.getPose().toList()),
        )
    }

    private fun onResized(window: XrWindow, width: Int, height: Int) {
        channel.invokeMethod(
            "windowResized",
            mapOf("id" to window.id, "width" to width, "height" to height),
        )
    }

    companion object {
        private const val TAG = "XrBridge"
        private const val FEATURE_XR_SPATIAL = "android.software.xr.api.spatial"
    }
}

private fun MethodCall.intArg(name: String): Int =
    (argument<Number>(name) ?: throw IllegalArgumentException("$name is required")).toInt()

private fun Pose.toList(): List<Float> = listOf(
    translation.x, translation.y, translation.z,
    rotation.x, rotation.y, rotation.z, rotation.w,
)

internal fun poseOf(values: List<Number>?): Pose? {
    if (values == null || values.size != 7) return null
    val v = values.map { it.toFloat() }
    return Pose(Vector3(v[0], v[1], v[2]), Quaternion(v[3], v[4], v[5], v[6]))
}

/** One window from Dart's layout: its canvas rectangle in pixels and where it was last left. */
private class WindowSpec(map: Map<String, Any?>) {
    val id = map["id"] as String
    val title = map["title"] as? String ?: id
    val rect = Rect(
        (map["left"] as Number).toInt(),
        (map["top"] as Number).toInt(),
        (map["left"] as Number).toInt() + (map["width"] as Number).toInt(),
        (map["top"] as Number).toInt() + (map["height"] as Number).toInt(),
    )

    @Suppress("UNCHECKED_CAST")
    val pose: Pose? = poseOf(map["pose"] as? List<Number>)
}

/** How close, in meters, a window's side must come to another's to snap. */
private const val SNAP_DISTANCE = 0.08f
private const val SNAP_GAP = 0.01f

/**
 * Keeps [panel] a child of the app window [main], so it moves and scales
 * with it. A system move may hand the panel to another parent; this puts it
 * back where it was let go.
 */
private fun reattach(panel: PanelEntity, main: PanelEntity) {
    if (panel.parent === main) return
    val local = main.getPose(Space.ACTIVITY).inverse.compose(panel.getPose(Space.ACTIVITY))
    val scale = main.getScale(Space.ACTIVITY)
    panel.parent = main
    panel.setPose(Pose(local.translation / scale, local.rotation))
}

/**
 * Moves [panel] flush against the nearest left or right side of [others]
 * when one is within [SNAP_DISTANCE], top edges aligned and facing the same
 * way. Leaves it where it is otherwise. Poses are in the app window
 * [main]'s frame, which every window is a child of.
 */
private fun snap(panel: PanelEntity, main: PanelEntity, others: List<PanelEntity>) {
    val pose = panel.getPose()
    val size = panel.size
    var best: Pose? = null
    var bestDistance = SNAP_DISTANCE
    for (other in others) {
        val otherPose = if (other === main) Pose.Identity else other.getPose()
        val otherSize = other.size
        // Where the moved panel sits in the other panel's frame.
        val local = otherPose.inverse.compose(pose).translation
        if (abs(local.z) > 0.15f || abs(local.y) > (size.height + otherSize.height) / 2) continue
        for (side in listOf(1f, -1f)) {
            val edge = side * (otherSize.width / 2 + SNAP_GAP + size.width / 2)
            val distance = abs(local.x - edge)
            if (distance < bestDistance) {
                bestDistance = distance
                val topAligned = (otherSize.height - size.height) / 2
                best = otherPose.compose(Pose(Vector3(edge, topAligned, 0f)))
            }
        }
    }
    best?.let { panel.setPose(it) }
}

/**
 * One XR panel showing a rectangle of the canvas. Touches, hovers and keys
 * go to the canvas's FlutterView with the rectangle's offset added.
 */
private class XrWindow(
    val id: String,
    val panel: PanelEntity,
    private val main: PanelEntity,
    private val view: CanvasWindowView,
) {
    fun update(spec: WindowSpec) {
        if (spec.rect != view.rect) {
            view.rect = Rect(spec.rect)
            panel.matchScale(main, IntSize2d(spec.rect.width(), spec.rect.height()))
            view.invalidate()
        }
    }

    fun close() {
        view.mode.mirrors.remove(view)
        panel.dispose()
    }

    companion object {
        fun open(
            xr: Session,
            context: Context,
            mode: CanvasMode,
            spec: WindowSpec,
            onMoved: (XrWindow) -> Unit,
            onResized: (XrWindow, Int, Int) -> Unit,
        ): XrWindow {
            val view = CanvasWindowView(context, mode, Rect(spec.rect))
            val scene = xr.scene
            val main = scene.mainPanelEntity
            val size = IntSize2d(spec.rect.width(), spec.rect.height())
            // A child of the app window, so it follows the window's place and
            // scale, which change when Full Space starts.
            val panel = PanelEntity.create(xr, view, size, spec.title, Pose.Identity, main)
            panel.matchScale(main, size)
            // A saved pose is relative to the app window; a new window opens to its right.
            panel.setPose(
                spec.pose ?: Pose(Vector3(main.size.width / 2 + SNAP_GAP + panel.size.width / 2, 0f, 0f)),
            )
            mode.mirrors.add(view)
            val window = XrWindow(spec.id, panel, main, view)
            val movable = MovableComponent.createSystemMovable(xr)
            movable.addMoveListener(ContextCompat.getMainExecutor(context), object : EntityMoveListener {
                override fun onMoveEnd(entity: Entity, finalInputRay: Ray, finalPose: Pose, finalScale: Float, updatedParent: Entity?) {
                    onMoved(window)
                }
            })
            panel.addComponent(movable)
            fun resized(event: ResizeEvent) {
                // Keep the panel's pixels per meter, so text stays the same size.
                val metersPerPixel = panel.size.width / panel.sizeInPixels.width
                val width = (event.newSize.width / metersPerPixel).toInt().coerceAtLeast(200)
                val height = (event.newSize.height / metersPerPixel).toInt().coerceAtLeast(160)
                panel.size = FloatSize2d(event.newSize.width, event.newSize.height)
                onResized(window, width, height)
            }
            val resizable = ResizableComponent.create(xr) { event ->
                if (event.resizeState != ResizeEvent.ResizeState.END) return@create
                ContextCompat.getMainExecutor(context).execute { resized(event) }
            }
            panel.addComponent(resizable)
            return window
        }
    }
}

/**
 * Sizes this panel to [pixels] at the app window's meters per pixel, so a
 * window's text is the same size as the app's. A new panel otherwise gets
 * the system's default density, which made it tiny.
 */
private fun PanelEntity.matchScale(main: PanelEntity, pixels: IntSize2d) {
    sizeInPixels = pixels
    val metersPerPixel = main.size.width / main.sizeInPixels.width
    size = FloatSize2d(pixels.width * metersPerPixel, pixels.height * metersPerPixel)
    Log.i(
        "XrBridge",
        "window ${pixels.width}x${pixels.height}px -> ${size.width}x${size.height}m " +
            "(${sizeInPixels.width}x${sizeInPixels.height}px); app " +
            "${main.sizeInPixels.width}x${main.sizeInPixels.height}px ${main.size.width}x${main.size.height}m",
    )
}

/** Draws [rect] of the canvas and forwards input into it. */
private class CanvasWindowView(
    context: Context,
    val mode: CanvasMode,
    var rect: Rect,
) : View(context) {
    init {
        isFocusable = true
        isFocusableInTouchMode = true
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
        if (event.actionMasked == MotionEvent.ACTION_DOWN) requestFocus()
        return shifted(event, mode.view::onTouchEvent)
    }

    override fun onGenericMotionEvent(event: MotionEvent): Boolean =
        shifted(event, mode.view::onGenericMotionEvent)

    override fun onHoverEvent(event: MotionEvent): Boolean =
        shifted(event, mode.view::onHoverEvent)

    override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean =
        mode.view.dispatchKeyEvent(event)

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? =
        mode.view.onCreateInputConnection(outAttrs)
}

/**
 * The engine drawing into one large image instead of the app's window.
 * The app's own FlutterView is detached and hidden until [exit].
 */
private class CanvasMode private constructor(
    private val activity: Activity,
    private val engine: FlutterEngine,
    private val original: FlutterView,
    private val content: FrameLayout,
    val image: CanvasImageView,
    val view: FlutterView,
    val mainWidth: Int,
    val mainHeight: Int,
) {
    val mirrors: MutableSet<View> get() = image.mirrors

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
        view.detachFromFlutterEngine()
        content.removeView(view)
        original.visibility = View.VISIBLE
        original.attachToFlutterEngine(engine)
    }

    companion object {
        fun enter(activity: Activity, engine: FlutterEngine): CanvasMode? {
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
            return CanvasMode(activity, engine, original, content, image, view, width, height)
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

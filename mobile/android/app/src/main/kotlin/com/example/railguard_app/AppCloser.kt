package com.example.railguard_app

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.Process
import flutter.overlay.window.flutter_overlay_window.OverlayService
import io.flutter.Log
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/**
 * Closes RailGuard when the driver confirms it on the bubble (bubble_close.dart).
 *
 * Both or neither. The bubble, the app and the location service share one
 * process, so ending the process ends all three at once, and no state exists
 * in which the app runs on without its bubble. Nothing stored is touched:
 * sign-in and duty are read back on the next launch.
 */
object AppCloser {
    private const val TAG = "RG_CLOSE"
    private const val CHANNEL = "railguard/app_control"

    /** flutter_overlay_window's name for the bubble's engine (OverlayConstants.CACHED_TAG). */
    private const val BUBBLE_ENGINE = "myCachedEngine"

    /** Time for Android to take the bubble and the app off the screen first. */
    private const val KILL_DELAY_MS = 400L

    /**
     * Listens on the bubble's own engine. Holds the application context, not the
     * activity: the bubble outlives the activity, and must still be closable.
     */
    fun attach(context: Context) {
        val engine = FlutterEngineCache.getInstance().get(BUBBLE_ENGINE)
        if (engine == null) {
            // The bubble's ✕ then reports that it could not close, and stays.
            Log.e(TAG, "no bubble engine, close not available")
            return
        }
        val app = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "closeApp") close(app, result) else result.notImplemented()
            }
        Log.i(TAG, "ready")
    }

    private fun close(app: Context, result: MethodChannel.Result) {
        // First, and the only step that may fail: without it Android would start
        // the (sticky) bubble service again after the process ends. If it throws,
        // nothing has been closed.
        try {
            app.stopService(Intent(app, OverlayService::class.java))
        } catch (e: Exception) {
            Log.e(TAG, "not closed", e)
            result.error("NOT_CLOSED", e.message, null)
            return
        }
        // The bubble is going, so from here the app goes too, whatever happens below.
        Handler(Looper.getMainLooper()).postDelayed({ Process.killProcess(Process.myPid()) }, KILL_DELAY_MS)
        result.success(true)
        try {
            val am = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            am.appTasks.forEach { it.finishAndRemoveTask() }
        } catch (e: Exception) {
            Log.w(TAG, "task left in recents: ${e.message}")
        }
    }
}

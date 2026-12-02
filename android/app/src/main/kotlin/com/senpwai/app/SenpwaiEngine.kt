package com.senpwai.app

import android.content.Context
import android.os.PowerManager
import android.util.Log
import androidx.annotation.MainThread
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * The process's only Flutter engine. Whoever needs it first (the Activity,
 * the download service or a tracker job) creates it, and it lives until the
 * process dies, so downloads, tracking and extensions share one Dart runtime.
 */
object SenpwaiEngine {
    private const val TAG = "SenpwaiEngine"

    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private val ready = CompletableDeferred<Unit>()
    private lateinit var appContext: Context
    private var activity: MainActivity? = null
    private var openDownloadsPending = false

    @MainThread
    fun get(context: Context): FlutterEngine {
        engine?.let { return it }
        appContext = context.applicationContext
        Log.i(TAG, "Creating engine")
        val created = FlutterEngine(appContext)
        channel = MethodChannel(created.dartExecutor.binaryMessenger, "senpwai/engine").apply {
            setMethodCallHandler(::handle)
        }
        created.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        engine = created
        return created
    }

    @MainThread
    fun attachActivity(attached: MainActivity) {
        activity = attached
        send("activityAttached", true)
    }

    /** A replacement Activity may attach before the old one is destroyed. */
    @MainThread
    fun detachActivity(detached: MainActivity) {
        if (activity !== detached) return
        activity = null
        send("activityAttached", false)
    }

    @MainThread
    fun openDownloads() {
        if (ready.isCompleted) {
            channel?.invokeMethod("openDownloads", null)
        } else {
            openDownloadsPending = true
        }
    }

    /** Sends [method] to Dart once it is listening; dropped before then. */
    @MainThread
    fun send(method: String, arguments: Any? = null) {
        if (ready.isCompleted) channel?.invokeMethod(method, arguments)
    }

    suspend fun awaitReady() = ready.await()

    /** Calls Dart and waits for its reply. Main thread only. */
    suspend fun invoke(method: String, arguments: Any? = null): Any? =
        suspendCancellableCoroutine { continuation ->
            val target = channel
            if (target == null) {
                continuation.resumeWithException(IllegalStateException("Engine not created"))
                return@suspendCancellableCoroutine
            }
            target.invokeMethod(method, arguments, object : MethodChannel.Result {
                override fun success(result: Any?) = continuation.resume(result)

                override fun error(code: String, message: String?, details: Any?) =
                    continuation.resumeWithException(RuntimeException("$code: $message"))

                override fun notImplemented() =
                    continuation.resumeWithException(RuntimeException("$method is not implemented"))
            })
        }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ready" -> {
                ready.complete(Unit)
                result.success(
                    mapOf(
                        "activityAttached" to (activity != null),
                        "downloadServiceRunning" to DownloadService.running,
                        "openDownloads" to openDownloadsPending,
                    ),
                )
                openDownloadsPending = false
            }
            "startDownloadService" -> DownloadService.start(appContext, result)
            "updateDownloadNotification" -> {
                DownloadService.update(appContext, call.arguments as Map<*, *>)
                result.success(null)
            }
            "stopDownloadService" -> {
                DownloadService.stop(appContext)
                result.success(null)
            }
            "configureTrackerChecks" -> {
                TrackerWorker.configure(appContext, call.argument<Int>("intervalHours") ?: 0)
                result.success(null)
            }
            "isIgnoringBatteryOptimizations" -> {
                val power = appContext.getSystemService(PowerManager::class.java)
                result.success(power.isIgnoringBatteryOptimizations(appContext.packageName))
            }
            "requestIgnoreBatteryOptimizations" -> {
                val current = activity
                if (current == null) result.success(false) else current.requestBatteryExemption(result)
            }
            else -> result.notImplemented()
        }
    }
}

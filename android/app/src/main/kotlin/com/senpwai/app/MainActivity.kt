package com.senpwai.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Shows the process-wide engine; destroying the Activity leaves it running. */
class MainActivity : FlutterActivity() {
    private var updateInstaller: MethodChannel? = null
    private var batteryExemptionResult: MethodChannel.Result? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine = SenpwaiEngine.get(context)

    override fun shouldDestroyEngineWithHost() = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        SenpwaiEngine.attachActivity(this)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    override fun onDestroy() {
        SenpwaiEngine.detachActivity(this)
        batteryExemptionResult?.success(false)
        batteryExemptionResult = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        updateInstaller = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "senpwai/update_installer",
        ).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val filePath = call.argument<String>("path")
                        if (filePath.isNullOrBlank()) {
                            result.error("invalid_path", "Missing prepared APK path.", null)
                            return@setMethodCallHandler
                        }
                        try {
                            openApkInstaller(File(filePath))
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("install_failed", error.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    // The engine outlives this Activity, so drop handlers that hold it.
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updateInstaller?.setMethodCallHandler(null)
        updateInstaller = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    fun requestBatteryExemption(result: MethodChannel.Result) {
        batteryExemptionResult?.success(isIgnoringBatteryOptimizations())
        batteryExemptionResult = result
        @Suppress("DEPRECATION")
        startActivityForResult(
            Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                Uri.parse("package:$packageName"),
            ),
            BATTERY_EXEMPTION_REQUEST,
        )
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != BATTERY_EXEMPTION_REQUEST) return
        batteryExemptionResult?.success(isIgnoringBatteryOptimizations())
        batteryExemptionResult = null
    }

    private fun isIgnoringBatteryOptimizations() =
        getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)

    private fun handleIntent(intent: Intent?) {
        if (intent?.getBooleanExtra(EXTRA_OPEN_DOWNLOADS, false) != true) return
        intent.removeExtra(EXTRA_OPEN_DOWNLOADS)
        SenpwaiEngine.openDownloads()
    }

    private fun openApkInstaller(apk: File) {
        require(apk.isFile) { "The prepared APK is missing." }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ),
            )
            return
        }

        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.update_provider",
            apk,
        )
        startActivity(
            Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                data = apkUri
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
                putExtra(Intent.EXTRA_RETURN_RESULT, false)
            },
        )
    }

    companion object {
        const val EXTRA_OPEN_DOWNLOADS = "com.senpwai.app.OPEN_DOWNLOADS"
        private const val BATTERY_EXEMPTION_REQUEST = 4201
    }
}

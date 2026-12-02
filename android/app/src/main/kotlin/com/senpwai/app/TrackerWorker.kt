package com.senpwai.app

import android.content.Context
import android.util.Log
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.util.concurrent.TimeUnit
import kotlin.time.Duration.Companion.minutes

/** A scheduled tracker check: wakes the engine (starting the process if needed) and waits for it. */
class TrackerWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = try {
        // WorkManager stops a job after 10 minutes; leave room to report back.
        withTimeout(9.minutes) {
            withContext(Dispatchers.Main) {
                SenpwaiEngine.get(applicationContext)
                SenpwaiEngine.awaitReady()
                SenpwaiEngine.invoke("runTrackerCheck")
            }
        }
        Result.success()
    } catch (error: Exception) {
        Log.w(TAG, "Tracker check failed", error)
        Result.failure()
    }

    companion object {
        private const val TAG = "SenpwaiTracker"
        private const val UNIQUE_NAME = "senpwai.tracker_check"

        // Registered by the workmanager plugin before the single-engine
        // rewrite; its worker class no longer exists.
        private const val LEGACY_UNIQUE_NAME = "senpwai.tracking"

        fun configure(context: Context, intervalHours: Int) {
            val workManager = WorkManager.getInstance(context)
            workManager.cancelUniqueWork(LEGACY_UNIQUE_NAME)
            if (intervalHours <= 0) {
                workManager.cancelUniqueWork(UNIQUE_NAME)
                return
            }
            workManager.enqueueUniquePeriodicWork(
                UNIQUE_NAME,
                ExistingPeriodicWorkPolicy.UPDATE,
                PeriodicWorkRequestBuilder<TrackerWorker>(intervalHours.toLong(), TimeUnit.HOURS)
                    .setConstraints(
                        Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build(),
                    )
                    .build(),
            )
        }
    }
}

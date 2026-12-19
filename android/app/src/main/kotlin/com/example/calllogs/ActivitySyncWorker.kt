package com.example.calllogs

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

internal class ActivitySyncWorker(
    context: Context,
    params: WorkerParameters,
) : Worker(context, params) {

    override fun doWork(): Result {
        if (ActivitySyncService.companySim(applicationContext).isBlank() ||
            !ActivitySyncService.apiKeyConfigured()
        ) {
            return Result.success()
        }
        return try {
            ActivitySyncService.sync(applicationContext)
            Result.success()
        } catch (error: Exception) {
            ActivitySyncService.recordFailure(applicationContext, error)
            // Retry with backoff a few times, then wait for the next trigger.
            if (runAttemptCount < MAX_ATTEMPTS) Result.retry() else Result.success()
        }
    }

    companion object {
        private const val UNIQUE_WORK_NAME = "sunset-hourly-activity-sync"
        private const val UNIQUE_IMMEDIATE_WORK_NAME = "sunset-immediate-activity-sync"
        private const val UNIQUE_CALL_END_WORK_NAME = "sunset-call-end-sync"
        private const val MAX_ATTEMPTS = 5

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<ActivitySyncWorker>(
                1,
                TimeUnit.HOURS,
            )
                .setConstraints(networkConstraints())
                .build()

            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                UNIQUE_WORK_NAME,
                ExistingPeriodicWorkPolicy.UPDATE,
                request,
            )
        }

        fun scheduleImmediate(context: Context) {
            val request = OneTimeWorkRequestBuilder<ActivitySyncWorker>()
                .setConstraints(networkConstraints())
                .build()

            WorkManager.getInstance(context).enqueueUniqueWork(
                UNIQUE_IMMEDIATE_WORK_NAME,
                ExistingWorkPolicy.KEEP,
                request,
            )
        }

        fun scheduleAfterCall(context: Context) {
            // Android writes the call-log row a moment after the call ends.
            val request = OneTimeWorkRequestBuilder<ActivitySyncWorker>()
                .setInitialDelay(15, TimeUnit.SECONDS)
                .setConstraints(networkConstraints())
                .build()

            WorkManager.getInstance(context).enqueueUniqueWork(
                UNIQUE_CALL_END_WORK_NAME,
                ExistingWorkPolicy.APPEND_OR_REPLACE,
                request,
            )
        }

        private fun networkConstraints(): Constraints =
            Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
    }
}

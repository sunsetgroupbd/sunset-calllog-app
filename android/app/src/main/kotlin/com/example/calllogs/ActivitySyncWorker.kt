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
import java.io.IOException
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
            if (error is ActivitySyncService.ApiException) {
                if (error.retryable) Result.retry() else Result.success()
            } else if (error is IOException) {
                Result.retry()
            } else {
                Result.retry()
            }
        }
    }

    companion object {
        private const val UNIQUE_WORK_NAME = "sunset-hourly-activity-sync"
        private const val UNIQUE_IMMEDIATE_WORK_NAME = "sunset-immediate-activity-sync"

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

        private fun networkConstraints(): Constraints =
            Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
    }
}

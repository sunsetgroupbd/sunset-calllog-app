package com.example.calllogs

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "com.sunset.call_activity"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ActivitySyncService.deviceId(applicationContext)
        ActivitySyncWorker.schedule(applicationContext)
        ActivitySyncWorker.scheduleImmediate(applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> result.success(ActivitySyncService.status(applicationContext))
                    "ping" -> runAsync(result) {
                        ActivitySyncService.ping(applicationContext)
                    }
                    "saveSim" -> {
                        val simNumber = call.argument<String>("simNumber").orEmpty()
                        try {
                            ActivitySyncService.saveCompanySim(applicationContext, simNumber)
                            ActivitySyncWorker.schedule(applicationContext)
                            ActivitySyncWorker.scheduleImmediate(applicationContext)
                            runAsync(result) { ActivitySyncService.ping(applicationContext) }
                        } catch (error: IllegalArgumentException) {
                            result.error("INVALID_SIM", error.message, null)
                        }
                    }
                    "getActiveSims" -> runAsync(result) {
                        ActivitySyncService.activeSimOptions(applicationContext)
                    }
                    "selectCompanySim" -> {
                        val subscriptionId = call.argument<Int>("subscriptionId")
                        if (subscriptionId == null) {
                            result.error(
                                "INVALID_SIM_SELECTION",
                                "Select an active SIM slot.",
                                null,
                            )
                        } else {
                            runAsync(result) {
                                ActivitySyncService.selectCompanySubscription(
                                    applicationContext,
                                    subscriptionId,
                                )
                                ActivitySyncWorker.schedule(applicationContext)
                                ActivitySyncWorker.scheduleImmediate(applicationContext)
                                ActivitySyncService.status(applicationContext)
                            }
                        }
                    }
                    "syncNow" -> runAsync(result) {
                        ActivitySyncService.sync(applicationContext)
                        ActivitySyncService.status(applicationContext)
                    }
                    "requestCallPermission" -> requestCallPermission(result)
                    "requestBatteryExemption" -> {
                        if (!ActivitySyncService.batteryOptimizationIgnored(applicationContext)) {
                            startActivity(
                                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                },
                            )
                        }
                        result.success(null)
                    }
                    "openAppSettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.parse("package:$packageName")
                            },
                        )
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun runAsync(
        result: MethodChannel.Result,
        operation: () -> Any?,
    ) {
        executor.execute {
            try {
                val value = operation()
                mainHandler.post { result.success(value) }
            } catch (error: Exception) {
                ActivitySyncService.recordFailure(applicationContext, error)
                mainHandler.post {
                    result.error(
                        "ACTIVITY_SYNC_FAILED",
                        error.message ?: error.javaClass.simpleName,
                        ActivitySyncService.status(applicationContext),
                    )
                }
            }
        }
    }

    private fun requestCallPermission(result: MethodChannel.Result) {
        if (ActivitySyncService.callLogPermission(this)) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.error("PERMISSION_REQUEST_ACTIVE", "A permission request is already active.", null)
            return
        }
        pendingPermissionResult = result
        requestPermissions(
            arrayOf(
                Manifest.permission.READ_CALL_LOG,
                Manifest.permission.READ_PHONE_STATE,
                Manifest.permission.READ_PHONE_NUMBERS,
            ),
            CALL_PERMISSION_REQUEST,
        )
    }

    @Deprecated("Deprecated in Android")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == CALL_PERMISSION_REQUEST) {
            pendingPermissionResult?.success(ActivitySyncService.callLogPermission(this))
            pendingPermissionResult = null
        }
    }

    override fun onDestroy() {
        pendingPermissionResult?.error(
            "ACTIVITY_CLOSED",
            "The activity closed before the permission result was returned.",
            null,
        )
        pendingPermissionResult = null
        executor.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val CALL_PERMISSION_REQUEST = 1401
    }
}

package com.example.calllogs

import android.Manifest
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.os.Build
import android.os.Process
import android.provider.CallLog
import android.telephony.SubscriptionManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

internal object ActivitySyncService {
    private const val BASE_URL =
        "https://callapi.sunsetgroupbd.com/api/v1/app-activity"
    private const val PREFS_NAME = "sunset_activity"
    private const val API_TIMEOUT_MS = 30_000
    private const val MAX_CALL_AGE_MS = 400L * 24 * 60 * 60 * 1000
    private val zone = ZoneId.of("Asia/Dhaka")

    class ApiException(
        message: String,
        val retryable: Boolean,
    ) : IOException(message)

    fun deviceId(context: Context): String {
        val prefs = preferences(context)
        val current = prefs.getString("device_id", null)
        if (current != null) return current
        val created = UUID.randomUUID().toString()
        prefs.edit().putString("device_id", created).apply()
        return created
    }

    fun companySim(context: Context): String =
        preferences(context).getString("sim_number", "").orEmpty()

    fun apiKeyConfigured(): Boolean = BuildConfig.MOBILE_APP_KEY.isNotBlank()

    fun saveCompanySim(context: Context, number: String) {
        val digits = number.filter(Char::isDigit)
        require(digits.length >= 10) { "Enter a company SIM number with at least 10 digits." }
        val prefs = preferences(context)
        val normalized = number.trim()
        val editor = prefs.edit().putString("sim_number", normalized)
        if (prefs.getString("sim_number", "").orEmpty() != normalized) {
            editor.remove("company_subscription_id")
                .remove("last_sync_warning")
        }
        editor.apply()
    }

    fun activeSimOptions(context: Context): List<Map<String, Any?>> {
        require(
            context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) ==
                PackageManager.PERMISSION_GRANTED,
        ) { "Grant Phone permission before selecting the company SIM slot." }

        val manager = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE)
            as SubscriptionManager
        val selectedId = preferences(context).getInt("company_subscription_id", -1)
        return manager.activeSubscriptionInfoList.orEmpty()
            .sortedBy { it.simSlotIndex }
            .map { subscription ->
                mapOf(
                    "subscriptionId" to subscription.subscriptionId,
                    "slotIndex" to subscription.simSlotIndex,
                    "carrierName" to subscription.carrierName?.toString().orEmpty(),
                    "selected" to (subscription.subscriptionId == selectedId),
                )
            }
    }

    fun selectCompanySubscription(context: Context, subscriptionId: Int) {
        require(companySim(context).isNotBlank()) {
            "Save the company SIM number before selecting its SIM slot."
        }
        require(activeSimOptions(context).any {
            it["subscriptionId"] == subscriptionId
        }) {
            "That SIM is no longer active. Refresh the SIM list and select the current company SIM."
        }
        preferences(context).edit()
            .putInt("company_subscription_id", subscriptionId)
            .remove("last_sync_warning")
            .apply()
    }

    fun callLogPermission(context: Context): Boolean {
        val permissions = arrayOf(
            Manifest.permission.READ_CALL_LOG,
            Manifest.permission.READ_PHONE_STATE,
            Manifest.permission.READ_PHONE_NUMBERS,
        )
        return permissions.all {
            context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
    }

    fun usageAccessPermission(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                context.packageName,
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                context.packageName,
            )
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun status(context: Context): Map<String, Any?> {
        val prefs = preferences(context)
        val counts = ActivitySyncDatabase(context).use { it.counts() }
        return mapOf(
            "deviceId" to deviceId(context),
            "simNumber" to companySim(context),
            "selectedSubscriptionId" to if (prefs.contains("company_subscription_id")) {
                prefs.getInt("company_subscription_id", -1)
            } else {
                null
            },
            "matched" to if (prefs.contains("matched")) prefs.getBoolean("matched", false) else null,
            "employeeName" to prefs.getString("employee_name", null),
            "connectionMessage" to prefs.getString("connection_message", "Not connected"),
            "lastAttempt" to prefs.getString("last_attempt", null),
            "lastSuccess" to prefs.getString("last_success", null),
            "lastError" to prefs.getString("last_error", null),
            "lastSyncWarning" to prefs.getString("last_sync_warning", null),
            "lastCallSyncAt" to prefs.getString("last_call_sync_at", null),
            "lastUsageSyncAt" to prefs.getString("last_usage_sync_at", null),
            "pendingCalls" to (counts["pending"] ?: 0),
            "syncedCalls" to (counts["synced"] ?: 0),
            "rejectedCalls" to (counts["rejected"] ?: 0),
            "callLogPermission" to callLogPermission(context),
            "usageAccessPermission" to usageAccessPermission(context),
        )
    }

    fun ping(context: Context): Map<String, Any?> {
        preferences(context).edit().putString("last_attempt", nowIso()).apply()
        try {
            pingApi(context)
        } catch (error: Exception) {
            recordFailure(context, error)
            throw error
        }
        return status(context)
    }

    fun sync(context: Context) {
        val simNumber = companySim(context)
        require(simNumber.isNotBlank()) { "Save the company SIM number in Settings before syncing." }

        preferences(context).edit()
            .putString("last_attempt", nowIso())
            .putString("last_error", "")
            .putString("last_sync_warning", "")
            .apply()

        pingApi(context)

        var callWarning: String? = null
        if (callLogPermission(context)) {
            callWarning = collectCompanyCalls(context, simNumber).warning
        }
        uploadPendingCalls(context)

        if (usageAccessPermission(context)) {
            uploadUsage(context, simNumber)
        }

        val prefs = preferences(context)
        prefs.edit()
            .putString("last_success", nowIso())
            .putString("last_error", callWarning.orEmpty())
            .putString("last_sync_warning", callWarning.orEmpty())
            .apply()
    }

    fun recordFailure(context: Context, error: Exception) {
        preferences(context).edit()
            .putString("last_attempt", nowIso())
            .putString("last_error", error.message ?: error.javaClass.simpleName)
            .apply()
    }

    private fun pingApi(context: Context) {
        preferences(context).edit()
            .remove("matched")
            .remove("employee_name")
            .putString("connection_message", "Checking company connection…")
            .putString("last_error", "")
            .apply()

        val request = JSONObject()
            .put("device_id", deviceId(context))
            .put("sim_number", companySim(context))
            .put("app_version", appVersion(context))
            .put("device_model", "${Build.MANUFACTURER} ${Build.MODEL}".trim())
            .put("permissions", permissionJson(context))

        val response = post(context, "/ping", request)
        val matched = response.optBoolean("matched", false)
        val employeeName = response.optString("employee_name").takeIf { it.isNotBlank() }
        val message = if (matched && employeeName != null) {
            "Connected as $employeeName"
        } else {
            "Number not linked, contact admin"
        }
        preferences(context).edit()
            .putBoolean("matched", matched)
            .putString("employee_name", employeeName)
            .putString("connection_message", message)
            .putString("last_error", "")
            .putString("last_call_sync_at", response.optString("last_call_sync_at"))
            .putString("last_usage_sync_at", response.optString("last_usage_sync_at"))
            .apply()
    }

    private data class CallCollectionResult(val warning: String?)

    private fun collectCompanyCalls(
        context: Context,
        simNumber: String,
    ): CallCollectionResult {
        val companySubscriptionId = findCompanySubscriptionId(context, simNumber)
            ?: return CallCollectionResult(
                "${countRecentCalls(context)} recent call record(s) could not be linked to an active company SIM. Select the company SIM slot in Settings.",
            )

        val cutoff = System.currentTimeMillis() - MAX_CALL_AGE_MS
        val projection = arrayOf(
            CallLog.Calls._ID,
            CallLog.Calls.NUMBER,
            CallLog.Calls.TYPE,
            CallLog.Calls.DATE,
            CallLog.Calls.DURATION,
            CallLog.Calls.PHONE_ACCOUNT_ID,
        )
        var observedCalls = 0
        var matchedCalls = 0
        var missingAccountIds = 0
        val database = ActivitySyncDatabase(context)
        val cursor: Cursor? = context.contentResolver.query(
            CallLog.Calls.CONTENT_URI,
            projection,
            "${CallLog.Calls.DATE} >= ?",
            arrayOf(cutoff.toString()),
            "${CallLog.Calls.DATE} ASC",
        )
        cursor?.use { calls ->
            val accountIndex = calls.getColumnIndex(CallLog.Calls.PHONE_ACCOUNT_ID)
            while (calls.moveToNext()) {
                val type = callType(calls.getInt(calls.getColumnIndexOrThrow(CallLog.Calls.TYPE)))
                    ?: continue
                val timestamp = calls.getLong(calls.getColumnIndexOrThrow(CallLog.Calls.DATE))
                if (timestamp > System.currentTimeMillis()) {
                    continue
                }
                observedCalls++
                if (accountIndex < 0 || calls.isNull(accountIndex)) {
                    missingAccountIds++
                    continue
                }
                if (calls.getString(accountIndex) != companySubscriptionId.toString()) {
                    continue
                }
                matchedCalls++

                val duration = calls.getLong(
                    calls.getColumnIndexOrThrow(CallLog.Calls.DURATION),
                ).coerceAtLeast(0)
                val number = calls.getString(
                    calls.getColumnIndexOrThrow(CallLog.Calls.NUMBER),
                ).orEmpty()
                val call = JSONObject()
                    .put(
                        "client_id",
                        calls.getLong(calls.getColumnIndexOrThrow(CallLog.Calls._ID)).toString(),
                    )
                    .put("sim_number", simNumber)
                    .put("number", number)
                    .put("type", type)
                    .put("started_at", formatLocalIso(timestamp))
                    .put("duration_sec", if (type == "missed" || type == "rejected") 0 else duration)
                database.insertPendingCall(call)
            }
        } ?: throw IOException("Android did not provide access to the call log.")
        database.close()
        val warning = when {
            missingAccountIds > 0 ->
                "$missingAccountIds call record(s) had no SIM identifier and were not uploaded."
            observedCalls > 0 && matchedCalls == 0 ->
                "No recent call records matched the selected company SIM slot. Confirm the SIM selection in Settings."
            else -> null
        }
        return CallCollectionResult(warning)
    }

    private fun countRecentCalls(context: Context): Int {
        val cutoff = System.currentTimeMillis() - MAX_CALL_AGE_MS
        val cursor = context.contentResolver.query(
            CallLog.Calls.CONTENT_URI,
            arrayOf(CallLog.Calls._ID),
            "${CallLog.Calls.DATE} >= ?",
            arrayOf(cutoff.toString()),
            null,
        ) ?: return 0
        return cursor.use { it.count }
    }

    private fun findCompanySubscriptionId(context: Context, simNumber: String): Int? {
        val manager = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE)
            as SubscriptionManager
        val normalizedCompanyNumber = normalizeNumber(simNumber)
        val matching = manager.activeSubscriptionInfoList.orEmpty().filter { subscription ->
            normalizeNumber(subscription.number.orEmpty()) == normalizedCompanyNumber
        }
        matching.singleOrNull()?.let { return it.subscriptionId }

        val selectedId = preferences(context).getInt("company_subscription_id", -1)
        return manager.activeSubscriptionInfoList.orEmpty()
            .singleOrNull { it.subscriptionId == selectedId }
            ?.subscriptionId
    }

    private fun normalizeNumber(value: String): String =
        value.filter(Char::isDigit).takeLast(10)

    private fun callType(type: Int): String? = when (type) {
        CallLog.Calls.OUTGOING_TYPE -> "outgoing"
        CallLog.Calls.INCOMING_TYPE -> "incoming"
        CallLog.Calls.MISSED_TYPE -> "missed"
        CallLog.Calls.REJECTED_TYPE -> "rejected"
        else -> null
    }

    private fun uploadPendingCalls(context: Context) {
        val database = ActivitySyncDatabase(context)
        try {
            for (simNumber in database.pendingSimNumbers()) {
                while (true) {
                    val calls = database.pendingCalls(simNumber, 500)
                    if (calls.isEmpty()) break

                    val payload = JSONObject()
                        .put("device_id", deviceId(context))
                        .put("sim_number", simNumber)
                        .put("permissions", permissionJson(context))
                        .put("calls", JSONArray(calls))
                    val response = post(context, "/calls/sync", payload)
                    val results = response.optJSONArray("results")
                        ?: throw ApiException("Call sync response is missing results.", false)
                    if (results.length() != calls.size) {
                        throw ApiException("Call sync returned an incomplete result batch.", false)
                    }

                    for (index in 0 until results.length()) {
                        val result = results.optJSONObject(index)
                            ?: throw ApiException("Call sync returned an invalid result.", false)
                        val clientId = result.optString("client_id")
                        if (clientId != calls[index].getString("client_id")) {
                            throw ApiException("Call sync result order did not match the request.", false)
                        }
                        when (result.optString("status")) {
                            "accepted", "duplicate" ->
                                database.updateCall(clientId, "synced", null)
                            "rejected" ->
                                database.updateCall(
                                    clientId,
                                    "rejected",
                                    result.optString("reason"),
                                )
                            else ->
                                throw ApiException("Call sync returned an unknown record status.", false)
                        }
                    }
                }
            }
        } finally {
            database.close()
        }
    }

    private fun uploadUsage(context: Context, simNumber: String) {
        val usageDays = buildUsageDays(context)
        val payload = JSONObject()
            .put("device_id", deviceId(context))
            .put("sim_number", simNumber)
            .put("permissions", permissionJson(context))
            .put("days", usageDays)
        val response = post(context, "/usage/sync", payload)
        val rejected = response.optJSONArray("rejected")
        if (rejected != null && rejected.length() > 0) {
            throw ApiException(
                "The server rejected ${rejected.length()} app-usage record(s).",
                false,
            )
        }
        preferences(context).edit().putString("last_usage_sync_at", nowIso()).apply()
    }

    private fun buildUsageDays(context: Context): JSONArray {
        val manager = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val today = LocalDate.now(zone)
        val dates = listOf(today.minusDays(1), today)
        val rangeStart = dates.first().atStartOfDay(zone).toInstant().toEpochMilli()
        val rangeEnd = System.currentTimeMillis()
        val launcherPackage = context.packageManager.resolveActivity(
            android.content.Intent(android.content.Intent.ACTION_MAIN).addCategory(
                android.content.Intent.CATEGORY_HOME,
            ),
            PackageManager.MATCH_DEFAULT_ONLY,
        )?.activityInfo?.packageName

        val intervals = mutableMapOf<String, MutableList<Pair<Long, Long>>>()
        var foregroundPackage: String? = null
        var foregroundSince: Long? = null
        val useActivityEvents = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        val events = manager.queryEvents(rangeStart, rangeEnd)
        val event = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val packageName = event.packageName ?: continue
            if (
                packageName == context.packageName ||
                packageName == launcherPackage ||
                packageName == "com.whatsapp" ||
                packageName == "com.whatsapp.w4b"
            ) {
                continue
            }
            val isResume = if (useActivityEvents) {
                event.eventType == UsageEvents.Event.ACTIVITY_RESUMED
            } else {
                event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND
            }
            val isPause = if (useActivityEvents) {
                event.eventType == UsageEvents.Event.ACTIVITY_PAUSED
            } else {
                event.eventType == UsageEvents.Event.MOVE_TO_BACKGROUND
            }
            if (isResume) {
                if (foregroundPackage != packageName) {
                    foregroundPackage?.let { previousPackage ->
                        foregroundSince?.let { start ->
                            if (event.timeStamp > start) {
                                intervals.getOrPut(previousPackage) { mutableListOf() } +=
                                    start to event.timeStamp
                            }
                        }
                    }
                    foregroundPackage = packageName
                    foregroundSince = event.timeStamp
                }
            } else if (isPause && foregroundPackage == packageName) {
                foregroundSince?.let { start ->
                    if (event.timeStamp > start) {
                        intervals.getOrPut(packageName) { mutableListOf() } +=
                            start to event.timeStamp
                    }
                }
                foregroundPackage = null
                foregroundSince = null
            }
        }
        foregroundPackage?.let { packageName ->
            foregroundSince?.let { start ->
                if (rangeEnd > start) {
                    intervals.getOrPut(packageName) { mutableListOf() } +=
                        start to rangeEnd
                }
            }
        }

        val appsForDate = dates.associateWith { date ->
            val start = date.atStartOfDay(zone).toInstant().toEpochMilli()
            val end = date.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()
            val apps = JSONArray()
            val records = intervals.mapNotNull { (packageName, appIntervals) ->
                val clipped = appIntervals.mapNotNull { (from, to) ->
                    val clippedStart = maxOf(from, start)
                    val clippedEnd = minOf(to, end, rangeEnd)
                    if (clippedEnd > clippedStart) clippedStart to clippedEnd else null
                }.sortedBy { it.first }
                val totalSeconds = clipped.sumOf { (from, to) -> (to - from) / 1000 }
                if (totalSeconds <= 0) {
                    null
                } else {
                    UsageRecord(
                        packageName = packageName,
                        seconds = totalSeconds,
                        intervals = clipped,
                    )
                }
            }.sortedByDescending { it.seconds }

            if (records.size > 300) {
                throw ApiException(
                    "Usage data contains ${records.size} apps for $date; the API limit is 300.",
                    false,
                )
            }
            for (record in records) {
                val app = JSONObject()
                    .put("package", record.packageName)
                    .put("name", appName(context, record.packageName))
                    .put("foreground_sec", record.seconds.coerceAtMost(86_400).toInt())
                val lastUsed = record.intervals.maxOfOrNull { it.second }
                if (lastUsed != null) app.put("last_used_at", formatLocalIso(lastUsed))
                if (record.intervals.size <= 500) {
                    val encodedIntervals = JSONArray()
                    record.intervals.forEach { (from, to) ->
                        encodedIntervals.put(
                            JSONArray()
                                .put(formatLocalIso(from))
                                .put(formatLocalIso(to)),
                        )
                    }
                    app.put("intervals", encodedIntervals)
                }
                apps.put(app)
            }
            JSONObject()
                .put("date", date.toString())
                .put("apps", apps)
        }
        return JSONArray(dates.map { appsForDate.getValue(it) })
    }

    private data class UsageRecord(
        val packageName: String,
        val seconds: Long,
        val intervals: List<Pair<Long, Long>>,
    )

    private fun appName(context: Context, packageName: String): String {
        return try {
            context.packageManager.getApplicationLabel(
                context.packageManager.getApplicationInfo(packageName, 0),
            ).toString()
        } catch (_: PackageManager.NameNotFoundException) {
            packageName
        }
    }

    private fun permissionJson(context: Context): JSONObject =
        JSONObject()
            .put("call_log", callLogPermission(context))
            .put("usage_access", usageAccessPermission(context))

    private fun post(context: Context, path: String, payload: JSONObject): JSONObject {
        val key = BuildConfig.MOBILE_APP_KEY
        if (key.isBlank()) {
            throw ApiException(
                "APP_KEY is missing from this build. Configure APP_KEY before building.",
                false,
            )
        }

        val connection = (URL("$BASE_URL$path").openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = API_TIMEOUT_MS
            readTimeout = API_TIMEOUT_MS
            doOutput = true
            setRequestProperty("Content-Type", "application/json; charset=utf-8")
            setRequestProperty("Accept", "application/json")
            setRequestProperty("X-App-Key", key)
        }
        try {
            connection.outputStream.use { output ->
                output.write(payload.toString().toByteArray(Charsets.UTF_8))
            }
            val statusCode = connection.responseCode
            val stream = if (statusCode in 200..299) {
                connection.inputStream
            } else {
                connection.errorStream
            }
            val responseText = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (statusCode !in 200..299) {
                val detail = try {
                    val error = JSONObject(responseText).opt("detail")
                    if (error is String) error else error?.toString() ?: responseText
                } catch (_: org.json.JSONException) {
                    responseText
                }
                throw ApiException(
                    "API returned HTTP $statusCode: ${detail.take(400)}",
                    statusCode == 408 || statusCode == 429 || statusCode >= 500,
                )
            }
            return try {
                JSONObject(responseText)
            } catch (error: org.json.JSONException) {
                throw ApiException("API returned invalid JSON: ${error.message}", true)
            }
        } finally {
            connection.disconnect()
        }
    }

    private fun appVersion(context: Context): String {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return info.versionName ?: "unknown"
    }

    private fun preferences(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun nowIso(): String = formatLocalIso(System.currentTimeMillis())

    private fun formatLocalIso(timestamp: Long): String {
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.US)
        format.timeZone = TimeZone.getDefault()
        return format.format(Date(timestamp))
    }
}

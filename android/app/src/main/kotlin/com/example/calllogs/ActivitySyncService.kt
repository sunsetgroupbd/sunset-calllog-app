package com.example.calllogs

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.os.Build
import android.provider.CallLog
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import android.telephony.SubscriptionManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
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
    private const val ONE_DAY_MS = 24L * 60 * 60 * 1000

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
                .remove("calls_collected_through")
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
            .remove("calls_collected_through")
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

    fun batteryOptimizationIgnored(context: Context): Boolean =
        (context.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager)
            .isIgnoringBatteryOptimizations(context.packageName)

    fun status(context: Context): Map<String, Any?> {
        val prefs = preferences(context)
        val (counts, callsToday) = ActivitySyncDatabase(context).use {
            it.counts() to it.countOnDate(nowIso().take(10))
        }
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
            "callsToday" to callsToday,
            "pendingCalls" to (counts["pending"] ?: 0),
            "syncedCalls" to (counts["synced"] ?: 0),
            "rejectedCalls" to (counts["rejected"] ?: 0),
            "callLogPermission" to callLogPermission(context),
            "batteryOptimizationIgnored" to batteryOptimizationIgnored(context),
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
        val employeeName = response.stringOrNull("employee_name")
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
            .putString("last_call_sync_at", response.stringOrNull("last_call_sync_at"))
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

        val collectionStartedAt = System.currentTimeMillis()
        val maxAge = collectionStartedAt - MAX_CALL_AGE_MS
        val collectedThrough = preferences(context).getLong("calls_collected_through", 0L)
        // Re-read one day of overlap; duplicates are ignored by the local queue.
        val cutoff = maxOf(maxAge, collectedThrough - ONE_DAY_MS)
        val projection = arrayOf(
            CallLog.Calls._ID,
            CallLog.Calls.NUMBER,
            CallLog.Calls.TYPE,
            CallLog.Calls.DATE,
            CallLog.Calls.DURATION,
            CallLog.Calls.PHONE_ACCOUNT_ID,
        )
        val companyAccountIds = accountIdsFor(context, companySubscriptionId)
        val seenAccountIds = linkedSetOf<String>()
        var observedCalls = 0
        var matchedCalls = 0
        var missingAccountIds = 0
        val database = ActivitySyncDatabase(context)
        try {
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
                val callAccountId = calls.getString(accountIndex).orEmpty()
                if (seenAccountIds.size < 6) seenAccountIds += callAccountId
                if (callAccountId !in companyAccountIds) {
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
        } finally {
            database.close()
        }
        val warning = when {
            missingAccountIds > 0 ->
                "$missingAccountIds call record(s) had no SIM identifier and were not uploaded."
            observedCalls > 0 && matchedCalls == 0 && collectedThrough == 0L ->
                "No recent call records matched the selected company SIM slot. Confirm the SIM selection in Settings. " +
                    "(SIM ids in call log: ${seenAccountIds.joinToString()}; expected: ${companyAccountIds.joinToString()})"
            else -> null
        }
        if (warning == null) {
            preferences(context).edit().putLong("calls_collected_through", collectionStartedAt).apply()
        }
        return CallCollectionResult(warning)
    }


    /**
     * Call-log rows identify the SIM by a phone-account id. Depending on the
     * phone this is the subscription id, a telecom account-handle id, or the
     * SIM serial (ICCID), so accept every id that belongs to the chosen SIM.
     */
    private fun accountIdsFor(context: Context, subscriptionId: Int): Set<String> {
        val ids = linkedSetOf(subscriptionId.toString())
        try {
            val manager = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE)
                as SubscriptionManager
            manager.activeSubscriptionInfoList.orEmpty()
                .firstOrNull { it.subscriptionId == subscriptionId }
                ?.iccId?.takeIf { it.isNotBlank() }?.let { ids += it }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val telecom = context.getSystemService(Context.TELECOM_SERVICE) as TelecomManager
                val telephony = context.getSystemService(Context.TELEPHONY_SERVICE)
                    as TelephonyManager
                for (handle in telecom.callCapablePhoneAccounts) {
                    if (telephony.getSubscriptionId(handle) == subscriptionId) {
                        ids += handle.id
                    }
                }
            }
        } catch (_: SecurityException) {
            // Fall back to the ids gathered so far.
        }
        return ids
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

    private fun JSONObject.stringOrNull(key: String): String? =
        if (isNull(key)) null else optString(key).takeIf { it.isNotBlank() && it != "null" }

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

    private fun permissionJson(context: Context): JSONObject =
        JSONObject()
            .put("call_log", callLogPermission(context))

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

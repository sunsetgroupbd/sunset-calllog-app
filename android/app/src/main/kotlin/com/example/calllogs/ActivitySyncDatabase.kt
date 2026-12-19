package com.example.calllogs

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject

internal class ActivitySyncDatabase(context: Context) :
    SQLiteOpenHelper(context, "sunset_activity.db", null, 1) {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE calls (
                client_id TEXT PRIMARY KEY NOT NULL,
                sim_number TEXT NOT NULL,
                number TEXT,
                type TEXT NOT NULL,
                started_at TEXT NOT NULL,
                duration_sec INTEGER NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending',
                error TEXT
            )
            """.trimIndent(),
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    fun insertPendingCall(call: JSONObject) {
        val values = ContentValues().apply {
            put("client_id", call.getString("client_id"))
            put("sim_number", call.getString("sim_number"))
            put("number", call.optString("number"))
            put("type", call.getString("type"))
            put("started_at", call.getString("started_at"))
            put("duration_sec", call.getInt("duration_sec"))
            put("status", "pending")
        }
        writableDatabase.insertWithOnConflict(
            "calls",
            null,
            values,
            SQLiteDatabase.CONFLICT_IGNORE,
        )
    }

    fun pendingSimNumbers(): List<String> {
        val numbers = mutableListOf<String>()
        readableDatabase.query(
            true,
            "calls",
            arrayOf("sim_number"),
            "status = ?",
            arrayOf("pending"),
            null,
            null,
            "sim_number ASC",
            null,
        ).use { cursor ->
            while (cursor.moveToNext()) numbers += cursor.getString(0)
        }
        return numbers
    }

    fun pendingCalls(simNumber: String, limit: Int = 500): List<JSONObject> {
        val calls = mutableListOf<JSONObject>()
        readableDatabase.query(
            "calls",
            arrayOf("client_id", "sim_number", "number", "type", "started_at", "duration_sec"),
            "status = ? AND sim_number = ?",
            arrayOf("pending", simNumber),
            null,
            null,
            "started_at ASC",
            limit.toString(),
        ).use { cursor ->
            while (cursor.moveToNext()) {
                calls += JSONObject()
                    .put("client_id", cursor.getString(0))
                    .put("sim_number", cursor.getString(1))
                    .put("number", cursor.getString(2) ?: "")
                    .put("type", cursor.getString(3))
                    .put("started_at", cursor.getString(4))
                    .put("duration_sec", cursor.getInt(5))
            }
        }
        return calls
    }

    fun updateCall(clientId: String, status: String, error: String?) {
        val values = ContentValues().apply {
            put("status", status)
            put("error", error)
            if (status != "pending") putNull("number")
        }
        writableDatabase.update("calls", values, "client_id = ?", arrayOf(clientId))
    }

    fun countOnDate(datePrefix: String): Int =
        readableDatabase.rawQuery(
            "SELECT COUNT(*) FROM calls WHERE started_at LIKE ?",
            arrayOf("$datePrefix%"),
        ).use { cursor -> if (cursor.moveToFirst()) cursor.getInt(0) else 0 }

    fun counts(): Map<String, Int> {
        val result = mutableMapOf("pending" to 0, "synced" to 0, "rejected" to 0)
        readableDatabase.rawQuery(
            "SELECT status, COUNT(*) FROM calls GROUP BY status",
            null,
        ).use { cursor ->
            while (cursor.moveToNext()) {
                result[cursor.getString(0)] = cursor.getInt(1)
            }
        }
        return result
    }
}

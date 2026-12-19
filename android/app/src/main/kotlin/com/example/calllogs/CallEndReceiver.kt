package com.example.calllogs

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager

/** Starts a sync shortly after a phone call ends, even if the app is closed. */
class CallEndReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        if (intent.getStringExtra(TelephonyManager.EXTRA_STATE) !=
            TelephonyManager.EXTRA_STATE_IDLE
        ) {
            return
        }
        if (ActivitySyncService.companySim(context).isBlank()) return
        ActivitySyncWorker.scheduleAfterCall(context.applicationContext)
    }
}

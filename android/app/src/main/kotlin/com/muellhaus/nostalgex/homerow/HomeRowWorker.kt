package com.muellhaus.nostalgex.homerow

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/** Keeps the home screen row current while the app is closed: reads the snapshot and writes the tiles for the time it is now. No network. */
class HomeRowWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        HomeRow.publish(applicationContext)
        return Result.success()
    }

    companion object {
        private const val PERIODIC = "nostalgex-home-row"

        /** Every 30 minutes (the programmes change on the half hour), kept if already scheduled. */
        fun schedule(context: Context) {
            runCatching {
                WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                    PERIODIC, ExistingPeriodicWorkPolicy.KEEP, PeriodicWorkRequestBuilder<HomeRowWorker>(30, TimeUnit.MINUTES).build(),
                )
            }
        }

        fun refreshNow(context: Context) {
            runCatching { WorkManager.getInstance(context).enqueue(OneTimeWorkRequestBuilder<HomeRowWorker>().build()) }
        }

        fun cancel(context: Context) {
            runCatching { WorkManager.getInstance(context).cancelUniqueWork(PERIODIC) }
        }
    }
}

/** The system's home screen asks for initial programs after an install (INITIALIZE_PROGRAMS) and tells us when a tile was removed. */
class HomeRowReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            TvContractCompat.ACTION_INITIALIZE_PROGRAMS -> HomeRowWorker.refreshNow(context)
            TvContractCompat.ACTION_PREVIEW_PROGRAM_BROWSABLE_DISABLED ->
                HomeRow.programRemoved(context, intent.getLongExtra(TvContractCompat.EXTRA_PREVIEW_PROGRAM_ID, -1L).takeIf { it > 0 } ?: return)
        }
    }
}

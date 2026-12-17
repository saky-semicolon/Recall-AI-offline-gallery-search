package com.recallai.recall_media

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.provider.MediaStore
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import dev.fluttercommunity.workmanager.BackgroundWorker
import dev.fluttercommunity.workmanager.buildTaskInputData

/**
 * Queues a background task whenever the gallery changes.
 *
 * WorkManager can watch content URIs itself, but when a change has to start the
 * process, WorkManager 2.11 reschedules all its jobs on start-up. That cancels
 * the job that was just triggered, and the change is lost. This job only
 * queues ordinary work, which survives the reschedule.
 */
class GalleryWatcher : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        // A trigger fires once. Scheduling the next one while this job runs
        // carries over changes that arrive in between.
        arm(this)
        val settings = settings(this)
        val task = settings.getString(TASK, null) ?: return false
        val request = OneTimeWorkRequestBuilder<BackgroundWorker>()
            .setInputData(buildTaskInputData(task, null, uniqueName = task))
            .setConstraints(
                Constraints.Builder()
                    .setRequiresBatteryNotLow(true)
                    .setRequiresCharging(settings.getBoolean(CHARGING, false))
                    .build(),
            )
            .build()
        WorkManager.getInstance(this)
            .enqueueUniqueWork(task, ExistingWorkPolicy.APPEND_OR_REPLACE, request)
        return false
    }

    override fun onStopJob(params: JobParameters) = false

    /** Android forgets content triggers when the phone restarts. */
    class BootReceiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_BOOT_COMPLETED) arm(context)
        }
    }

    companion object {
        /** Far above the ids WorkManager counts up from zero. */
        private const val JOB_ID = 1_900_000_000
        private const val TASK = "task"
        private const val CHARGING = "charging_only"

        private fun settings(context: Context) =
            context.getSharedPreferences("recall_gallery_watcher", Context.MODE_PRIVATE)

        fun start(context: Context, task: String, chargingOnly: Boolean) {
            settings(context).edit().putString(TASK, task).putBoolean(CHARGING, chargingOnly).apply()
            arm(context)
        }

        fun stop(context: Context) {
            settings(context).edit().clear().apply()
            context.getSystemService(JobScheduler::class.java).cancel(JOB_ID)
        }

        private fun arm(context: Context) {
            if (!settings(context).contains(TASK)) return
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, GalleryWatcher::class.java))
                .addTriggerContentUri(
                    JobInfo.TriggerContentUri(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS,
                    ),
                )
                // Wait for a burst of photos to end, but not for ever.
                .setTriggerContentUpdateDelay(5_000)
                .setTriggerContentMaxDelay(60_000)
                .build()
            context.getSystemService(JobScheduler::class.java).schedule(job)
        }
    }
}

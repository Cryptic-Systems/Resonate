package com.Aetherion.Resonate

import java.util.concurrent.CancellationException

/** Small pure policy seam so cancellation behavior can be tested without WorkManager. */
internal object BackupWorkerExecutionPolicy {
    fun throwIfStopped(isStopped: Boolean) {
        if (isStopped) {
            throw CancellationException("Weekly backup was cancelled by WorkManager.")
        }
    }
}

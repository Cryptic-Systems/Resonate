package com.Aetherion.Resonate

import java.util.concurrent.CancellationException
import org.junit.Assert.assertDoesNotThrow
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class BackupWorkerExecutionPolicyTest {
    @Test
    fun activeWorkerMayContinue() {
        assertDoesNotThrow {
            BackupWorkerExecutionPolicy.throwIfStopped(isStopped = false)
        }
    }

    @Test
    fun workerSuccessMapsToCompletedNotification() {
        assertTrue(BackupWorkerExecutionPolicy.notificationStatus("success") == "completed")
        assertTrue(BackupWorkerExecutionPolicy.notificationStatus("failed") == "failed")
    }

    @Test
    fun stoppedWorkerExitsThroughCancellationPath() {
        assertThrows(CancellationException::class.java) {
            BackupWorkerExecutionPolicy.throwIfStopped(isStopped = true)
        }
    }
}

package com.Aetherion.Resonate.export

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfflineMixExportJobStoreTest {
    @Test
    fun completedStateIsRecognizedWithoutAJobDescriptor() {
        val completed = OfflineMixExportJobStore.State(
            status = "completed",
            outputUri = "content://media/external/audio/media/42",
        )

        assertTrue(
            OfflineMixExportJobStore.completedOutput(completed) ==
                "content://media/external/audio/media/42",
        )
        assertTrue(OfflineMixExportJobStore.isTerminal(completed))
    }

    @Test
    fun incompleteOrFailedStatesAreNotReportedAsCompleted() {
        assertTrue(OfflineMixExportJobStore.completedOutput(null) == null)
        assertTrue(
            OfflineMixExportJobStore.completedOutput(
                OfflineMixExportJobStore.State("running", outputUri = "content://media/42"),
            ) == null,
        )
        assertTrue(
            OfflineMixExportJobStore.completedOutput(
                OfflineMixExportJobStore.State("completed"),
            ) == null,
        )
        assertTrue(
            OfflineMixExportJobStore.completedOutput(
                OfflineMixExportJobStore.State("failed", outputUri = "content://media/42"),
            ) == null,
        )
    }

    @Test
    fun cancellationCannotReplaceTerminalJobStates() {
        listOf("completed", "failed", "cancelled").forEach { status ->
            assertTrue(
                "$status should be terminal",
                OfflineMixExportJobStore.isTerminal(
                    OfflineMixExportJobStore.State(status),
                ),
            )
        }
        listOf(null, "queued", "running", "paused", "cancel_requested").forEach { status ->
            assertFalse(
                "$status should remain cancellable",
                OfflineMixExportJobStore.isTerminal(status?.let {
                    OfflineMixExportJobStore.State(it)
                }),
            )
        }
    }

    @Test
    fun progressCannotOverwriteAUserCancellationRequest() {
        val cancelling = OfflineMixExportJobStore.State("cancel_requested")
        assertFalse(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                cancelling,
                OfflineMixExportJobStore.State("running", renderedFrames = 500),
            ),
        )
        assertTrue(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                cancelling,
                OfflineMixExportJobStore.State("cancelled"),
            ),
        )
    }

    @Test
    fun cancellationRemainsAStopSignalAfterSchedulerFinalizesQueuedWork() {
        assertTrue(OfflineMixExportJobStore.isCancellationInProgress(
            OfflineMixExportJobStore.State("cancel_requested")))
        assertTrue(OfflineMixExportJobStore.isCancellationInProgress(
            OfflineMixExportJobStore.State("cancelled")))
        assertFalse(OfflineMixExportJobStore.isCancellationInProgress(
            OfflineMixExportJobStore.State("queued")))
        assertFalse(OfflineMixExportJobStore.isCancellationInProgress(
            OfflineMixExportJobStore.State("completed")))
    }

    @Test
    fun terminalStatesCannotBeDowngradedByLateWorkerCallbacks() {
        for (terminal in listOf("completed", "failed", "cancelled")) {
            assertFalse(
                "$terminal must not be downgraded",
                OfflineMixExportJobStore.shouldApplyStateUpdate(
                    OfflineMixExportJobStore.State(terminal),
                    OfflineMixExportJobStore.State("running"),
                ),
            )
            assertTrue(
                "$terminal may be idempotently reaffirmed",
                OfflineMixExportJobStore.shouldApplyStateUpdate(
                    OfflineMixExportJobStore.State(terminal),
                    OfflineMixExportJobStore.State(terminal),
                ),
            )
        }
    }

    @Test
    fun publicationStateCannotBeCancelledOrRewoundButCanComplete() {
        val publishing = OfflineMixExportJobStore.State("publishing", renderedFrames = 1200)
        assertFalse(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                publishing,
                OfflineMixExportJobStore.State("cancel_requested"),
            ),
        )
        assertFalse(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                publishing,
                OfflineMixExportJobStore.State("queued"),
            ),
        )
        assertTrue(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                publishing,
                publishing,
            ),
        )
        assertTrue(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                publishing,
                OfflineMixExportJobStore.State(
                    "completed",
                    renderedFrames = 1200,
                    totalFrames = 1200,
                    outputUri = "content://media/external/audio/media/42",
                ),
            ),
        )
        assertTrue(
            OfflineMixExportJobStore.shouldApplyStateUpdate(
                publishing,
                OfflineMixExportJobStore.State("failed", detail = "MediaStore write failed"),
            ),
        )
    }

    @Test
    fun cancellationArbitrationRejectsPublishingAndTerminalJobs() {
        assertTrue(
            OfflineMixExportJobStore.canRequestCancellation(
                OfflineMixExportJobStore.State("queued"),
            ),
        )
        assertTrue(
            OfflineMixExportJobStore.canRequestCancellation(
                OfflineMixExportJobStore.State("running"),
            ),
        )
        for (status in listOf(
            "publishing",
            "cancel_requested",
            "completed",
            "failed",
            "cancelled",
        )) {
            assertFalse(
                "$status must reject a new cancellation request",
                OfflineMixExportJobStore.canRequestCancellation(
                    OfflineMixExportJobStore.State(status),
                ),
            )
        }
        assertFalse(OfflineMixExportJobStore.canRequestCancellation(null))
    }

    @Test
    fun failureFinalizationAtomicallyPreservesCancellationAndCompletedOutput() {
        val cancelRequested = OfflineMixExportJobStore.failureFinalState(
            OfflineMixExportJobStore.State("cancel_requested"),
            "decoder failed",
        )
        assertTrue(cancelRequested.status == "cancelled")

        val completed = OfflineMixExportJobStore.State(
            status = "completed",
            outputUri = "content://media/external/audio/media/42",
        )
        assertTrue(
            OfflineMixExportJobStore.failureFinalState(completed, "late cleanup error") ==
                completed,
        )

        assertTrue(
            OfflineMixExportJobStore.failureFinalState(
                OfflineMixExportJobStore.State("running"),
                "decoder failed",
            ).status == "failed",
        )
        assertTrue(
            OfflineMixExportJobStore.failureFinalState(
                OfflineMixExportJobStore.State("publishing"),
                "MediaStore write failed",
            ).status == "failed",
        )
    }

    @Test
    fun activeExportStatesBlockDuplicateOutputSubmissions() {
        listOf("queued", "running", "paused", "publishing", "cancel_requested").forEach { status ->
            assertTrue("$status should reserve its output filename",
                OfflineMixExportJobStore.isActiveJobState(status))
        }
        listOf(null, "completed", "failed", "cancelled", "unknown").forEach { status ->
            assertFalse("$status should not reserve its output filename",
                OfflineMixExportJobStore.isActiveJobState(status))
        }
    }

    @Test
    fun transientIoFailuresReceiveOnlyBoundedRetries() {
        assertTrue(OfflineMixExportJobStore.shouldRetryTransientIoFailure(0))
        assertTrue(OfflineMixExportJobStore.shouldRetryTransientIoFailure(1))
        assertTrue(OfflineMixExportJobStore.shouldRetryTransientIoFailure(2))
        assertFalse(OfflineMixExportJobStore.shouldRetryTransientIoFailure(3))
        assertFalse(OfflineMixExportJobStore.shouldRetryTransientIoFailure(4))
        assertFalse(OfflineMixExportJobStore.shouldRetryTransientIoFailure(-1))
    }

    @Test
    fun acceptsCanonicalUuidAndRejectsMalformedIdentifiers() {
        assertTrue(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-a716-446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-a716-44665544000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-z716-446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400e29b41d4a716446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("../550e8400-e29b-41d4-a716-446655440000"))
    }
    @Test
    fun historyMetadataSurvivesTerminalStateAndDescriptorRemoval() {
        val queued = OfflineMixExportJobStore.State(
            status = "queued",
            displayName = "Resonate Mix.mp3",
            createdAtEpochMs = 1234L,
        )
        val completed = OfflineMixExportJobStore.withHistoryMetadata(
            state = OfflineMixExportJobStore.State(
                status = "completed",
                outputUri = "content://media/external/audio/media/42",
            ),
            previous = queued,
            descriptorName = null,
            nowEpochMs = 9999L,
        )
        assertTrue(completed.displayName == "Resonate Mix.mp3")
        assertTrue(completed.createdAtEpochMs == 1234L)
        assertTrue(completed.status == "completed")
        assertTrue(completed.outputUri == "content://media/external/audio/media/42")
    }

    @Test
    fun initialHistoryMetadataIsCapturedFromDescriptor() {
        val queued = OfflineMixExportJobStore.withHistoryMetadata(
            state = OfflineMixExportJobStore.State("queued"),
            previous = null,
            descriptorName = "Night Drive.mp3",
            nowEpochMs = 5678L,
        )
        assertTrue(queued.displayName == "Night Drive.mp3")
        assertTrue(queued.createdAtEpochMs == 5678L)
    }

}

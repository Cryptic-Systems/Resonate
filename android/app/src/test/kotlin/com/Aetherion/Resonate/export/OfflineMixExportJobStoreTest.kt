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
    fun acceptsCanonicalUuidAndRejectsMalformedIdentifiers() {
        assertTrue(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-a716-446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-a716-44665544000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400-e29b-41d4-z716-446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("550e8400e29b41d4a716446655440000"))
        assertFalse(OfflineMixExportJobStore.isValidId("../550e8400-e29b-41d4-a716-446655440000"))
    }
}

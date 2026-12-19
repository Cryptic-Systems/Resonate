package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TaskNotificationPolicyTest {
    @Test
    fun taskNotificationIdIsStableAndPositive() {
        val first = TaskNotificationPublisher.notificationId("library_scan")
        val second = TaskNotificationPublisher.notificationId("library_scan")
        assertTrue(first >= 0)
        assertTrue(first == second)
    }

    @Test
    fun distinctTaskIdsUsuallyRemainDistinct() {
        val library = TaskNotificationPublisher.notificationId("library_scan")
        val analysis = TaskNotificationPublisher.notificationId("dj_analysis")
        assertFalse(library == analysis)
    }
}

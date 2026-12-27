package com.aikeyboard.android

import org.junit.Assert.*
import org.junit.Test

class PermissionSetupTest {
    @Test fun requiredStepsMustAllBeKnownAndDone() {
        assertFalse(PermissionSetup.allDone())
        assertFalse(PermissionSetup.allDone(PermissionStep.DONE, PermissionStep.UNKNOWN))
        assertFalse(PermissionSetup.allDone(PermissionStep.DONE, PermissionStep.PENDING))
        assertTrue(PermissionSetup.allDone(PermissionStep.DONE, PermissionStep.DONE))
        assertEquals(PermissionStep.PENDING, PermissionSetup.fromBoolean(false))
    }

    @Test fun settingsActionsTargetThePermissionScreens() {
        assertEquals("android.settings.INPUT_METHOD_SETTINGS", PermissionSetup.INPUT_SETTINGS)
        assertEquals("android.settings.ACCESSIBILITY_SETTINGS", PermissionSetup.ACCESSIBILITY_SETTINGS)
        assertEquals("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS", PermissionSetup.NOTIFICATION_LISTENER_SETTINGS)
    }
}

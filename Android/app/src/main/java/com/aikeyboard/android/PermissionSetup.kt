package com.aikeyboard.android

enum class PermissionStep { PENDING, DONE, UNKNOWN }

object PermissionSetup {
    const val INPUT_SETTINGS = "android.settings.INPUT_METHOD_SETTINGS"
    const val ACCESSIBILITY_SETTINGS = "android.settings.ACCESSIBILITY_SETTINGS"
    const val NOTIFICATION_LISTENER_SETTINGS = "android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS"

    fun allDone(vararg required: PermissionStep): Boolean =
        required.isNotEmpty() && required.all { it == PermissionStep.DONE }

    fun fromBoolean(value: Boolean): PermissionStep =
        if (value) PermissionStep.DONE else PermissionStep.PENDING
}

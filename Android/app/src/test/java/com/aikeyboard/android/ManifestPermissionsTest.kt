package com.aikeyboard.android

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Guards the audited Android permission set (2026-12-21): exactly one
 * uses-permission, INTERNET, for the optional Cloud AI replies.
 * Adding RECORD_AUDIO / READ_CONTACTS / POST_NOTIFICATIONS / VIBRATE
 * (or anything else) must fail here until the feature, runtime flow,
 * Play declaration, and docs/PRIVACY.md + README are updated together.
 * Accessibility and notification-listener are user-enabled bound
 * services, not uses-permissions, and are not covered by this list.
 */
class ManifestPermissionsTest {

    private fun manifestText(): String {
        val candidates = listOf(
            "src/main/AndroidManifest.xml",
            "app/src/main/AndroidManifest.xml",
            "Android/app/src/main/AndroidManifest.xml",
            "../app/src/main/AndroidManifest.xml"
        )
        var dir: File? = File(".").absoluteFile
        repeat(6) {
            val base = dir ?: return@repeat
            for (rel in candidates) {
                val f = File(base, rel)
                if (f.isFile) return f.readText()
            }
            dir = base.parentFile
        }
        fail("AndroidManifest.xml not found from " + File(".").absolutePath)
        return ""
    }

    @Test
    fun onlyInternetUsesPermissionIsDeclared() {
        val withoutComments = manifestText().replace(Regex("<!--.*?-->", RegexOption.DOT_MATCHES_ALL), "")
        val declared = Regex("""<uses-permission[^>]*android:name\s*=\s*"([^"]+)"""")
            .findAll(withoutComments)
            .map { it.groupValues[1] }
            .toList()
        assertEquals(listOf("android.permission.INTERNET"), declared)
    }

    @Test
    fun backupStaysDisabledAndSearchTestActivityStaysExported() {
        val text = manifestText()
        assertTrue(text.contains("android:allowBackup=\"false\""))
        val searchTest = Regex("""<activity[^>]*android:name="com\.aikeyboard\.android\.SearchTestActivity"[^>]*>""")
            .find(text)?.value ?: ""
        assertTrue("SearchTestActivity must stay exported=true: $searchTest",
            searchTest.contains("android:exported=\"true\""))
    }
}

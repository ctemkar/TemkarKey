package com.aikeyboard.android
import org.junit.Assert.*
import org.junit.Test
class SentenceCapitalizationTest {
    @Test fun emptyFieldCapitalizes() { assertEquals("Why", SentenceCapitalization.transformed("why", "")) }
    @Test fun unreadableContextCapitalizes() { assertTrue(SentenceCapitalization.shouldCapitalize(null, fallbackContext = "")) }
    @Test fun afterPunctuationAndNewline() {
        assertTrue(SentenceCapitalization.shouldCapitalize("Done. "))
        assertTrue(SentenceCapitalization.shouldCapitalize("Ready? "))
        assertTrue(SentenceCapitalization.shouldCapitalize("hello\n"))
    }
    @Test fun abbreviationsUrlsEmailsSecureSuppressed() {
        assertFalse(SentenceCapitalization.shouldCapitalize("Dr. "))
        assertFalse(SentenceCapitalization.shouldCapitalize("e.g. "))
        assertEquals("example.com", SentenceCapitalization.transformed("example.com", ""))
        assertEquals("a@example.com", SentenceCapitalization.transformed("a@example.com", ""))
        assertFalse(SentenceCapitalization.shouldCapitalize("", isSecure = true))
        assertFalse(SentenceCapitalization.shouldCapitalize("", userSuppressed = true))
    }
    @Test fun standaloneI() { assertEquals("I", SentenceCapitalization.transformed("i", "and ")) }
}

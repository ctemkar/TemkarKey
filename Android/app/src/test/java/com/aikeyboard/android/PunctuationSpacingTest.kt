package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PunctuationSpacingTest {
    @Test
    fun suggestionSpaceMovesOnlyForPunctuation() {
        for (mark in listOf("?", ".", ",", "!", ";", ":", "%", ")", "]")) {
            val before = "word "
            val replacement = PunctuationSpacing.replacement(mark, true, before, "")
            val expected = "word" + mark + if (mark in listOf("?", ".", "!")) " " else ""
            assertEquals(expected, before.dropLast(1) + replacement)
            assertNull(PunctuationSpacing.replacement(mark, false, before, ""))
        }
        assertNull(PunctuationSpacing.replacement("x", true, "word ", ""))
        assertNull(PunctuationSpacing.replacement("?", true, "word", ""))
        assertEquals("?", PunctuationSpacing.replacement("?", true, "word ", " next"))
        assertEquals("?", PunctuationSpacing.replacement("?", true, "word ", ")"))
    }
}

package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhraseListOrderingTest {
    @Test
    fun expandedListKeepsWholeRowIncludingRepliesBeforeFurtherSentences() {
        val sentences = (1..7).map { "Hello phrase $it" }
        val typed = "Hello "
        val row = PhraseRow.entries(sentences.take(5), listOf("Synthetic reply"), typed)
        val expanded = PhraseRow.expandedEntries(row, sentences, typed)

        assertEquals(row, expanded.take(row.size))
        assertEquals(sentences.drop(5), expanded.drop(row.size).map { it.full })
        assertTrue(expanded[5].isReply)
        assertFalse(expanded[6].isReply)
        assertEquals("phrase 6", expanded[6].display)
        val selected = expanded[6]
        val insertion = PhraseRow.insertion(selected.full, typed)
        assertEquals(selected.full, typed.dropLast(insertion.deleteBefore) + selected.full)
    }

    @Test
    fun replyTextMatchingAnExtraSentenceKeepsBothSelectionTypes() {
        val row = PhraseRow.entries(listOf("First phrase"), listOf("Same phrase"), "")
        val expanded = PhraseRow.expandedEntries(row, listOf("First phrase", "Same phrase"), "")

        assertEquals(row, expanded.take(row.size))
        assertEquals(listOf("First phrase", "Same phrase", "Same phrase"), expanded.map { it.full })
        assertTrue(expanded[1].isReply)
        assertFalse(expanded[2].isReply)
    }
}

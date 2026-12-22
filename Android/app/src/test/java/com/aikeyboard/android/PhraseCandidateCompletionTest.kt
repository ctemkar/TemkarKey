package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhraseCandidateCompletionTest {
    @Test
    fun stripsAlreadyTypedWordsAndKeepsTheCompletion() {
        val context = "Oh\nYou "
        val candidates = listOf("You slept a lot", "slept a lot", "a lot", "should have waited till")
            .mapNotNull { PhraseCandidateCompletion.stripTypedWords(it, context) }
        val deduped = PhraseCandidateCompletion.dedupe(candidates, 4)

        assertTrue(deduped.contains("slept a lot"))
        assertFalse(deduped.contains("You slept a lot"))
        assertTrue(deduped.contains("should have waited till"))
        assertEquals(listOf("slept a lot", "should have waited till"), deduped)
    }

    @Test
    fun dedupesContainedPhrasesWithoutDroppingDistinctCandidates() {
        assertEquals(
            listOf("slept a lot", "should have waited till"),
            PhraseCandidateCompletion.dedupe(
                listOf("slept a lot", "a lot", "should have waited till"),
                4
            )
        )
    }

    @Test
    fun keepsStatusWhenLaterPhraseSupersedesAnEarlierOne() {
        assertEquals(
            listOf("ⓘ Status", "slept a lot"),
            PhraseCandidateCompletion.dedupe(listOf("ⓘ Status", "a lot", "slept a lot"), 4)
        )
    }

    @Test
    fun doesNotStripWordsFromAnEarlierLine() {
        assertEquals(
            "Oh you slept",
            PhraseCandidateCompletion.stripTypedWords("Oh you slept", "Oh\nYou ")
        )
        assertEquals(
            "slept a lot",
            PhraseCandidateCompletion.stripTypedWords("You slept a lot", "Oh\nYou ")
        )
    }
}

package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PhraseRowTest {
    private fun sentence(text: String, count: Int, time: Double) =
        PhraseRow.PersonalSentence(text, count, time)

    @Test
    fun personalFrequencyBeforeRecencyWithCommonFillAndExactDeduplication() {
        val personal = listOf(
            sentence("I will send it tomorrow", 20, 200.0),
            sentence("Good morning sweetheart", 50, 1.0),
            sentence("I am waiting for people to pay me", 10, 300.0),
            sentence("A newer tie", 10, 400.0),
            sentence("GOOD MORNING SWEETHEART", 1, 900.0)
        )
        val common = listOf("good morning sweetheart!", "Please wait a little", "I understand")
        assertEquals(
            listOf("Good morning sweetheart", "I will send it tomorrow", "A newer tie",
                "I am waiting for people to pay me", "Please wait a little"),
            PhraseRow.candidates(personal, common, secure = false)
        )
    }

    @Test
    fun emptyAndSecureRowsUseCommonSentences() {
        val common = listOf("One sentence", "Two sentences", "Three sentences", "Four sentences",
            "Five sentences", "Six sentences")
        assertEquals(common.take(5), PhraseRow.candidates(emptyList(), common, false))
        assertEquals(common.take(5), PhraseRow.candidates(listOf(sentence("Private sentence", 99, 1.0)), common, true))
        assertEquals(listOf("Thank, you very much!", "Another sentence"),
            PhraseRow.candidates(listOf(sentence("Thank, you very much!", 2, 1.0)),
                listOf("thank you very much", "Another sentence"), false))
    }

    @Test
    fun insertionReplacesOnlyMatchingSentencePrefix() {
        val full = "I am waiting for people to pay me"
        assertEquals(PhraseRow.Insertion(7, false, false), PhraseRow.insertion(full, "I am wa"))
        assertEquals(PhraseRow.Insertion(5, false, false), PhraseRow.insertion(full, "I am "))
        assertEquals(PhraseRow.Insertion(0, true, false), PhraseRow.insertion(full, "unrelated"))
        assertEquals(PhraseRow.Insertion(0, false, false), PhraseRow.insertion(full, "unrelated "))
        assertTrue(PhraseRow.insertion(full, full.lowercase()).alreadyPresent)
        assertFalse(PhraseRow.insertion(full, "I am waiting for people to pay me more").alreadyPresent)
    }

    /** 1.67 IME panel harness (substitute stated plainly): CI runs JVM unit tests only,
     * no emulator/device, so InputMethodService cannot run here. This drives the exact
     * PhraseRow.promptCandidates logic AIKeyboardService calls per update, simulating
     * keystrokes and asserting the rendered row entries change. Not device-tested. */
    @Test
    fun panelHarnessKeystrokeSequencesChangePhraseRow() {
        val common = listOf("Good morning", "Please wait", "I understand", "Thank you very much", "Thank you for your help", "Thanks a lot", "See you tomorrow")
        fun row(sentence: String, prefix: String) = PhraseRow.promptCandidates(emptyList(), common, false, sentence, prefix)
        val empty = row("", "")
        assertEquals(5, empty.size)
        var previous = empty
        for (typed in listOf("T", "Th", "Tha", "Than", "Thank")) {
            val r = row(typed, typed)
            assertTrue("typing $typed: $r", r.isNotEmpty() && r.all { it.startsWith(typed, true) })
            previous = r
        }
        assertTrue(previous != empty)
        val mid = row("Hi Thank", "Thank")
        assertTrue(mid.isNotEmpty() && mid.all { it.contains("thank", true) })
        val back = row("Than", "Than")
        assertTrue(back.all { it.startsWith("Than", true) })
        assertEquals(empty, row("", ""))
    }

    @Test
    fun sevenSentencesStayRankedBeforeLocalAndLateRepliesInEveryContext() {
        val personal = listOf(
            sentence("First sentence", 50, 1.0),
            sentence("Second sentence", 20, 2.0),
            sentence("Third older sentence", 10, 3.0),
            sentence("Third newer sentence", 10, 4.0),
            sentence("Fifth sentence", 8, 5.0),
            sentence("Sixth sentence", 7, 6.0),
            sentence("Seventh sentence", 6, 7.0)
        )
        val expected = listOf("First sentence", "Second sentence", "Third newer sentence",
            "Third older sentence", "Fifth sentence")
        for (context in listOf("", "unrelated typed context", "Third newer ", "people is ")) {
            val ranked = PhraseRow.candidates(personal, listOf("Common sentence"), false)
            for (replies in listOf(emptyList(), listOf("Local reply"), listOf("Cloud reply", "Another reply"))) {
                val row = PhraseRow.entries(ranked, replies, context)
                assertEquals(expected, row.take(5).map { it.full })
                assertEquals(replies, row.drop(5).map { it.full })
                assertTrue(row.take(5).none { it.isReply })
                assertTrue(row.drop(5).all { it.isReply && it.display == it.full })
            }
        }
    }

    @Test
    fun displayShowsOnlyCompletionButInsertionKeepsWholeLongSentence() {
        val full = "I am waiting for people to pay me tomorrow morning"
        val typed = "I am wa"
        val entry = PhraseRow.entries(listOf(full), listOf("A reply"), typed).first()
        assertEquals("iting for people to pay me tomorrow morning", entry.display)
        assertEquals(full, entry.full)
        val insertion = PhraseRow.insertion(entry.full, typed)
        assertEquals(full, typed.dropLast(insertion.deleteBefore) + entry.full)
        assertEquals(full, PhraseRow.entries(listOf(full), emptyList(), "Unrelated").first().display)
    }

    @Test
    fun expandedPromptsIncludeAllRankedMatchesWithoutChangingTheRow() {
        val personal = listOf(sentence("Alpha personal", 3, 1.0), sentence("Alpha newer", 3, 2.0))
        val common = (1..60).map { "Alpha common $it" } + "ALPHA PERSONAL!"
        val row = PhraseRow.promptCandidates(personal, common, false, "Alpha", "Alpha")
        val all = PhraseRow.promptCandidates(personal, common, false, "Alpha", "Alpha", Int.MAX_VALUE)
        assertEquals(listOf("Alpha newer", "Alpha personal"), all.take(2))
        assertEquals(row, all.take(row.size))
        assertEquals(62, all.size)
        assertEquals("Alpha common 60", all.last())
        assertEquals(all.take(8), PhraseRow.promptCandidates(personal, common, false, "Alpha", "Alpha", 8))
        assertTrue(PhraseRow.promptCandidates(personal, common, false, "", "", 0).isEmpty())
        assertEquals(common.take(60), PhraseRow.promptCandidates(personal, common, true, "", "", Int.MAX_VALUE))
    }

    @Test
    fun expandedMidSentenceKeepsRowPrefixAndInsertsThroughPhrasePath() {
        val common = (1..50).map { "Alpha continuation $it" } + listOf("Hello Alpha exact", "Alpha continuation 51")
        val typed = "Hello Alpha"
        val row = PhraseRow.promptCandidates(emptyList(), common, false, typed, "Alpha")
        val all = PhraseRow.promptCandidates(emptyList(), common, false, typed, "Alpha", Int.MAX_VALUE)
        assertEquals(row, all.take(row.size))
        assertEquals(52, all.size)
        assertTrue(all.contains("Hello Alpha exact"))
        val entries = PhraseRow.entries(all, listOf("Synthetic reply"), typed)
        val selected = entries.first { it.full == "Hello Alpha exact" }
        assertEquals("exact", selected.display)
        val insertion = PhraseRow.insertion(selected.full, typed)
        assertEquals(selected.full, typed.dropLast(insertion.deleteBefore) + selected.full)
        assertTrue(entries.last().isReply)
        assertEquals("Synthetic reply", entries.last().full)
    }
}

package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ContextCompletionTest {
    @Test fun greetingsByLocalHourAndContext() {
        for ((hour, greeting) in listOf(0 to "Good morning", 11 to "Good morning", 12 to "Good afternoon",
            16 to "Good afternoon", 17 to "Good evening", 23 to "Good evening")) {
            assertEquals(listOf(greeting, "Hello", "Hi", "How are you?", "Hey"), greetingStarters(hour, false, false))
        }
        assertTrue(greetingStarters(9, true, false).isEmpty())
        assertTrue(greetingStarters(9, false, true).isEmpty())
    }
    @Test fun tellMeDoneSingleLetter() {
        assertEquals("done", contextWordMatches("d", "Tell me done", 4).first())
    }
    @Test fun recentImperativeBeatsOlderContext() {
        val ctx = "We discussed deadlines and delivery dates earlier today. Tell me done"
        assertEquals("done", contextWordMatches("d", ctx, 4).first())
    }
    @Test fun quotedCopyLineBoosts() {
        val ctx = "Please reply \"thanks for the update\" when ready"
        assertEquals("thanks", contextWordMatches("t", ctx, 4).first())
    }
    @Test fun questionAndNameBoost() {
        val ctx = "Did Kai confirm the venue? Ask Priya about parking"
        assertEquals("priya", contextWordMatches("p", ctx, 4).first())
    }
    @Test fun contextDonePinnedFirst() {
        val ctx = "install v1.50, type D, tell me done"
        assertEquals("Done", pinContextPick(listOf("Do", "did", "done"), "D", ctx, true).first())
        assertEquals("done", pinContextPick(listOf("do", "did"), "d", ctx, false).first())
    }
    @Test fun nextWordSalientContext() {
        assertTrue(contextWordMatches("", "Tell me done", 4).contains("done"))
    }
}

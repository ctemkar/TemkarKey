package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ContextCompletionTest {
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
    @Test fun nextWordSalientContext() {
        assertTrue(contextWordMatches("", "Tell me done", 4).contains("done"))
    }
}

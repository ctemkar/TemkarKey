package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors the Swift acceptance cases in Tests/phrase_row.swift. */
class AcceptanceLearningTest {
    @Test fun boostIsCappedAndLogScaled() {
        assertEquals(30.0, AcceptanceLearning.boostValue(10000, true), 0.0001)
        assertTrue(AcceptanceLearning.boostValue(1, true) < 30.0)
        assertTrue(AcceptanceLearning.boostValue(1, true) > 0.0)
        assertEquals(0.0, AcceptanceLearning.boostValue(0, true), 0.0001)
    }
    @Test fun suffixContextCountsHalf() {
        assertEquals(
            AcceptanceLearning.boostValue(3, true) / 2.0,
            AcceptanceLearning.boostValue(3, false), 0.0001)
    }
    @Test fun contextKeyIsLastThreeTokensLowercased() {
        assertEquals("see you tomorrow", AcceptanceLearning.contextKey("I will see YOU tomorrow!"))
        assertEquals("hello", AcceptanceLearning.contextKey("Hello"))
        assertEquals("", AcceptanceLearning.contextKey("  "))
    }
    @Test fun threeWayClassification() {
        assertEquals(AcceptanceLearning.Signal.ACCEPTANCE_ONLY,
            AcceptanceLearning.classify("see you tomorrow"))
        assertEquals(AcceptanceLearning.Signal.AUTHORED,
            AcceptanceLearning.classify("tomorrow"))
    }
    @Test fun countCap() {
        assertEquals(20, AcceptanceLearning.nextCount(20))
        assertEquals(2, AcceptanceLearning.nextCount(1))
    }
    @Test fun stableRanking() {
        val input = listOf("a phrase", "b phrase", "c phrase", "d phrase")
        // No boost: order unchanged (stable).
        assertEquals(input, AcceptanceLearning.stableRank(input) { 0.0 })
        // Max boost lifts last at most three places, ties keep order.
        assertEquals(listOf("d phrase", "a phrase", "b phrase", "c phrase"),
            AcceptanceLearning.stableRank(input) { if (it == "d phrase") 30.0 else 0.0 })
        assertEquals(listOf("a phrase", "c phrase", "b phrase"),
            AcceptanceLearning.stableRank(listOf("a phrase", "b phrase", "c phrase")) {
                if (it == "c phrase") 15.0 else 0.0 })
    }
}

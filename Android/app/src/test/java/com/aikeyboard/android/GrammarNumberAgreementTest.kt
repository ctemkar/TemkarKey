package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GrammarNumberAgreementTest {
    @Test
    fun singularAndPluralDeterminersInflectKnownCountNouns() {
        assertEquals(listOf("day", "choice"), GrammarNumberAgreement.correctCandidates(listOf("days", "choices"), "a ", ""))
        assertEquals(listOf("idea"), GrammarNumberAgreement.correctCandidates(listOf("ideas"), "an ", ""))
        assertEquals(listOf("days", "choices"), GrammarNumberAgreement.correctCandidates(listOf("day", "choice"), "these ", ""))
        assertEquals(listOf("tries"), GrammarNumberAgreement.correctCandidates(listOf("tries"), "these ", ""))
        assertEquals(listOf("day"), GrammarNumberAgreement.correctCandidates(listOf("days"), "one ", ""))
        assertEquals(listOf("choices"), GrammarNumberAgreement.correctCandidates(listOf("choice"), "several ", ""))
        assertEquals(listOf("day"), GrammarNumberAgreement.correctCandidates(listOf("days"), "every ", ""))
        assertEquals(listOf("choices"), GrammarNumberAgreement.correctCandidates(listOf("choice"), "2 ", ""))
        assertEquals(listOf("days"), GrammarNumberAgreement.correctCandidates(listOf("days"), "one days", "days"))
        assertEquals(listOf("days"), GrammarNumberAgreement.correctCandidates(listOf("day"), "21 ", ""))
        assertEquals(listOf("days"), GrammarNumberAgreement.correctCandidates(listOf("day"), "twenty ", ""))
        assertEquals(listOf("days"), GrammarNumberAgreement.correctCandidates(listOf("day"), "twenty one ", ""))
        assertEquals(listOf("days"), GrammarNumberAgreement.correctCandidates(listOf("day"), "twenty-one ", ""))
    }

    @Test
    fun subjectControlsCommonAuxiliariesAndRegularThirdPersonVerbs() {
        assertEquals(
            listOf("is", "has", "does", "goes"),
            GrammarNumberAgreement.correctCandidates(listOf("are", "have", "do", "go"), "he ", "")
        )
        assertEquals(
            listOf("are", "have", "do", "go"),
            GrammarNumberAgreement.correctCandidates(listOf("is", "has", "does", "goes"), "they ", "")
        )
        assertEquals("does", GrammarNumberAgreement.correctWord("do", "she"))
        assertEquals("goes", GrammarNumberAgreement.correctWord("go", "the dog"))
        assertEquals(listOf("go"), GrammarNumberAgreement.correctCandidates(listOf("go"), "does he ", ""))
    }

    @Test
    fun autocorrectInflectionIsConservativeAndDoesNotRewriteAdjectivesOrModals() {
        assertEquals("day", GrammarNumberAgreement.correctWord("days", "a"))
        assertEquals("goes", GrammarNumberAgreement.correctWord("go", "he"))
        assertEquals("day", GrammarNumberAgreement.correctionIfAllowed("days", "one", false))
        assertEquals(null, GrammarNumberAgreement.correctionIfAllowed("days", "one", true))
        assertEquals("happy", GrammarNumberAgreement.correctWord("happy", "these"))
        assertEquals(listOf("go"), GrammarNumberAgreement.correctCandidates(listOf("go"), "he can ", ""))
    }

    @Test
    fun dictionaryEvidenceSupportsNounsOutsideTheSeedVocabulary() {
        val knownWords = setOf("widget", "widgets", "gadget", "gadgets", "good", "goods")
        val known = knownWords::contains
        assertEquals(listOf("widget"), GrammarNumberAgreement.correctCandidates(listOf("widgets"), "a ", "", known))
        assertEquals(listOf("gadgets"), GrammarNumberAgreement.correctCandidates(listOf("gadget"), "21 ", "", known))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "many widgets", known))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "one widgets", known))
        assertEquals(listOf("good"), GrammarNumberAgreement.correctCandidates(listOf("good"), "these ", "", known))
    }

    @Test
    fun removesOnlyTheActualTrailingPrefixForPhraseJunctions() {
        assertEquals("You are", GrammarNumberAgreement.stripTrailingPrefix("You are difi", "difi"))
        assertEquals("everyday", GrammarNumberAgreement.stripTrailingPrefix("everyday", "day"))
    }

    @Test
    fun phraseValidationRejectsOnlyRecognizedAgreementErrors() {
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "one day"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "one days"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "1 day"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "2 day"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "twenty-one day"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "one hundred ideas"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "one hundred idea"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "these choices"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "these choice"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "every 5 minutes"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("he ", "goes home"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("he ", "go home"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("he ", "can go home"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "can he go?"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "does she go?"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "can the dog go?"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "does the dog go?"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("they ", "is ready"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("these ", "are ready"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "this is ready"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("", "this are ready"))
        assertFalse(GrammarNumberAgreement.isValidPhrase("the dog ", "go home"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("the dogs ", "go home"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "these happy people"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "these good ideas"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "these tries"))
    }
}

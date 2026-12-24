package com.aikeyboard.android

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TypoCorrectorTest {
    private val corrector: TypoCorrector by lazy {
        val candidates = listOf("src/main/assets/en_words_freq.txt", "app/src/main/assets/en_words_freq.txt")
        val file = candidates.map { File(it) }.first { it.exists() }
        TypoCorrector(file.readLines())
    }

    private fun autoFix(word: String): String? {
        if (corrector.contains(word)) return null
        val best = corrector.bestCorrection(word) ?: return null
        return if (best.confident) best.word else null
    }

    @Test
    fun correctsTyposThatAreNotInTheOverrideMap() {
        val typos = mapOf(
            "acheive" to "achieve", "calender" to "calendar", "wierd" to "weird", "neccessary" to "necessary",
            "goverment" to "government", "enviroment" to "environment", "tounge" to "tongue", "truely" to "truly",
            "finaly" to "finally", "adn" to "and", "waht" to "what", "jsut" to "just", "knwo" to "know",
            "becasue" to "because", "thier" to "their"
        )
        val wrong = typos.filter { (typo, want) -> autoFix(typo) != want }.map { it.key + "->" + autoFix(it.key) }
        assertTrue("wrong corrections: " + wrong, wrong.isEmpty())
    }

    @Test
    fun leavesRealWordsAlone() {
        for (w in listOf("the", "hello", "keyboard", "tested", "colour", "realise", "emails", "quiet", "quite", "desert", "then", "than", "trial")) {
            assertTrue("$w should be a dictionary word", corrector.contains(w))
        }
        assertEquals(null, autoFix("hello"))
    }

    @Test
    fun commonWordsAndRareCompletions() {
        assertTrue(corrector.isCommonWord("quite"))
        assertTrue(corrector.isCommonWord("quiet"))
        assertFalse(corrector.isCommonWord("danny"))
        // "adn" can only grow into rare words, so the slip of "and" may be fixed while typing
        val rank = corrector.bestCompletionRank("adn")
        assertTrue("adn completion rank " + rank, rank == null || rank > 20000)
        assertTrue((corrector.bestCompletionRank("hel") ?: Int.MAX_VALUE) < 20000)
    }

    @Test
    fun contextualNextWordsAfterThereIn() {
        assertEquals("five", PersonalHistoryStore.contextualNextWords("I'll be there in ").firstOrNull())
        assertEquals("I", PersonalHistoryStore.contextualNextWords("because ").firstOrNull())
    }

    @Test
    fun neverCorrectsToNames() {
        // "danang" must not become the name "Danny"
        assertFalse(autoFix("danang") == "danny")
    }

    @Test
    fun partialWordsThatCanStillGrowAreLeftAlone() {
        for (p in listOf("hel", "thr", "beau", "comf", "importa", "definit")) {
            assertTrue(p, corrector.isPrefixOfLongerWord(p))
        }
    }

    @Test
    fun typoAwarePrefixCompletionUsesTheWholePrefix() {
        val matches = corrector.prefixTypoCompletions("difi", 8)
        assertTrue(matches.take(5).any { it == "difficult" })
        assertTrue(matches.take(5).any { it == "different" })
        assertFalse("during should not match difi: $matches", "during" in matches)
        assertFalse("did should not match difi: $matches", "did" in matches)
        assertFalse("die should not match difi: $matches", "die" in matches)
    }

    @Test
    fun extraLetterTyposAreCorrected() {
        // v1.27 (parity with Swift v1.24/v1.26/v1.27): extra-letter typos including "carefull" (removed bogus entry)
        val extra = mapOf(
            "untill" to "until",
            "usefull" to "useful",
            "carefull" to "careful",
            "allways" to "always",
            "allready" to "already",
            "beautifull" to "beautiful",
            "wonderfull" to "wonderful"
        )
        val wrong = extra.filter { (typo, want) -> autoFix(typo) != want }.map { it.key + "->" + autoFix(it.key) }
        assertTrue("wrong extra-letter corrections: " + wrong, wrong.isEmpty())
    }
}

class LearnedCorruptionTest {
    private val corrector: TypoCorrector by lazy {
        val candidates = listOf("src/main/assets/en_words_freq.txt", "app/src/main/assets/en_words_freq.txt")
        val file = candidates.map { File(it) }.first { it.exists() }
        TypoCorrector(file.readLines())
    }

    @Test
    fun flagsLearnedCorruptionOfDictionaryWord() {
        assertTrue(corrector.isCorruptionOfDictionaryWord("iterebary"))
    }

    @Test
    fun keepsRealWordsInflectionsAndCompounds() {
        for (w in listOf("itinerary", "backspace", "marketer", "emulator", "keyboard", "separate", "completions", "headings")) {
            assertFalse(w, corrector.isCorruptionOfDictionaryWord(w))
        }
    }
}

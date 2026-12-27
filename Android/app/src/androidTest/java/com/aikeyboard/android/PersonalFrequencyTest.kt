package com.aikeyboard.android

import android.content.Context
import android.content.ContextWrapper
import android.content.res.AssetManager
import android.test.InstrumentationTestCase

class PersonalFrequencyTest : InstrumentationTestCase() {
    fun testFrequentDoneAndContextPin() {
        val testContext = instrumentation.context
        val targetAssets = instrumentation.targetContext.assets
        val isolated = object : ContextWrapper(testContext) {
            override fun getApplicationContext(): Context = this
            override fun getAssets(): AssetManager = targetAssets
        }
        testContext.deleteDatabase("history.db")
        val legacySentence = "A legacy sentence with more than six complete words"
        val legacyShort = "A short personal sentence"
        val legacyFragment = "A legacy sentence with more than"
        val usedStarter = "On my way there soon."
        testContext.openOrCreateDatabase("history.db", Context.MODE_PRIVATE, null).use { db ->
            db.execSQL("CREATE TABLE ngrams (prev_word TEXT NOT NULL, word TEXT NOT NULL, count INTEGER NOT NULL, last_used REAL NOT NULL, PRIMARY KEY (prev_word, word))")
            db.execSQL("CREATE TABLE style_sentences (id INTEGER PRIMARY KEY AUTOINCREMENT, sentence TEXT NOT NULL UNIQUE, count INTEGER NOT NULL, last_used REAL NOT NULL)")
            db.execSQL("INSERT INTO style_sentences (sentence, count, last_used) VALUES (?, 2, 1)", arrayOf(legacySentence))
            db.execSQL("INSERT INTO style_sentences (sentence, count, last_used) VALUES (?, 2, 1)", arrayOf(legacyFragment))
            db.execSQL("INSERT INTO style_sentences (sentence, count, last_used) VALUES (?, 6, 1)", arrayOf(legacyShort))
            db.execSQL("INSERT INTO style_sentences (sentence, count, last_used) VALUES (?, 3, 2)", arrayOf(usedStarter))
            db.version = 1
        }
        val store = PersonalHistoryStore.getInstance(isolated)
        try {
            assertEquals(
                listOf(legacyShort, usedStarter, legacySentence, legacyFragment, "I will send it tomorrow"),
                store.phraseRowSentences()
            )
            listOf(legacyShort, usedStarter, legacySentence, legacyFragment).forEach(store::removeSentence)
            repeat(10) { store.recordWord("done") }
            val short = store.guessWords("d", "", true, listOf("do", "did", "day", "donna"), 6)
            assertTrue(short.take(3).any { it.equals("done", true) })
            val exact = store.prefixMatches("done", "", 6, contextBefore = "")
            assertEquals("done", exact.first().lowercase())
            val pinned = pinContextPick(listOf("Do", "did", "done"), "D", "install it, type D, tell me done", true)
            assertEquals("Done", pinned.first())
            repeat(50) { store.recordSentence("Good morning sweetheart", learnTokens = false) }
            repeat(20) { store.recordSentence("I will send it tomorrow", learnTokens = false) }
            repeat(10) { store.recordSentence("I am waiting for people to pay me", learnTokens = false) }
            val longSentence = (1..45).joinToString(" ") { "word$it" }
            repeat(11) { store.recordSentence(longSentence, learnTokens = false) }
            repeat(9) { store.recordSentence("A fourth personal sentence", learnTokens = false) }
            repeat(8) { store.recordSentence("A fifth personal sentence", learnTokens = false) }
            repeat(7) { store.recordSentence("A sixth personal sentence", learnTokens = false) }
            assertEquals(
                listOf("Good morning sweetheart", "I will send it tomorrow", longSentence,
                    "I am waiting for people to pay me", "A fourth personal sentence"),
                store.phraseRowSentences()
            )
            store.readableDatabase.rawQuery("SELECT sentence, count FROM style_sentences WHERE sentence LIKE 'word%'", null).use { c ->
                assertEquals(1, c.count)
                assertTrue(c.moveToFirst())
                assertEquals(longSentence, c.getString(0))
                assertEquals(11, c.getInt(1))
            }
            store.removeSentence(longSentence)
            assertFalse(store.phraseRowSentences().contains(longSentence))
        } finally {
            store.close()
            testContext.deleteDatabase("history.db")
        }
    }
}

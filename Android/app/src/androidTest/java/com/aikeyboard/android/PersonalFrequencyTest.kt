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
        val store = PersonalHistoryStore.getInstance(isolated)
        try {
            repeat(10) { store.recordWord("done") }
            val short = store.guessWords("d", "", true, listOf("do", "did", "day", "donna"), 6)
            assertTrue(short.take(3).any { it.equals("done", true) })
            val exact = store.prefixMatches("done", "", 6, contextBefore = "")
            assertEquals("done", exact.first().lowercase())
            val pinned = pinContextPick(listOf("Do", "did", "done"), "D", "install it, type D, tell me done", true)
            assertEquals("Done", pinned.first())
        } finally {
            store.close()
            testContext.deleteDatabase("history.db")
        }
    }
}

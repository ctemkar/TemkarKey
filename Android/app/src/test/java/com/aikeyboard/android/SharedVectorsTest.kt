package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

/**
 * Android side of Tests/shared_vectors.json (repo root Tests/).
 *
 * The Kotlin PersonalHistoryStore needs an Android Context/SQLite, so the
 * store-backed vector kinds (prefix_matches, relevant_phrases) cannot run in
 * a plain JVM unit test; Swift (Tests/phrase_row.swift) and C#
 * (Tests/WindowsHarness) assert those. This test still guards drift:
 *  - the vectors file must exist and keep the named cases (removing or
 *    renaming a shared case breaks Android CI too), and
 *  - the sentence-finishing / reply-length cases are mirrored natively
 *    through ReplyComposer.replyContinuation.
 * When a shared case changes, update this mirror in the same commit.
 */
class SharedVectorsTest {

    private fun vectorsText(): String {
        var dir: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        repeat(8) {
            val d = dir ?: return@repeat
            val f = File(d, "Tests/shared_vectors.json")
            if (f.isFile) return f.readText()
            dir = d.parentFile
        }
        fail("Tests/shared_vectors.json not found above " + System.getProperty("user.dir"))
        return ""
    }

    @Test
    fun sharedVectorsFileKeepsNamedCases() {
        val text = vectorsText()
        val required = listOf(
            "personal-history leak gate",
            "five-vs-fine ranking",
            "mid-word phrase filter",
            "reply-length gate: 12-word grammatical reply fails",
        "name": "reply-length gate: 8-word grammatical reply passes in reply mode",
        "context": "",
        "prefix": "",
        "phrase": "Thanks, I will check the report tonight.",
        "expectValid": true
      },
      {
        "kind": "llm_valid",
        "name": "reply-length gate: broken reply fails in reply mode",
            "sentence finishing: capitalize sentence start",
            "sentence finishing: pronoun I is never lowercased"
        )
        for (name in required) {
            assertTrue("shared_vectors.json is missing case: " + name, text.contains(name))
        }
    }

    // Mirror of the llm_valid + normalize_casing finishing cases: a finished
    // 12-word reply and a finished question continue correctly
    // (capitalization and terminal ./ ? preserved).
    @Test
    fun finishedReplyContinuationMirror() {
        assertEquals(
            "I will check the report, and send you an update tonight.",
            ReplyComposer.replyContinuation(
                "Thanks, I will check the report, and send you an update tonight.",
                "Thanks, "
            )
        )
        assertEquals(
            "time works for you?",
            ReplyComposer.replyContinuation("What time works for you?", "What ")
        )
    }
}

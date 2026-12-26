package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudReplyTest {
    @Test fun userPromptLabelsTurnsAndDraft() {
        val prompt = CloudReply.userPrompt("WhatsApp", listOf(false to "Are we still meeting tomorrow?", true to "Let me check"), "")
        assertTrue(prompt.contains("Them: Are we still meeting tomorrow?"))
        assertTrue(prompt.contains("Me: Let me check"))
        assertTrue(prompt.contains("Write my 3 reply suggestions now."))
    }
    @Test fun parseRepliesStripsNumberingAndCapsAtThree() {
        val replies = CloudReply.parseReplies("1. Yes, see you tomorrow!\n2) Sorry, can we do Friday?\n- What time suits you?\nExtra line")
        assertEquals(3, replies.size)
        assertEquals("Yes, see you tomorrow!", replies[0])
    }
    @Test fun parseRepliesCapsAtTenWords() {
        val capped = CloudReply.parseReplies("Thanks, I will check the report, and send you an update tonight.\nThanks, I will check the report tonight.")
        assertEquals(1, capped.size)
        assertEquals("Thanks, I will check the report tonight.", capped[0])
    }
    @Test fun replyConstraintsAndDedupe() {
        val prompt = CloudReply.systemPrompt()
        assertTrue(prompt.contains("last Them: line"))
        assertTrue(prompt.contains("at most 10 words"))
        assertTrue(prompt.contains("Never invent amounts, facts, or commitments"))
        assertEquals(listOf("Cảm ơn", "Ok", "No problem"),
            CloudReply.parseReplies("Cảm ơn\nCảm ơn!\nOk\nNo problem"))
    }
    @Test fun syntheticBilingualThreadLabelsVoices() {
        // Synthetic invented thread: Thai speaker + translator bot + short English replies.
        val prompt = CloudReply.userPrompt("Chat", listOf(false to "สวัสดีค่ะ พรุ่งนี้เจอกันไหม", false to "EN: Hello, shall we meet tomorrow?", true to "Ok see you then", false to "Translation: Sure thing"), "")
        assertTrue(prompt.contains("Them: สวัสดี"))
        assertTrue(prompt.contains("Translator: Hello, shall we meet tomorrow?"))
        assertTrue(prompt.contains("Me: Ok see you then"))
        assertTrue(prompt.contains("Translator: Sure thing"))
        val system = CloudReply.systemPrompt()
        assertTrue(system.contains("Translator:"))
        assertTrue(system.contains("language and terse style of the Me:"))
        assertTrue(system.contains("never invent commitments"))
        assertEquals(listOf("Ok", "Yes, exactly"), CloudReply.parseReplies("Ok" + "\n" + "Yes, exactly"))
    }

    @Test fun notConfiguredWhenDisabled() {
        assertTrue(!CloudReply.isConfigured(false, true, CloudReply.DEFAULT_ENDPOINT, CloudReply.DEFAULT_MODEL, "key"))
        assertTrue(!CloudReply.isConfigured(true, false, CloudReply.DEFAULT_ENDPOINT, CloudReply.DEFAULT_MODEL, "key"))
        assertTrue(!CloudReply.isConfigured(true, true, CloudReply.DEFAULT_ENDPOINT, CloudReply.DEFAULT_MODEL, ""))
        assertTrue(CloudReply.isConfigured(true, true, CloudReply.DEFAULT_ENDPOINT, CloudReply.DEFAULT_MODEL, "key"))
        assertTrue(!CloudReply.isValidEndpoint("http://example.com/chat/completions"))
        assertEquals("gemini-3.5-flash-lite", CloudReply.DEFAULT_MODEL)
    }
}

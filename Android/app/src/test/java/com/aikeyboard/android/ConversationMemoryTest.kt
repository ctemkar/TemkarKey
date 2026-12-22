package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Test

class ConversationMemoryTest {
    @Test fun ownTypedMessagesAreRememberedPerApp() {
        ConversationMemory.recordSent("com.example.chat", "Ok see you then")
        ConversationMemory.recordSent("com.example.chat", "Yes, exactly")
        assertEquals(listOf("Ok see you then", "Yes, exactly"), ConversationMemory.recent("com.example.chat"))
        assertEquals(emptyList<String>(), ConversationMemory.recent("com.example.other"))
    }
}

package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ReplyComposerTest {
    @Test fun comparisonReply() { val r = ReplyComposer.replySuggestions(null, "I want to be like other people, everyone else is doing well"); assertEquals("Don't compare yourself to them", r.first()); assertEquals(3, r.distinct().size) }

    @Test fun translatorAndOwnLinesAreNotIncoming() {
        assertEquals("Hello there", ReplyComposer.latestIncomingMessage("Them: Hello there\nTranslator: Hello there\nme: Hi"))
        assertNull(ReplyComposer.latestIncomingMessage("Translator: Hello there\nMe: Hi"))
        assertEquals("Where are you?", ReplyComposer.latestIncomingMessage("Them: Bạn ở đâu?\nTranslator: Where are you?\nMe: Hi"))
        assertEquals("Thanks", ReplyComposer.latestIncomingMessage("Them: Bạn ở đâu?\nTranslator: Where are you?\nThem: Thanks"))
    }

    @Test fun syntheticBilingualReplyVectors() {
        val vectors = listOf(
            "I don't have enough money" to "I'm sorry to hear that",
            "I need money for food" to "Do you have food now?",
            "Thank you" to "You're welcome!",
            "I want to be like other people" to "Don't compare yourself to them",
            "Where are you?" to "Where do you mean?",
            "Hello" to "Hi! How are you?",
            "Did you eat?" to "Yes, I did",
            "Sorry" to "No worries!",
            "What time?" to "What time suits you?"
        )
        for ((message, expected) in vectors) {
            val incoming = ReplyComposer.latestIncomingMessage("Them: ข้อความ\nTranslator: $message\nMe: Ok")!!
            val replies = ReplyComposer.replySuggestions(null, incoming)
            assertEquals(message, incoming)
            assertEquals(expected, replies.first())
            assertEquals(3, replies.size)
            assertEquals(3, replies.map { it.lowercase() }.distinct().size)
            assertTrue(replies.all { reply -> reply.split(Regex("\\s+")).size <= 10 &&
                reply.none(Char::isDigit) && listOf("i'll send", "i will send", "i'll pay", "i will pay", "tomorrow").none { it in reply.lowercase() } })
        }
        assertTrue(ReplyComposer.replySuggestions(null, "").isEmpty())
    }

    @Test fun nearDuplicatesAndVietnameseArePreserved() {
        assertEquals(listOf("Thanks a lot", "No problem"),
            ReplyComposer.dedupeReplies(listOf("Thanks", "Thanks!", "Thanks a lot", "No problem")))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "Cảm ơn"))
        assertTrue(GrammarNumberAgreement.isValidPhrase("", "Ok"))
    }
    @Test
    fun continuationRespectsWordBoundaryAfterTrailingSpace() {
        assertNull(
            "must not produce broken fragment 't\'s okay'",
            ReplyComposer.replyContinuation("It's okay", "I ")
        )
    }

    @Test
    fun continuationWorksOnCompleteWordMatch() {
        assertEquals(
            "I'll send you the report by Friday",
            ReplyComposer.replyContinuation("Sure, I'll send you the report by Friday", "Sure, ")
        )
    }

    @Test
    fun continuationSkipsMidWordPrefix() {
        assertNull(ReplyComposer.replyContinuation("Sure, I'll send it", "Su"))
    }

    private fun firstReply(message: String) = ReplyComposer.replySuggestions(null, message).first()

    @Test
    fun passedAwayIsCondolenceNotCongratulations() {
        assertTrue(firstReply("My grandfather passed away last night").contains("sorry", ignoreCase = true))
        assertFalse(firstReply("My grandfather passed away last night").contains("Congratulations"))
    }

    @Test
    fun sorryToHearIsCondolenceNotForgiveness() {
        assertTrue(firstReply("I'm sorry to hear about your loss").contains("sorry", ignoreCase = true))
        assertFalse(firstReply("I'm sorry to hear about your loss").contains("No worries"))
    }

    @Test
    fun substringInsideWordDoesNotTriggerIntent() {
        // "this" contains "hi"; "Thanksgiving" contains "thank"
        assertFalse(firstReply("This is it").contains("How are you"))
        assertFalse(firstReply("Happy Thanksgiving to you all").contains("welcome", ignoreCase = true))
    }

    @Test
    fun haveQuestionAnswersWithHave() {
        assertEquals("Yes, I have", firstReply("Have you eaten yet?"))
        assertEquals("Yes, I did", firstReply("Did you eat yet?"))
    }

    @Test
    fun bareNumberIsNotATime() {
        val replies = ReplyComposer.replySuggestions(null, "Are you free for 2 tickets?")
        assertFalse(replies.any { it.contains("2 works") })
    }
}

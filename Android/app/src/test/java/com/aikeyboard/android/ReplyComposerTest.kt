package com.aikeyboard.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ReplyComposerTest {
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
}

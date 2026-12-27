package com.aikeyboard.android

import java.util.Locale

object PhraseRow {
    data class PersonalSentence(val sentence: String, val count: Int, val lastUsed: Double)
    data class Insertion(val deleteBefore: Int, val leadingSpace: Boolean, val alreadyPresent: Boolean)
    data class Entry(val full: String, val display: String, val isReply: Boolean)

    fun candidates(personal: List<PersonalSentence>, common: List<String>, secure: Boolean): List<String> {
        val ranked = if (secure) emptyList() else personal.filter { it.count > 0 }
            .sortedWith(compareByDescending<PersonalSentence> { it.count }.thenByDescending { it.lastUsed })
            .map { it.sentence }
        val seen = HashSet<String>()
        return (ranked + common).filter { sentence ->
            val key = sentence.lowercase(Locale.ROOT).replace(Regex("[\\p{P}\\p{S}]"), "")
                .trim().replace(Regex("\\s+"), " ")
            key.isNotEmpty() && seen.add(key)
        }.take(5)
    }

    fun insertion(sentence: String, typed: String): Insertion {
        if (typed.isEmpty()) return Insertion(0, false, false)
        if (typed.trim().equals(sentence.trim(), ignoreCase = true)) return Insertion(0, false, true)
        if (sentence.startsWith(typed, ignoreCase = true)) return Insertion(typed.length, false, false)
        return Insertion(0, !typed.last().isWhitespace(), false)
    }

    fun entries(sentences: List<String>, replies: List<String>, typed: String): List<Entry> {
        val ranked = sentences.map { sentence ->
            val completion = if (typed.isNotEmpty() && sentence.startsWith(typed, ignoreCase = true)) {
                sentence.drop(typed.length).trimStart()
            } else ""
            Entry(sentence, completion.ifEmpty { sentence }, false)
        }
        return ranked + replies.map { Entry(it, it, true) }
    }
}

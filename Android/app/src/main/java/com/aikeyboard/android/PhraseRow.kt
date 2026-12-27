package com.aikeyboard.android

import java.util.Locale

object PhraseRow {
    data class PersonalSentence(val sentence: String, val count: Int, val lastUsed: Double)
    data class Insertion(val deleteBefore: Int, val leadingSpace: Boolean, val alreadyPresent: Boolean)
    data class Entry(val full: String, val display: String, val isReply: Boolean)

    fun candidates(personal: List<PersonalSentence>, common: List<String>, secure: Boolean, limit: Int = 5): List<String> {
        val ranked = if (secure) emptyList() else personal.filter { it.count > 0 }
            .sortedWith(compareByDescending<PersonalSentence> { it.count }.thenByDescending { it.lastUsed })
            .map { it.sentence }
        val seen = HashSet<String>()
        return (ranked + common).filter { sentence ->
            val key = sentence.lowercase(Locale.ROOT).replace(Regex("[\\p{P}\\p{S}]"), "")
                .trim().replace(Regex("\\s+"), " ")
            key.isNotEmpty() && seen.add(key)
        }.take(limit)
    }

    /** 1.67: phrase-prompt row from CURRENT typed text per keystroke. Empty -> top-5;
     * otherwise phrases matching typed sentence, plus mid-sentence current-word matches. */
    fun promptCandidates(personal: List<PersonalSentence>, common: List<String>, secure: Boolean, sentence: String, prefix: String): List<String> {
        val pool = candidates(personal, common, secure, limit = 50)
        val typed = sentence.substringAfterLast('.').substringAfterLast('!').substringAfterLast('?').trim()
        if (typed.isEmpty()) return pool.take(5)
        val word = prefix.trim()
        val exact = pool.filter { it.startsWith(typed, ignoreCase = true) }
        val continuation = if (word.isEmpty() || word.equals(typed, true)) emptyList() else pool.filter { it.startsWith(word, ignoreCase = true) }
        return (exact + continuation).distinctBy { it.lowercase(Locale.ROOT) }.take(5)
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

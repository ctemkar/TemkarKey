package com.aikeyboard.android

object PhraseCandidateCompletion {
    fun stripTypedWords(phrase: String, context: String): String? {
        val phraseWords = phrase.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        val contextWords = context.substringAfterLast('\n').trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (phraseWords.isEmpty() || contextWords.isEmpty()) return phrase
        val maxMatch = minOf(contextWords.size, phraseWords.size)
        for (count in maxMatch downTo 1) {
            if (contextWords.takeLast(count).map(::tokenKey) == phraseWords.take(count).map(::tokenKey)) {
                if (count == phraseWords.size) return null
                return phraseWords.drop(count).joinToString(" ").ifEmpty { null }
            }
        }
        return phrase
    }

    fun dedupe(phrases: List<String>, limit: Int = 3): List<String> {
        if (limit <= 0) return emptyList()
        val output = ArrayList<String>()
        val kept = ArrayList<List<String>>()
        for (phrase in phrases) {
            if (phrase.startsWith("ⓘ")) {
                output.add(phrase)
                kept.add(emptyList())
                continue
            }
            val candidate = tokens(phrase)
            if (candidate.isEmpty()) continue
            val duplicate = kept.any { existing ->
                existing == candidate || containsSequence(existing, candidate)
                    || (minOf(existing.size, candidate.size) >= 2
                    && existing.take(minOf(existing.size, candidate.size)) == candidate.take(minOf(existing.size, candidate.size)))
            }
            if (duplicate) continue
            val superseded = kept.indices.filter { containsSequence(candidate, kept[it]) }
            for (index in superseded.reversed()) {
                kept.removeAt(index)
                output.removeAt(index)
            }
            kept.add(candidate)
            output.add(phrase)
        }
        return output.take(limit)
    }

    private fun containsSequence(haystack: List<String>, needle: List<String>): Boolean {
        if (needle.isEmpty() || needle.size > haystack.size) return false
        return (0..haystack.size - needle.size).any { start ->
            haystack.subList(start, start + needle.size) == needle
        }
    }

    private fun tokens(phrase: String): List<String> =
        phrase.lowercase().split(Regex("\\s+")).map(::tokenKey).filter { it.isNotEmpty() }

    private fun tokenKey(token: String): String = token.lowercase().trim { !it.isLetterOrDigit() && it != '\'' }
}

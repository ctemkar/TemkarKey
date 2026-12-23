package com.aikeyboard.android

/**
 * Conservative English number agreement for keyboard candidates.
 *
 * Inflection is only applied to a small, data-driven vocabulary of ordinary count nouns and
 * verbs. This avoids treating arbitrary words (including many adjectives and ambiguous words) as
 * nouns or verbs merely because their spelling has a familiar suffix.
 */
internal object GrammarNumberAgreement {
    private enum class Number { SINGULAR, PLURAL }
    private enum class Subject { THIRD_PERSON_SINGULAR, FIRST_PERSON_SINGULAR, SECOND_PERSON, PLURAL }

    private val singularDeterminers = setOf("a", "an", "one", "each", "every", "this", "that", "another", "single")
    private val pluralDeterminers = setOf(
        "many", "several", "few", "these", "those", "both", "multiple", "various"
    )
    private val smallNumberWords = mapOf(
        "zero" to 0, "one" to 1, "two" to 2, "three" to 3, "four" to 4, "five" to 5,
        "six" to 6, "seven" to 7, "eight" to 8, "nine" to 9, "ten" to 10,
        "eleven" to 11, "twelve" to 12, "thirteen" to 13, "fourteen" to 14, "fifteen" to 15,
        "sixteen" to 16, "seventeen" to 17, "eighteen" to 18, "nineteen" to 19
    )
    private val tensNumberWords = mapOf(
        "twenty" to 20, "thirty" to 30, "forty" to 40, "fifty" to 50,
        "sixty" to 60, "seventy" to 70, "eighty" to 80, "ninety" to 90
    )
    private val inversionAuxiliaries = setOf(
        "can", "could", "will", "would", "should", "may", "might", "must",
        "do", "does", "did", "don't", "doesn't", "didn't", "can't", "cannot",
        "have", "has", "had", "am", "is", "are", "was", "were"
    )
    private val adjectives = setOf(
        "good", "bad", "big", "small", "long", "short", "new", "old", "first", "last", "next", "other",
        "different", "important", "great", "nice", "little", "large", "few", "extra", "many", "several",
        "interesting", "recent", "daily", "quick", "early", "late", "right", "wrong", "same", "full",
        "very", "really", "quite", "too", "extremely", "rather", "so"
    )

    private val nounSingulars = setOf(
        "account", "action", "address", "answer", "app", "area", "appointment", "argument", "article",
        "issue", "book", "box", "boy", "building", "call", "car", "case", "category", "change", "child",
        "choice", "city", "class", "client", "company", "computer", "condition", "conversation", "country",
        "day", "decision", "detail", "device", "document", "dog", "cat", "email", "example", "experience", "fact",
        "family", "file", "friend", "game", "group", "hand", "hour", "idea", "image", "item", "job",
        "key", "kind", "line", "link", "list", "location", "man", "meeting", "message", "minute", "month",
        "movie", "name", "number", "office", "option", "order", "page", "part", "party", "person",
        "phone", "picture", "place", "plan", "point", "problem", "question", "reason", "report",
        "request", "result", "room", "rule", "school", "sentence", "service", "side", "situation", "size",
        "solution", "song", "staff", "step", "story", "street", "student", "subject", "suggestion",
        "system", "task", "team", "thing", "thought", "time", "topic", "town", "tree", "user", "version",
        "try", "reply", "video", "week", "woman", "word", "work", "year"
    ).map { it.trim() }.toSet()
    private val irregularNounPairs = mapOf(
        "child" to "children", "man" to "men", "woman" to "women", "person" to "people",
        "mouse" to "mice", "goose" to "geese", "tooth" to "teeth", "foot" to "feet"
    )
    private val nounPluralToSingular = irregularNounPairs.entries.associate { it.value to it.key }
    private fun regularPluralForm(word: String): String = when {
        word.endsWith("y") && word.length > 1 && word[word.lastIndex - 1] !in "aeiou" -> word.dropLast(1) + "ies"
        word.endsWith("s") || word.endsWith("x") || word.endsWith("z") ||
            word.endsWith("ch") || word.endsWith("sh") -> word + "es"
        else -> word + "s"
    }
    private val builtInNounForms by lazy {
        nounSingulars + nounSingulars.map(::regularPluralForm) + irregularNounPairs.keys + irregularNounPairs.values
    }
    private fun builtInKnownWord(word: String): Boolean = word in builtInNounForms

    private val verbBases = setOf(
        "accept", "add", "agree", "allow", "answer", "appear", "ask", "avoid", "become", "begin", "believe",
        "bring", "build", "buy", "call", "cancel", "care", "carry", "change", "check", "choose", "clean",
        "close", "come", "confirm", "consider", "continue", "cook", "copy", "create", "decide", "delete",
        "depend", "describe", "develop", "discuss", "do", "download", "drink", "drive", "eat", "edit",
        "enjoy", "expect", "explain", "feel", "find", "finish", "fix", "follow", "forget", "get", "give",
        "go", "happen", "have", "hear", "help", "hope", "include", "install", "invite", "join", "keep",
        "know", "learn", "leave", "like", "listen", "live", "look", "lose", "love", "make", "manage",
        "mean", "meet", "mention", "move", "need", "notice", "offer", "open", "order", "pay", "pick",
        "plan", "play", "post", "prefer", "prepare", "provide", "put", "read", "realize", "receive",
        "recommend", "remember", "remove", "reply", "require", "run", "save", "say", "see", "seem",
        "send", "share", "show", "sit", "sleep", "speak", "spend", "start", "stay", "stop", "study",
        "suggest", "support", "talk", "teach", "tell", "think", "try", "turn", "understand", "update",
        "use", "visit", "wait", "walk", "want", "watch", "work", "write"
    )
    private val irregularThirdPerson = mapOf("be" to "is", "have" to "has", "do" to "does", "go" to "goes")
    private val irregularThirdToBase = irregularThirdPerson.entries.associate { it.value to it.key }

    private fun tokens(text: String): List<String> =
        Regex("[\\p{L}\\p{N}]+(?:[-‐‑][\\p{L}\\p{N}]+)*(?:['’][\\p{L}]+)?")
            .findAll(text.lowercase())
            .map { it.value.replace('’', '\'') }
            .toList()

    private fun contextWords(context: String, prefix: String): List<String> {
        val result = tokens(context).toMutableList()
        if (prefix.isNotEmpty() && result.isNotEmpty() && result.last() == prefix.lowercase().replace('’', '\'')) {
            result.removeAt(result.lastIndex)
        }
        return result
    }

    fun stripTrailingPrefix(context: String, prefix: String): String {
        if (prefix.isEmpty()) return context
        val trimmed = context.trimEnd()
        if (!trimmed.endsWith(prefix, ignoreCase = true)) return context
        val start = trimmed.length - prefix.length
        if (start > 0 && trimmed[start - 1].isLetterOrDigit()) return context
        return trimmed.dropLast(prefix.length).trimEnd()
    }

    private fun numberFromDeterminer(words: List<String>): Number? {
        val tail = words.takeLast(7)
        for (index in tail.indices.reversed()) {
            val word = tail[index]
            val n = when {
                word == "one" -> cardinalValue(tail, index)?.let { if (it == 1) Number.SINGULAR else Number.PLURAL }
                word in singularDeterminers -> Number.SINGULAR
                word in pluralDeterminers -> Number.PLURAL
                else -> cardinalValue(tail, index)?.let { if (it == 1) Number.SINGULAR else Number.PLURAL }
            }
            if (n != null) return n
            if (word !in adjectives) break
        }
        return null
    }

    private fun cardinalValue(words: List<String>, index: Int): Int? {
        val token = words.getOrNull(index) ?: return null
        token.toIntOrNull()?.let { return it }
        val parts = token.split('-', '‐', '‑')
        if (parts.size == 2) {
            val tens = tensNumberWords[parts[0]] ?: return null
            val unit = smallNumberWords[parts[1]] ?: return null
            return (tens + unit).takeIf { unit in 1..9 && it < tens + 10 }
        }
        val word = parts.singleOrNull() ?: return null
        val small = smallNumberWords[word]
        if (small != null) {
            val previous = words.getOrNull(index - 1)
            val tens = previous?.let { tensNumberWords[it] }
            if (tens != null && small in 1..9) return tens + small
            val scale = words.getOrNull(index + 1)?.let {
                when (it) {
                    "hundred" -> 100
                    "thousand" -> 1_000
                    "million" -> 1_000_000
                    else -> null
                }
            }
            if (scale != null) return (small * scale)
            return small
        }
        tensNumberWords[word]?.let { return it }
        return when (word) {
            "hundred" -> 100
            "thousand" -> 1_000
            "million" -> 1_000_000
            else -> null
        }
    }

    private fun subjectFromContext(words: List<String>, knownWord: (String) -> Boolean): Subject? {
        val last = words.lastOrNull() ?: return null
        val previous = words.getOrNull(words.lastIndex - 1)
        if (previous?.let { it in inversionAuxiliaries } == true) return null
        if (last in setOf("he", "she", "it", "this", "that")) return Subject.THIRD_PERSON_SINGULAR
        if (last == "i") return Subject.FIRST_PERSON_SINGULAR
        if (last == "you") return Subject.SECOND_PERSON
        if (last in setOf("we", "they", "these", "those")) return Subject.PLURAL

        // A noun subject is only inferred when a nearby determiner makes the noun phrase explicit.
        val noun = nounNumber(last, knownWord) ?: return null
        val det = numberFromDeterminer(words.dropLast(1))
        return if (det == Number.SINGULAR && noun == Number.SINGULAR ||
            det == Number.PLURAL && noun == Number.PLURAL) {
            if (noun == Number.SINGULAR) Subject.THIRD_PERSON_SINGULAR else Subject.PLURAL
        } else if (det == null && words.dropLast(1).asReversed().firstOrNull { it !in adjectives }
                ?.let { it in setOf("the", "my", "your", "our", "their", "his", "her") } == true) {
            if (noun == Number.SINGULAR) Subject.THIRD_PERSON_SINGULAR else Subject.PLURAL
        } else null
    }

    private fun isKnownNoun(word: String, knownWord: (String) -> Boolean): Boolean =
        word !in adjectives && (word in nounSingulars || knownWord(word))

    private fun nounNumber(word: String, knownWord: (String) -> Boolean): Number? {
        if (word in adjectives) return null
        if (singularNoun(word, knownWord) != null) return Number.PLURAL
        if (isKnownNoun(word, knownWord)) return Number.SINGULAR
        return null
    }

    private fun singularNoun(word: String, knownWord: (String) -> Boolean): String? {
        nounPluralToSingular[word]?.let { return it.takeIf { isKnownNoun(word, knownWord) && isKnownNoun(it, knownWord) } }
        if (word.length < 4) return null
        val candidates = when {
            word.endsWith("ies") -> listOf(word.dropLast(3) + "y")
            word.endsWith("ches") || word.endsWith("shes") || word.endsWith("xes") ||
                word.endsWith("zes") || word.endsWith("sses") || word.endsWith("uses") ->
                listOf(word.dropLast(2), word.dropLast(1))
            word.endsWith("s") && !word.endsWith("ss") -> listOf(word.dropLast(1))
            else -> emptyList()
        }
        if (!isKnownNoun(word, knownWord)) return null
        return candidates.firstOrNull { isKnownNoun(it, knownWord) }
    }

    private fun pluralNoun(word: String, knownWord: (String) -> Boolean): String? {
        val plural = irregularNounPairs[word] ?: regularPluralForm(word)
        return plural.takeIf { isKnownNoun(word, knownWord) && isKnownNoun(it, knownWord) }
    }

    private fun baseVerb(word: String): String? {
        if (word in verbBases) return word
        irregularThirdToBase[word]?.let { return it }
        if (word.endsWith("ies")) {
            val base = word.dropLast(3) + "y"
            if (base in verbBases) return base
        }
        if (word.endsWith("es")) {
            val base = word.dropLast(2)
            if (base in verbBases && (base.endsWith("s") || base.endsWith("x") || base.endsWith("z") || base.endsWith("ch") || base.endsWith("sh") || base.endsWith("o"))) return base
        }
        if (word.endsWith("s") && !word.endsWith("ss")) {
            val base = word.dropLast(1)
            if (base in verbBases) return base
        }
        return null
    }

    private fun thirdPersonVerb(base: String): String {
        irregularThirdPerson[base]?.let { return it }
        return when {
            base.endsWith("y") && base.length > 1 && base[base.lastIndex - 1] !in "aeiou" -> base.dropLast(1) + "ies"
            base.endsWith("s") || base.endsWith("x") || base.endsWith("z") ||
                base.endsWith("ch") || base.endsWith("sh") || base.endsWith("o") -> base + "es"
            else -> base + "s"
        }
    }

    private fun agreedVerb(word: String, subject: Subject): String? {
        if (word in setOf("am", "is", "are", "was", "were")) {
            return when (word) {
                "am", "is", "are" -> when (subject) {
                    Subject.THIRD_PERSON_SINGULAR -> "is"
                    Subject.FIRST_PERSON_SINGULAR -> "am"
                    else -> "are"
                }
                else -> if (subject == Subject.THIRD_PERSON_SINGULAR || subject == Subject.FIRST_PERSON_SINGULAR) "was" else "were"
            }
        }
        val base = baseVerb(word) ?: return null
        if (subject == Subject.THIRD_PERSON_SINGULAR) return thirdPersonVerb(base)
        return base
    }

    private fun subjectForNoun(words: List<String>, index: Int, knownWord: (String) -> Boolean): Subject? {
        val number = nounNumber(words.getOrNull(index) ?: return null, knownWord) ?: return null
        val before = words.take(index)
        val determinerIndex = before.indexOfLast {
            it in singularDeterminers || it in pluralDeterminers ||
                it in setOf("the", "my", "your", "our", "their", "his", "her")
        }
        if (determinerIndex > 0 && before.take(determinerIndex).lastOrNull()?.let { it in inversionAuxiliaries } == true) return null
        val determiner = numberFromDeterminer(before)
        if (determiner != null) {
            if ((determiner == Number.SINGULAR) != (number == Number.SINGULAR)) return null
            return if (number == Number.SINGULAR) Subject.THIRD_PERSON_SINGULAR else Subject.PLURAL
        }
        return if (before.asReversed().firstOrNull { it !in adjectives }
                ?.let { it in setOf("the", "my", "your", "our", "their", "his", "her") } == true) {
            if (number == Number.SINGULAR) Subject.THIRD_PERSON_SINGULAR else Subject.PLURAL
        } else null
    }

    private fun agreedNoun(word: String, number: Number, knownWord: (String) -> Boolean): String? {
        if (nounNumber(word, knownWord) == number) return word
        return when (number) {
            Number.SINGULAR -> singularNoun(word, knownWord)
            Number.PLURAL -> pluralNoun(word, knownWord)
        }
    }

    private fun demonstrativeAllowsVerb(subjectWord: String?, candidate: String): Boolean {
        if (subjectWord == null || subjectWord !in setOf("this", "that", "these", "those")) return true
        return candidate in setOf("am", "is", "are", "was", "were", "have", "has", "do", "does", "did")
    }

    /** Inflect a completed candidate only when local context unambiguously selects its role/number. */
    fun correctWord(
        candidate: String,
        context: String,
        knownWord: (String) -> Boolean = ::builtInKnownWord
    ): String {
        val word = candidate.lowercase().replace('’', '\'')
        val words = tokens(context)
        val nounNumber = numberFromDeterminer(words)
        if (nounNumber != null) agreedNoun(word, nounNumber, knownWord)?.let { return preserveCase(candidate, it) }
        val subject = subjectFromContext(words, knownWord)
        if (!demonstrativeAllowsVerb(words.lastOrNull(), word)) return candidate
        if (subject != null) agreedVerb(word, subject)?.let { return preserveCase(candidate, it) }
        return candidate
    }

    fun correctionIfAllowed(
        word: String,
        context: String,
        isRejected: Boolean,
        knownWord: (String) -> Boolean = ::builtInKnownWord
    ): String? {
        if (isRejected) return null
        val corrected = correctWord(word, context, knownWord)
        return corrected.takeIf { !it.equals(word, ignoreCase = true) }
    }

    /** Apply conservative inflection to word suggestions, preserving order and removing duplicates. */
    fun correctCandidates(
        candidates: List<String>,
        context: String,
        prefix: String,
        knownWord: (String) -> Boolean = ::builtInKnownWord
    ): List<String> {
        val contextTokens = contextWords(context, prefix)
        val corrected = candidates.map { candidate ->
            val word = candidate.lowercase().replace('’', '\'')
            val nounNumber = numberFromDeterminer(contextTokens)
            val nounForm = nounNumber?.let { agreedNoun(word, it, knownWord) }
            val subject = subjectFromContext(contextTokens, knownWord)
            val verbForm = if (nounForm == null && subject != null && demonstrativeAllowsVerb(contextTokens.lastOrNull(), word)) {
                agreedVerb(word, subject)
            } else null
            val form = nounForm ?: verbForm
            if (form == null || (prefix.isNotEmpty() && candidate.startsWith(prefix, ignoreCase = true) &&
                    !form.startsWith(prefix, ignoreCase = true))) candidate
            else preserveCase(candidate, form)
        }
        return corrected.distinctBy { it.lowercase().replace('’', '\'') }
    }

    /** Validate only recognized count nouns and finite verbs; unknown/ambiguous words are untouched. */
    fun isValidPhrase(
        context: String,
        phrase: String,
        knownWord: (String) -> Boolean = ::builtInKnownWord
    ): Boolean {
        val all = (tokens(context) + tokens(phrase))
        val contextSize = tokens(context).size
        for (i in all.indices) {
            val number = when {
                all[i] in singularDeterminers -> Number.SINGULAR
                all[i] in pluralDeterminers -> Number.PLURAL
                else -> cardinalValue(all, i)?.let { if (it == 1) Number.SINGULAR else Number.PLURAL }
            } ?: continue
            var expectedNumber = number
            for (j in i + 1 until minOf(i + 5, all.size)) {
                val token = all[j]
                if (token in setOf("of", "and", "or", "but", "to", "for", "in", "on", "with")) break
                cardinalValue(all, j)?.let { expectedNumber = if (it == 1) Number.SINGULAR else Number.PLURAL }
                if (token in adjectives) continue
                val actual = nounNumber(token, knownWord)
                if (actual != null) {
                    if (actual != expectedNumber && j >= contextSize) return false
                    break
                }
                if (token in verbBases || token in irregularThirdPerson.values) break
            }
        }

        // Match common finite verbs to a clear personal or explicitly quantified noun subject.
        val subjectIndex = all.indices.lastOrNull { all[it] in setOf("i", "you", "we", "they", "he", "she", "it", "this", "that", "these", "those") }
        if (subjectIndex != null && subjectIndex + 1 < all.size && subjectIndex + 1 >= contextSize) {
            val subject = when (all[subjectIndex]) {
                "he", "she", "it", "this", "that" -> Subject.THIRD_PERSON_SINGULAR
                "i" -> Subject.FIRST_PERSON_SINGULAR
                "you" -> Subject.SECOND_PERSON
                else -> Subject.PLURAL
            }
            val verb = all[subjectIndex + 1]
            val demonstrativeNoun = all[subjectIndex] in setOf("this", "that", "these", "those") &&
                nounNumber(verb, knownWord) != null
            val invertedAuxiliary = subjectIndex > 0 && all[subjectIndex - 1] in inversionAuxiliaries
            if (!demonstrativeNoun && !invertedAuxiliary &&
                verb !in setOf("can", "could", "will", "would", "should", "may", "might", "must", "did", "don't", "doesn't", "didn't", "can't", "cannot")) {
                val agreed = agreedVerb(verb, subject)
                if (agreed != null && agreed != verb) return false
            }
        }
        for (i in 0 until all.lastIndex) {
            if (i + 1 < contextSize) continue
            val subject = subjectForNoun(all, i, knownWord) ?: continue
            val verb = all[i + 1]
            val agreed = agreedVerb(verb, subject)
            if (agreed != null && agreed != verb) return false
        }
        return true
    }

    private fun preserveCase(original: String, replacement: String): String = when {
        original.all { !it.isLetter() || it.isUpperCase() } -> replacement.uppercase()
        original.firstOrNull()?.isUpperCase() == true -> replacement.replaceFirstChar { it.uppercase() }
        else -> replacement
    }
}

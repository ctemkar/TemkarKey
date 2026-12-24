package com.aikeyboard.android

import android.content.Context
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.min

/**
 * General typo correction: a frequency-ranked English dictionary (assets/en_words_freq.txt, most
 * common word first, ~44k words) searched with a weighted Damerau-Levenshtein distance.
 * Mirrors TypoCorrector in Sources/PersonalHistoryStore.swift. Capitalised entries are names
 * (Danny, London): valid words, but never used as correction targets.
 */
/** 1.6: vulgar or offensive words are never offered or corrected to unless he typed them himself. */
val VULGAR_WORDS: Set<String> = setOf("bitch", "bitches", "bitchy", "bitching", "fuck", "fucks", "fucking", "fucked", "fucker", "fuckers", "motherfucker", "shit", "shits", "shitty", "bullshit", "cunt", "cunts", "dick", "dicks", "dickhead", "cock", "cocks", "pussy", "pussies", "asshole", "assholes", "arse", "arsehole", "bastard", "bastards", "slut", "sluts", "slutty", "whore", "whores", "nigger", "niggers", "nigga", "niggas", "fag", "fags", "faggot", "faggots", "retard", "retarded", "retards", "twat", "wanker", "wank", "bollocks", "tits", "titties", "boobs", "porn", "porno", "horny", "dildo", "jizz", "cum", "blowjob", "handjob", "skank", "douche", "douchebag", "prick", "piss", "pissed", "crap", "damn", "goddamn", "spic", "chink", "kike", "tranny", "hoe", "hoes")

class TypoCorrector(wordList: List<String>) {
    data class Candidate(val word: String, val distance: Double, val rank: Int, val score: Double)
    data class Best(val word: String, val confident: Boolean, val distance: Double, val rank: Int, val margin: Double)

    private val words: Array<String>
    private val bytes: Array<ByteArray>
    private val masks: IntArray
    private val targetable: BooleanArray
    private val rankByWord: HashMap<String, Int>
    private val indicesByLength: Array<IntArray>
    private val sortedWords: Array<String>

    init {
        val ws = ArrayList<String>(wordList.size)
        val tg = ArrayList<Boolean>(wordList.size)
        val ranks = HashMap<String, Int>(wordList.size * 2)
        for (raw in wordList) {
            val trimmed = raw.trim()
            val w = trimmed.lowercase()
            if (w.isEmpty() || w.length >= 32 || ranks.containsKey(w) || !w.all { it in 'a'..'z' }) continue
            ranks[w] = ws.size
            ws.add(w)
            tg.add(!trimmed.first().isUpperCase() && w !in VULGAR_WORDS)
        }
        words = ws.toTypedArray()
        targetable = tg.toBooleanArray()
        rankByWord = ranks
        bytes = Array(words.size) { words[it].toByteArray(Charsets.US_ASCII) }
        masks = IntArray(words.size) { letterMask(bytes[it]) }
        val buckets = Array(33) { ArrayList<Int>() }
        for (i in bytes.indices) buckets[bytes[i].size].add(i)
        indicesByLength = Array(33) { buckets[it].toIntArray() }
        sortedWords = words.sortedArray()
    }

    val wordCount: Int get() = words.size

    fun rank(word: String): Int? = rankByWord[word.lowercase()]

    fun contains(word: String): Boolean = rankByWord.containsKey(word.lowercase())

    /** A lowercase (non-name) dictionary word among the [maxRank] most frequent ones. */
    fun isCommonWord(word: String, maxRank: Int = 20000): Boolean {
        val r = rankByWord[word.lowercase()] ?: return false
        return r < maxRank && targetable[r]
    }

    /** Best (lowest) frequency rank among longer words starting with [prefix], or null if none. */
    fun bestCompletionRank(prefix: String): Int? {
        val p = prefix.lowercase()
        if (p.isEmpty()) return null
        var lo = 0
        var hi = sortedWords.size
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if (sortedWords[mid] < p) lo = mid + 1 else hi = mid
        }
        var best: Int? = null
        var idx = lo
        while (idx < sortedWords.size && sortedWords[idx].startsWith(p)) {
            if (sortedWords[idx] != p) {
                val r = rankByWord[sortedWords[idx]]
                if (r != null && (best == null || r < best)) best = r
            }
            idx++
        }
        return best
    }

    /** Most frequent dictionary words that start with [prefix] (the guess when nothing else fits). */
    fun topCompletions(prefix: String, limit: Int = 6): List<String> {
        val p = prefix.lowercase()
        if (p.isEmpty()) return emptyList()
        var lo = 0
        var hi = sortedWords.size
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if (sortedWords[mid] < p) lo = mid + 1 else hi = mid
        }
        val found = ArrayList<Pair<Int, String>>()
        var idx = lo
        while (idx < sortedWords.size && sortedWords[idx].startsWith(p)) {
            val w = sortedWords[idx]
            val r = rankByWord[w]
            if (w != p && r != null && r < targetable.size && targetable[r]) found.add(r to w)
            idx++
        }
        return found.sortedBy { it.first }.take(limit).map { it.second }
    }

    /**
     * Dictionary completions whose beginning is one edit from the typed prefix. Prefix lookups
     * are generated from the edit variants and resolved against the sorted dictionary index.
     */
    fun prefixTypoCompletions(prefix: String, limit: Int = 8): List<String> {
        val p = prefix.lowercase()
        if (p.length < 4 || p.length > 20 || limit <= 0) return emptyList()
        val variants = LinkedHashSet<String>()
        for (i in p.indices) {
            variants.add(p.removeRange(i, i + 1))
            for (ch in 'a'..'z') {
                if (ch != p[i]) variants.add(p.replaceRange(i, i + 1, ch.toString()))
                variants.add(p.substring(0, i) + ch + p.substring(i))
            }
        }
        for (i in 0 until p.lastIndex) {
            if (p[i] != p[i + 1]) {
                variants.add(p.replaceRange(i, i + 2, "${p[i + 1]}${p[i]}"))
            }
        }

        val candidates = HashSet<Int>()
        for (variant in variants) {
            var lo = 0
            var hi = sortedWords.size
            while (lo < hi) {
                val mid = (lo + hi) ushr 1
                if (sortedWords[mid] < variant) lo = mid + 1 else hi = mid
            }
            var index = lo
            while (index < sortedWords.size && sortedWords[index].startsWith(variant)) {
                val word = sortedWords[index]
                val rank = rankByWord[word]
                if (rank != null && targetable[rank] && word.length >= p.length &&
                    !word.startsWith(p) && isOneEditPrefixMatch(p, word)) {
                    candidates.add(rank)
                }
                index++
            }
        }
        return candidates.asSequence()
            .sorted()
            .take(limit)
            .map { words[it] }
            .toList()
    }

    fun isOneEditPrefixMatch(prefix: String, candidate: String): Boolean {
        val p = prefix.lowercase()
        val word = candidate.lowercase()
        if (p.length < 4 || word.length < p.length || word.startsWith(p)) return false
        val low = maxOf(1, p.length - 1)
        val high = minOf(word.length, p.length + 1)
        for (length in low..high) {
            if (editDistanceAtMostOne(p, word.substring(0, length))) return true
        }
        return false
    }

    private fun editDistanceAtMostOne(a: String, b: String): Boolean {
        if (kotlin.math.abs(a.length - b.length) > 1) return false
        if (a.length == b.length) {
            val mismatches = a.indices.filter { a[it] != b[it] }
            if (mismatches.size == 2 && mismatches[1] == mismatches[0] + 1 &&
                a[mismatches[0]] == b[mismatches[1]] && a[mismatches[1]] == b[mismatches[0]]) return true
        }
        var i = 0
        var j = 0
        var edits = 0
        while (i < a.length && j < b.length) {
            if (a[i] == b[j]) {
                i++
                j++
            } else {
                if (++edits > 1) return false
                when {
                    a.length > b.length -> i++
                    b.length > a.length -> j++
                    else -> { i++; j++ }
                }
            }
        }
        if (i < a.length || j < b.length) edits++
        return edits == 1
    }

    /** True when some longer dictionary word starts with [prefix] (it may still be typed out). */
    fun isPrefixOfLongerWord(prefix: String): Boolean {
        val p = prefix.lowercase()
        if (p.isEmpty()) return false
        var lo = 0
        var hi = sortedWords.size
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if (sortedWords[mid] < p) lo = mid + 1 else hi = mid
        }
        var idx = lo
        while (idx < sortedWords.size && sortedWords[idx].startsWith(p)) {
            if (sortedWords[idx] != p) return true
            idx++
        }
        return false
    }

    fun candidates(raw: String, limit: Int = 5): List<Candidate> {
        val lower = raw.lowercase()
        if (lower.length < 2 || lower.length >= 30 || !lower.all { it in 'a'..'z' }) return emptyList()
        val a = lower.toByteArray(Charsets.US_ASCII)
        val maxCost = if (a.size <= 4) 1.0 else 2.0
        val maxBits = if (a.size <= 4) 2 else 4
        val aMask = letterMask(a)
        val found = ArrayList<Candidate>()
        for (length in maxOf(1, a.size - 2)..minOf(32, a.size + 2)) {
            for (idx in indicesByLength[length]) {
                if (!targetable[idx] || Integer.bitCount(aMask xor masks[idx]) > maxBits) continue
                val b = bytes[idx]
                if (b.contentEquals(a)) continue
                val d = weightedDistance(a, b)
                if (d > maxCost) continue
                found.add(Candidate(words[idx], d, idx, d + 0.12 * ln(idx + 1.0)))
            }
        }
        found.sortBy { it.score }
        return found.take(limit)
    }

    /** Best correction and whether it is safe to apply automatically (clear winner, close match). */
    fun bestCorrection(raw: String): Best? {
        val found = candidates(raw, 3)
        val best = found.firstOrNull() ?: return null
        val margin = if (found.size > 1) found[1].score - best.score else 1.0
        var confident = margin >= 0.2
        if (raw.length <= 3) confident = confident && best.distance <= 0.6 && best.rank < 3000
        if (best.rank > 20000 && best.distance > 0.6) confident = false
        return Best(best.word, confident, best.distance, best.rank, margin)
    }

    companion object {
        private val keyCoords: Map<Byte, Pair<Double, Double>> = run {
            val rows = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
            val offsets = listOf(0.0, 0.4, 1.0)
            val map = HashMap<Byte, Pair<Double, Double>>()
            rows.forEachIndexed { r, row ->
                row.forEachIndexed { i, ch -> map[ch.code.toByte()] = Pair(i + offsets[r], r.toDouble()) }
            }
            map
        }

        private fun letterMask(b: ByteArray): Int {
            var m = 0
            for (c in b) {
                val v = c.toInt() - 97
                if (v in 0..25) m = m or (1 shl v)
            }
            return m
        }

        private fun substitutionCost(x: Byte, y: Byte): Double {
            val c1 = keyCoords[x]
            val c2 = keyCoords[y]
            return if (c1 != null && c2 != null && hypot(c1.first - c2.first, c1.second - c2.second) <= 1.25) 0.7 else 1.0
        }

        /**
         * Weighted optimal-string-alignment distance. Cheap edits: swapped neighbours (0.6), a letter
         * moved two places (0.9), doubled-letter slips (0.5), neighbouring-key substitutions (0.7).
         * Changing the first letter costs 0.3 extra because people rarely mistype it.
         */
        fun weightedDistance(a: ByteArray, b: ByteArray): Double {
            val n = a.size
            val m = b.size
            if (n == 0) return m.toDouble()
            if (m == 0) return n.toDouble()
            val w = m + 1
            val dp = DoubleArray((n + 1) * w)
            for (i in 0..n) dp[i * w] = i.toDouble()
            for (j in 0..m) dp[j] = j.toDouble()
            for (i in 1..n) {
                for (j in 1..m) {
                    var best = dp[(i - 1) * w + j - 1] + (if (a[i - 1] == b[j - 1]) 0.0 else substitutionCost(a[i - 1], b[j - 1]))
                    val del = if (i >= 2 && a[i - 1] == a[i - 2]) 0.5 else 1.0
                    val ins = if (j >= 2 && b[j - 1] == b[j - 2]) 0.5 else 1.0
                    best = min(best, min(dp[(i - 1) * w + j] + del, dp[i * w + j - 1] + ins))
                    if (i >= 2 && j >= 2 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] && a[i - 1] != a[i - 2]) {
                        best = min(best, dp[(i - 2) * w + j - 2] + 0.6)
                    }
                    if (i >= 3 && j >= 3) {
                        val x = a[i - 3]
                        val y = a[i - 2]
                        val z = a[i - 1]
                        val movedRight = b[j - 3] == y && b[j - 2] == z && b[j - 1] == x
                        val movedLeft = b[j - 3] == z && b[j - 2] == x && b[j - 1] == y
                        if ((movedRight || movedLeft) && !(x == y && y == z)) {
                            best = min(best, dp[(i - 3) * w + j - 3] + 0.9)
                        }
                    }
                    dp[i * w + j] = best
                }
            }
            var result = dp[n * w + m]
            if (a[0] != b[0] && !(n >= 2 && m >= 2 && a[0] == b[1] && a[1] == b[0])) result += 0.3
            return result
        }

        fun load(context: Context): TypoCorrector = try {
            context.assets.open("en_words_freq.txt").bufferedReader().use { TypoCorrector(it.readLines()) }
        } catch (_: Exception) {
            TypoCorrector(emptyList())
        }
    }

    // v1.32: learned corruptions of dictionary words
    private fun editDistance(a: ByteArray, b: ByteArray): Int {
        if (a.isEmpty()) return b.size
        if (b.isEmpty()) return a.size
        var prev = IntArray(b.size + 1) { it }
        for (i in 1..a.size) {
            val cur = IntArray(b.size + 1)
            cur[0] = i
            for (j in 1..b.size) {
                cur[j] = minOf(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + if (a[i - 1] == b[j - 1]) 0 else 1)
            }
            prev = cur
        }
        return prev[b.size]
    }

    private fun similarity(a: ByteArray, b: ByteArray): Double {
        if (a.isEmpty() || b.isEmpty()) return 0.0
        var prev = IntArray(b.size + 1)
        for (i in 1..a.size) {
            val cur = IntArray(b.size + 1)
            for (j in 1..b.size) {
                cur[j] = if (a[i - 1] == b[j - 1]) prev[j - 1] + 1 else maxOf(prev[j], cur[j - 1])
            }
            prev = cur
        }
        return 2.0 * prev[b.size] / (a.size + b.size)
    }

    private fun rankOfBytes(b: ByteArray): Int? = rankByWord[String(b, Charsets.US_ASCII)]

    private fun stemInDictionary(stem: ByteArray): Boolean {
        if (stem.size < 3) return false
        val cands = ArrayList<ByteArray>()
        cands.add(stem)
        cands.add(stem + byteArrayOf('e'.code.toByte()))
        if (stem.size > 2 && stem[stem.size - 1] == stem[stem.size - 2]) cands.add(stem.copyOf(stem.size - 1))
        if (stem.last() == 'i'.code.toByte()) cands.add(stem.copyOf(stem.size - 1) + byteArrayOf('y'.code.toByte()))
        return cands.any { c -> val r = rankOfBytes(c); r != null && r < 30000 }
    }

    fun isInflectionOrCompound(word: String): Boolean {
        val w = word.lowercase().toByteArray(Charsets.US_ASCII)
        val suffixes = listOf("s", "es", "d", "ed", "ing", "er", "ers", "ly", "ion", "ions", "al", "able", "ings", "ment", "y", "ies", "est", "ness", "ful", "less", "or", "ist", "ive")
        for (suf in suffixes) {
            val sb = suf.toByteArray(Charsets.US_ASCII)
            if (w.size - sb.size >= 3 && w.size > sb.size && w.copyOfRange(w.size - sb.size, w.size).contentEquals(sb) &&
                stemInDictionary(w.copyOf(w.size - sb.size))) return true
        }
        if (w.size >= 6) {
            for (k in 3..(w.size - 3)) {
                val ra = rankOfBytes(w.copyOfRange(0, k))
                val rb = rankOfBytes(w.copyOfRange(k, w.size))
                if (ra != null && rb != null && ra < 20000 && rb < 20000) return true
            }
        }
        return false
    }

    /** v1.32: non-dictionary word that is an edit-distance 2-3 corruption of a frequent dictionary word. */
    fun isCorruptionOfDictionaryWord(raw: String): Boolean {
        val w = raw.lowercase().toByteArray(Charsets.US_ASCII)
        if (w.size < 7 || w.size >= 30) return false
        if (isInflectionOrCompound(raw)) return false
        val mask = letterMask(w)
        for (length in maxOf(1, w.size - 2)..minOf(32, w.size + 2)) {
            for (idx in indicesByLength[length]) {
                if (idx >= 25000 || !targetable[idx]) continue
                val b = bytes[idx]
                if (b.size < 3 || b[0] != w[0] || b[1] != w[1] || b[b.size - 1] != w[w.size - 1]) continue
                if (Integer.bitCount(mask xor masks[idx]) > 6) continue
                val d = editDistance(w, b)
                if (d < 2 || d > 3) continue
                if (similarity(w, b) >= 0.75) return true
            }
        }
        return false
    }
}

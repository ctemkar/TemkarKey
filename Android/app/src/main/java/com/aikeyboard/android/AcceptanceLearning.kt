package com.aikeyboard.android

import kotlin.math.ln
import kotlin.math.min

/**
 * Pure-Kotlin mirror of the Swift acceptance-learning rules
 * (Sources/PersonalHistoryStore.swift), kept Android-free so JVM unit
 * tests can cover it without a device or SQLite.
 *
 * Three-way rule: typed text and single-word completions are authored
 * history; a tapped multi-word generated phrase is only an acceptance
 * signal (accepted_phrases), never authored history.
 */
object AcceptanceLearning {
    enum class Signal { AUTHORED, ACCEPTANCE_ONLY }

    fun classify(selected: String): Signal =
        if (selected.trim().contains(' ')) Signal.ACCEPTANCE_ONLY else Signal.AUTHORED

    fun contextTokens(context: String): List<String> =
        context.lowercase().map { if (it.isLetterOrDigit() || it == '\'') it else ' ' }.joinToString("").split(' ').filter { it.isNotEmpty() }

    /** Last up-to-three context tokens, as in Swift acceptanceContextKey. */
    fun contextKey(context: String): String = contextTokens(context).takeLast(3).joinToString(" ")

    /** Swift acceptanceBoostValue: capped, log-scaled; suffix matches count half. */
    fun boostValue(count: Int, exactContext: Boolean): Double {
        if (count <= 0) return 0.0
        val capped = min(30.0, 10.0 * (ln(1.0 + min(count, 20)) / ln(2.0)))
        return if (exactContext) capped else capped / 2.0
    }

    /** Stored acceptance count cap (Swift: MIN(count + 1, 20)). */
    fun nextCount(current: Int): Int = min(current + 1, 20)

    /**
     * Stable re-rank: base order is worth 10 points per position, so the
     * capped boost (max 30) can lift a phrase at most three places and
     * equal scores keep their original order.
     */
    fun stableRank(candidates: List<String>, boost: (String) -> Double): List<String> =
        candidates.withIndex()
            .sortedWith(compareByDescending<IndexedValue<String>> {
                (candidates.size - it.index) * 10.0 + boost(it.value)
            }.thenBy { it.index })
            .map { it.value }
}

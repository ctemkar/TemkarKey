package com.aikeyboard.android

/** Mirrors SentenceCapitalization in Sources/PredictorEngine.swift (v1.66).
 * context = text before cursor; null = host would not reveal it, then
 * fallbackContext (typed by this keyboard in this field) decides. */
object SentenceCapitalization {
    private val abbreviations = setOf("dr","mr","mrs","ms","prof","sr","jr","st","vs","etc","e.g","i.e","a.m","p.m","u.s","u.k","u.s.a","approx","dept","fig","figs","no","vol","pp","ed","al","inc","ltd","co","jan","feb","mar","apr","jun","jul","aug","sep","sept","oct","nov","dec","ph.d","m.d","b.a","m.a")
    fun isURLOrEmail(word: String): Boolean {
        val w = word.lowercase()
        if (w.contains("@") || w.contains("://") || w.startsWith("www.")) return true
        if (!w.contains(" ") && w.contains(".")) {
            val tld = w.substringAfterLast("."); val host = w.substringBeforeLast(".")
            if (tld.length in 2..24 && tld.all { it.isLetter() } &&
                host.any { it.isLetterOrDigit() } &&
                host.all { it.isLetterOrDigit() || it == '-' || it == '.' }) return true
        }
        return false
    }
    fun shouldCapitalize(context: String?, fallbackContext: String = "", isSecure: Boolean = false, userSuppressed: Boolean = false, requireSeparator: Boolean = true): Boolean {
        if (isSecure || userSuppressed) return false
        val ctx = context ?: fallbackContext
        if (ctx.isEmpty()) return true
        val token = ctx.split(Regex("\\s+")).lastOrNull() ?: ""
        val endsSpace = ctx.lastOrNull()?.isWhitespace() ?: false
        if (!endsSpace && (token.contains("@") || token.contains("://"))) return false
        val noTrail = ctx.trimEnd(' ', '\t')
        if (noTrail.endsWith("\n") || noTrail.endsWith("\r")) return true
        if (ctx.all { it == ' ' || it == '\t' }) return true
        val hadSep = ctx.lastOrNull()?.let { it == ' ' || it == '\t' } ?: false
        var t = ctx.trim(' ', '\t')
        while (t.isNotEmpty() && t.last() in "\"'”’)]}>") t = t.dropLast(1)
        val last = t.lastOrNull() ?: return false
        if (last !in ".!?") return false
        if (requireSeparator && !hadSep) return false
        if (last == '.') {
            if (t.endsWith("..")) return true
            val raw = t.dropLast(1).split(Regex("\\s+")).lastOrNull() ?: ""
            val cleaned = raw.trim('"', '\'', '“', '‘', '(', '[', '{', '<')
            if (cleaned.lowercase() in abbreviations) return false
            if (cleaned.length == 1 && cleaned[0].isLetter()) return false
            if (cleaned.lastOrNull()?.isDigit() == true) return false
            if (cleaned.contains(".")) return false
        }
        return true
    }
    fun transformed(word: String, context: String?, fallbackContext: String = "", isSecure: Boolean = false, userSuppressed: Boolean = false): String {
        if (isSecure || userSuppressed || word.isEmpty()) return word
        val lower = word.lowercase()
        if (lower == "i" || lower.startsWith("i'")) return if (isURLOrEmail(word)) word else "I" + word.drop(1)
        if (!shouldCapitalize(context, fallbackContext, isSecure, userSuppressed, requireSeparator = false)) return word
        if (isURLOrEmail(word)) return word
        val first = word.first()
        if (!first.isLowerCase()) return word
        if (word.drop(1).any { it.isUpperCase() }) return word
        return first.uppercaseChar() + word.drop(1)
    }
}

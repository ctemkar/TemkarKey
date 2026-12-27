package com.aikeyboard.android

internal object PunctuationSpacing {
    fun replacement(typed: String, hasAutoSpace: Boolean, before: String, after: String): String? {
        if (!hasAutoSpace || !before.endsWith(" ") || typed.length != 1 || typed[0] !in "?.,!;:%)]") return null
        val nextIsSeparator = after.firstOrNull()?.let { it.isWhitespace() || it in "?.,!;:%)]" } == true
        val trailing = if (typed[0] in ".!?" && !nextIsSeparator) " " else ""
        return typed + trailing
    }
}

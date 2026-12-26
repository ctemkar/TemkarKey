package com.aikeyboard.android

internal fun greetingStarters(hour: Int, hasContext: Boolean, secure: Boolean): List<String> {
    if (hasContext || secure) return emptyList()
    val greeting = when {
        hour < 12 -> "Good morning"
        hour < 17 -> "Good afternoon"
        else -> "Good evening"
    }
    return listOf(greeting, "Hello", "Hi", "How are you?", "Hey")
}

/** 1.7: replies that answer the other person's latest message. */
object ReplyComposer {
    private val replyChrome = setOf("message", "imessage", "send", "search", "type a message", "write a message",
        "text message", "reply", "today", "yesterday", "delivered", "read", "seen", "online", "typing", "typing…", "typing...",
        "chat", "chats", "calls", "status", "new message", "edited", "sent", "back", "done", "cancel", "more", "info")

    fun latestIncomingMessage(context: String, ownRecent: List<String> = emptyList(), typed: String = ""): String? {
        val cands = ArrayList<String>()
        for (rawLine in context.split('\n')) {
            var line = rawLine.trim()
            if (line.startsWith("[") && line.endsWith("]")) line = line.substring(1, line.length - 1)
            if (line.isEmpty()) continue
            val vis = line.indexOf("Visible: ")
            if (vis >= 0) { cands.addAll(line.substring(vis + 9).split(" | ")); continue }
            val head = line.substringBefore(':', missingDelimiterValue = "")
            if (head in listOf("App", "Window", "Field", "Focused", "Time", "Timezone", "Visible")) continue
            cands.add(line)
        }
        val own = (ownRecent + listOf(typed)).map { it.lowercase().trim() }.filter { it.isNotEmpty() }.toSet()
        for (index in cands.indices.reversed()) {
            var t = cands[index].trim()
            val label = t.lowercase()
            if (t.isEmpty() || label.startsWith("me:") || label.startsWith("you:") ||
                listOf("translator:", "translation:", "en:", "english:").any { label.startsWith(it) }) continue
            if (label.startsWith("them:") && index + 1 < cands.size) {
                val next = cands[index + 1].trim()
                val marker = listOf("translator:", "translation:", "en:", "english:")
                    .firstOrNull { next.lowercase().startsWith(it) }
                if (marker != null) {
                    val translation = next.drop(marker.length).trim()
                    if (translation.isNotEmpty()) t = translation
                }
            }
            val colon = t.indexOf(':')
            if (colon in 1..30) {
                val name = t.substring(0, colon); val rest = t.substring(colon + 1).trim()
                if (rest.isNotEmpty() && name.split(' ').size <= 3 && name.none { it.isDigit() }) t = rest
            }
            val low = t.lowercase()
            if (low in own || low in replyChrome) continue
            if (t.none { it.isLetter() }) continue
            val words = t.split(' ').filter { it.isNotEmpty() }.size
            if (words < 2 && !t.endsWith("?") && low.trim { !it.isLetter() } !in setOf("thanks", "thx", "hi", "hello", "hey", "congrats")) continue
            if (t.length > 300) t = t.takeLast(300)
            return t
        }
        return null
    }

    fun replyContinuation(reply: String, typed: String): String? {
        val t = typed.lowercase().trim()
        if (t.isEmpty()) return reply
        fun norm(s: String) = s.lowercase().filter { it.isLetter() || it.isDigit() || it == ' ' || it == '\'' }
        val rn = norm(reply); val tn = norm(t).trim()
        if (tn.isEmpty() || !rn.startsWith(tn) || rn.length <= tn.length + 1) return null
        val need = tn.count { it.isLetter() || it.isDigit() }
        var seen = 0; var i = 0
        while (i < reply.length && seen < need) { if (reply[i].isLetter() || reply[i].isDigit()) seen++; i++ }
        // v1.28: he finished a word ("I ") but the reply continues inside a word ("It's okay"):
        // the rest would be a broken fragment ("t's okay"). Only continue at a word boundary.
        if (typed.lastOrNull()?.isWhitespace() == true && i > 0 && i < reply.length) {
            fun inWord(ch: Char) = ch.isLetter() || ch.isDigit() || ch == '\'' || ch == '\u2019'
            if (inWord(reply[i - 1]) && inWord(reply[i])) return null
        }
        val rest = reply.substring(i).trimStart(',', ' ')
        if (typed.lastOrNull()?.isLetter() == true && i < reply.length && reply[i].isLetter()) return null
        if (rest.startsWith("'") || rest.startsWith("’")) return null
        return rest.ifEmpty { null }
    }

    private fun flipPronouns(s: String): String {
        val map = mapOf("me" to "you", "my" to "your", "mine" to "yours", "myself" to "yourself", "i" to "you", "i'm" to "you're",
            "you" to "me", "your" to "my", "yours" to "mine", "yourself" to "myself", "us" to "you", "our" to "your")
        return s.split(' ').joinToString(" ") { w ->
            val core = w.trim { !it.isLetter() && it != '\'' }
            val m = map[core.lowercase()]
            if (m != null) m + w.drop(core.length) else w
        }
    }

    private fun timeIn(low: String): String? {
        Regex("""\b(at |by |around )\d{1,2}(:\d{2})?\s?(am|pm)?\b|\b\d{1,2}:\d{2}\s?(am|pm)?\b|\b\d{1,2}\s?(am|pm)\b""").find(low)?.value?.trim()?.let { raw ->
            var s = raw
            for (p in listOf("at ", "by ", "around ")) if (s.startsWith(p)) s = s.drop(p.length)
            if (s.any { it.isDigit() }) return s
        }
        for (w in listOf("tonight", "tomorrow", "today", "this evening", "this afternoon", "this morning", "this weekend", "next week", "now", "later"))
            if (w in low) return w
        return null
    }

    fun replySuggestions(store: PersonalHistoryStore?, message: String, limit: Int = 3): List<String> {
        val m = message.trim(); if (m.isEmpty()) return emptyList()
        val low = m.lowercase().replace('’', '\'')
        val words = Regex("""[a-z0-9']+""").findAll(low).map { it.value }.toList()
        val first = words.firstOrNull().orEmpty()
        val isQ = '?' in m
        val time = timeIn(low)
        fun has(xs: List<String>) = xs.any { Regex("[^a-z0-9']" + Regex.escape(it) + "[^a-z0-9']").containsMatchIn(" " + low + " ") } // word-boundary: "this" is not "hi", "Thanksgiving" is not "thanks"
        fun requestVP(): String? {
            for (l in listOf("can you please ", "could you please ", "would you please ", "can you ", "could you ", "would you ", "will you ", "please ", "can u ", "pls ")) {
                val i = low.indexOf(l); if (i < 0) continue
                var vp = m.substring(i + l.length).trim('?', '!', '.', ' ').replace(" please", "")
                val n = vp.split(' ').filter { it.isNotEmpty() }.size
                if (n in 1..7) return flipPronouns(vp)
            }
            return null
        }
        val out: List<String> = when {             has(listOf("passed away", "sorry for your loss", "sorry to hear", "condolences", "funeral")) && !isQ -> listOf("I'm so sorry to hear that", "I'm very sorry for your loss", "Please take care — I'm here if you need anything")
            has(listOf("thanks", "thank you", "thank", "thx", "appreciate it")) && !isQ -> listOf("You're welcome!", "Anytime!", "No problem")
            has(listOf("like other people", "everyone else is doing", "other people are doing well")) && !isQ -> listOf("Don't compare yourself to them", "You're doing well in your own way", "What do you wish was different?")
            has(listOf("birthday")) && !isQ -> listOf("Thank you so much!", "Thanks a lot!", "Thank you!")
            has(listOf("congrats", "congratulations", "great news", "i got the", "we won", "passed", "got promoted")) && !isQ -> listOf("Congrats! That's great", "Awesome news!", "So happy for you")
            has(listOf("sorry", "apologies", "apologize", "apologise", "apologizing")) && !isQ -> listOf("No worries!", "It's okay", "Don't worry about it")
            has(listOf("sick", "not feeling well", "unwell", "in hospital", "fever")) && !isQ -> listOf("Oh no, hope you feel better soon", "Take care and rest", "Get well soon!")
            has(listOf("how are you", "how r u", "how's it going", "how are things", "how have you been", "what's up", "whats up")) ->
                listOf("I'm good, thanks! How about you?", "Doing well, thanks", "All good here")
            has(listOf("what do you think", "thoughts on", "how does it look", "how do you like", "any feedback")) ->
                listOf("Looks good to me", "I like it", "Let me take a closer look")
            isQ && low.startsWith("how") && has(listOf("going", "coming along", "progress")) ->
                listOf("It's going well, thanks!", "Pretty good so far", "Slowly, but getting there")
            Regex("""how('s| was| did| is) (your |the )?([a-z]+)""").containsMatchIn(low) -> {
                val r = Regex("""how('s| was| did| is) (your |the )?([a-z]+)""").find(low)!!
                val parts = r.value.replace("how's", "how is").split(' ')
                val noun = parts.last()
                val thing = if (noun in listOf("it", "go", "that", "everything")) "It" else if ("your" in parts || "the" in parts) "The $noun" else "It"
                val verb = if ("is" in parts) "is" else "was"
                listOf("$thing $verb great, thanks!", "Really good, thanks for asking", if (thing == "It") "Not bad at all" else "Pretty good, a bit tiring")
            }
            has(listOf("are you free", "r u free", "are you available", "you free", "free for a call", "free to talk", "can we talk", "can we call", "can we meet", "call at", "meet at", "join a call", "hop on a call", "quick call")) -> {
                val at = time?.let { if (it.firstOrNull()?.isDigit() == true) " at $it" else " $it" }.orEmpty()
                listOf(if (time != null) "Yes, $time works for me" else "Yes, I'm free", "Can we do a bit later?", "Sorry, I can't$at")
            }
            requestVP() != null -> {
                val vp = requestVP()!!
                listOf("Sure, I'll $vp", "Yes, will do", if (time != null) "Not ${if (time.firstOrNull()?.isDigit() == true) "at $time" else time}, maybe tomorrow?" else "Give me a bit, I'll check")
            }
            isQ && (low.startsWith("when") || first == "when" || low.startsWith("what time")) ->
                listOf("Probably later today", "Let me check and tell you", "Tomorrow, I think")
            isQ && first == "where" -> listOf("I'm around — what's up?", "Not sure yet, I'll let you know", "I'll send you the location")
            isQ && first == "did" -> listOf("Yes, I did", "Not yet", "Let me check"); isQ && first == "have" -> listOf("Yes, I have", "Not yet", "Let me check"); isQ && first == "has" -> listOf("Yes, it has", "Not yet", "Let me check"); isQ && (low.startsWith("do you want") || low.startsWith("would you like") || low.startsWith("want to") || low.startsWith("wanna") || low.startsWith("shall we")) ->
                listOf("Yes, sounds good", "Maybe later", "Not really, thanks")
            isQ && first in listOf("is", "are", "was", "were", "do", "does", "will", "would", "can", "could", "should", "have", "has") ->
                when {
                    words.getOrNull(1) == "you" && first == "are" -> listOf("Yes, I am", "Not yet", "Not sure yet")
                    words.getOrNull(1) == "you" && first == "do" -> listOf("Yes, I do", "No, I don't", "Not sure")
                    words.getOrNull(1) == "you" && first == "will" -> listOf("Yes, I will", "I'll try", "Probably not")
                    else -> listOf("Yes", "No, not yet", "Not sure, let me check")
                }
            isQ && first in listOf("what", "which", "who", "why", "how") -> listOf("Let me check and get back to you", "Not sure yet", "Good question, I'll find out")
            isQ -> listOf("Yes", "Not sure, let me check", "I'll let you know")
            has(listOf("hi", "hello", "hey", "good morning", "good evening", "good afternoon")) && words.size <= 4 -> {
                val g = when { "morning" in low -> "Good morning!"; "evening" in low -> "Good evening!"; else -> "Hi!" }
                listOf("$g How are you?", "Hey!", "Hi, what's up?")
            }
            has(listOf("see you", "bye", "good night", "talk later", "ttyl")) -> listOf("See you!", "Bye, take care", "Talk soon")
            has(listOf("not working", "doesn't work", "broken", "issue", "problem", "bug", "failing", "failed")) && !isQ ->
                listOf("I'll look into it", "Can you send a screenshot?", "On it")
            has(listOf("i will", "i'll", "going to", "gonna", "planning to", "need to", "have to")) && !isQ ->
                listOf("Ok, let me know", "How long will it take?", "Sounds good")
            has(listOf("done", "finished", "shipped", "deployed", "uploaded", "merged")) && !isQ ->
                listOf("Great, thanks", "I'll check it", "Ok")
            else -> listOf("Sounds good", "Got it, thanks", "Okay, noted")
        }
        return styleReplies(store, out).take(limit)
    }

    private fun styleReplies(store: PersonalHistoryStore?, rs: List<String>): List<String> {
        val mine = store?.recentStyleSnippets(200) ?: emptyList()
        var out = rs
        if (mine.size >= 10) {
            val bangs = mine.count { it.endsWith("!") }
            if (bangs * 10 < mine.size) out = out.map { if (it.endsWith("!")) it.dropLast(1) else it }
        }
        val seen = HashSet<String>()
        return out.filter { it.isNotEmpty() && seen.add(it.lowercase()) }
    }
}

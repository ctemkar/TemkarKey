package com.aikeyboard.android

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.ByteArrayOutputStream
import java.util.zip.Inflater
import kotlin.math.hypot
import kotlin.math.min

// Captured-context words ranked by salience, not dictionary frequency:
// recent, quoted/copy lines, imperatives, questions and names score
// highest. Common words ("done", "thanks") are not filtered out.
fun salientContextScores(context: String): List<Pair<String, Double>> {
    if (context.isBlank()) return emptyList()
    val quoted = HashSet<String>()
    for (pair in listOf('"' to '"', '\u201c' to '\u201d', '`' to '`')) {
        var i = 0
        while (true) {
            val a = context.indexOf(pair.first, i); if (a < 0) break
            val b = context.indexOf(pair.second, a + 1); if (b < 0) break
            context.substring(a + 1, b).lowercase().split(Regex("[^a-z]+"))
                .filter { it.isNotEmpty() }.forEach { quoted.add(it) }
            i = b + 1
        }
    }
    val stop = setOf("the","a","an","and","or","but","if","then","of","at","by","for","with","about","into","after","over","between","out","before","under","is","are","was","were","be","been","have","has","had","will","would","should","can","could","may","might","must","i","you","he","she","it","we","they","me","him","her","us","them","my","your","his","its","our","their","this","that","these","those","am","as","in","on","to","from","so","than","too","very","just","not")
    val imperatives = setOf("tell","say","write","type","send","reply","answer","confirm","check","please","ask","call","text","email","share","copy","paste","quote","note","remember","try","make","give","show","read","look","keep","add","remove","update","fix","run","open","close","start","stop","wait","let","use","take","put","set","get","bring","find","help")
    data class Tok(val raw: String, val word: String, val sentence: Int, val first: Boolean)
    val toks = mutableListOf<Tok>(); var sentence = 0; var first = true
    val terminators = HashMap<Int, Char>(); val cur = StringBuilder()
    fun flush() { if (cur.isNotEmpty()) { val r = cur.toString(); toks.add(Tok(r, r.lowercase(), sentence, first)); first = false; cur.setLength(0) } }
    for (ch in context) {
        if (ch.isLetter() || (ch == '\'' && cur.isNotEmpty())) cur.append(ch) else {
            flush()
            if (ch == '.' || ch == '!' || ch == '?' || ch == '\n' || ch == '|') { terminators[sentence] = ch; sentence++; first = true }
        }
    }
    flush()
    if (toks.isEmpty()) return emptyList()
    val lastSentence = toks.maxOf { it.sentence }
    val firstWord = HashMap<Int, String>()
    for (t in toks) firstWord.putIfAbsent(t.sentence, t.word)
    val best = HashMap<String, Double>(); val lastPos = HashMap<String, Int>(); val counts = HashMap<String, Int>()
    for ((idx, t) in toks.withIndex()) {
        val w = t.word.trim('\'')
        if (w.length < 2 || stop.contains(w)) continue
        var score = 2.0 * (idx + 1) / toks.size
        val segDist = lastSentence - t.sentence; if (segDist in 0..4) score += doubleArrayOf(1.5,0.9,0.55,0.35,0.2)[segDist]
        if (terminators[t.sentence] == '?') score += 1.0
        val fw = firstWord[t.sentence]
        if (fw != null && imperatives.contains(fw)) score += if (t.first) 0.5 else 2.0
        if (quoted.contains(w)) score += 3.0
        val directiveVerbs = setOf("tell","say","reply","respond","answer","send","type","write"); if (idx > 0 && toks.subList(maxOf(0,idx-4),idx).any { it.sentence == t.sentence && it.word in directiveVerbs }) score = maxOf(score, 4.8)
            if (!t.first && t.raw.first().isUpperCase()) score += 1.5
        if (t.raw.length > 2 && t.raw == t.raw.uppercase()) score += 0.5
        counts[w] = (counts[w] ?: 0) + 1; lastPos[w] = idx
        if (score > (best[w] ?: -1.0)) best[w] = score
    }
    return best.entries.map { it.key to (it.value + minOf(0.9, 0.3 * maxOf(0, (counts[it.key] ?: 1) - 1))) }
        .sortedWith(compareByDescending<Pair<String, Double>> { it.second }.thenByDescending { lastPos[it.first] ?: 0 })
}

fun contextWordMatches(prefix: String, conversationContext: String, limit: Int = 4): List<String> {
    val lower = prefix.lowercase()
    if (conversationContext.isBlank()) return emptyList()
    if (lower.isEmpty()) return salientContextScores(conversationContext).take(limit).map { it.first }
    return salientContextScores(conversationContext)
        .filter { it.first.startsWith(lower) && it.first != lower }
        .take(limit).map { it.first }
}

class PersonalHistoryStore private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, "history.db", null, 1) {

    private val appContext = context.applicationContext

    private val uncensoredDictionary: List<String> by lazy {
        loadUncensoredDictionary(appContext)
    }

    companion object {
        private val starterSentences = listOf(
            "I am heading to the office now.",
            "On my way there soon.",
            "Let me know when you are free.",
            "Let me know if you need anything else.",
            "Thanks, sounds good to me!",
            "I'll check and get back to you.",
            "I'm on it, give me a few minutes.",
            "Can you share the latest status?",
            "What is the current status?",            "My WhatsApp number is",
            "Everything looks good on my end.",
            "I'll take a look right now.",
            "Sounds like a good plan.",
            "Sorry for the delay, checking now.",
            "Could you send me the details?",
            "Thank you for the update!"
        )

        @Volatile
        private var instance: PersonalHistoryStore? = null

        fun getInstance(context: Context): PersonalHistoryStore =
            instance ?: synchronized(this) {
                instance ?: PersonalHistoryStore(context).also { instance = it }
            }

        private fun loadUncensoredDictionary(context: Context): List<String> {
            return try {
                context.assets.open("uncensored_words.zlib").use { input ->
                    val compressed = input.readBytes()
                    val inflater = Inflater(true)
                    inflater.setInput(compressed)
                    val out = ByteArrayOutputStream()
                    val buffer = ByteArray(16384)
                    while (!inflater.finished()) {
                        val count = inflater.inflate(buffer)
                        if (count == 0 && inflater.needsInput()) break
                        out.write(buffer, 0, count)
                    }
                    inflater.end()
                    out.toString(Charsets.UTF_8.name()).split("\n").filter { it.isNotEmpty() }
                }
            } catch (_: Exception) {
                emptyList()
            }
        }

        private val commonEnglishWords = listOf(
            "the", "be", "to", "of", "and", "a", "in", "that", "have", "I",
            "it", "for", "not", "on", "with", "he", "as", "you", "do", "at",
            "this", "but", "his", "by", "from", "they", "we", "say", "her", "she",
            "or", "an", "will", "my", "one", "all", "would", "there", "their", "what",
            "so", "up", "out", "if", "about", "who", "get", "which", "go", "me",
            "when", "make", "can", "like", "time", "no", "just", "him", "know", "take",
            "people", "into", "year", "your", "good", "some", "could", "them", "see", "other",
            "than", "then", "now", "look", "only", "come", "its", "over", "think", "also",
            "back", "after", "use", "two", "how", "our", "work", "first", "well", "way",
            "even", "new", "want", "because", "any", "these", "give", "day", "most", "us",
            "is", "are", "was", "were", "been", "am", "has", "had", "did", "does",
            "hello", "hi", "hey", "bye", "baby", "thanks", "thank", "please", "sorry", "okay",
            "yes", "yeah", "nope", "maybe", "sure", "great", "nice", "cool", "love", "miss",
            "home", "house", "office", "room", "car", "phone", "call", "text", "message", "email",
            "today", "tomorrow", "tonight", "yesterday", "morning", "afternoon", "evening", "night", "week", "weekend",
            "soon", "later", "already", "still", "always", "never", "often", "sometimes", "usually", "really",
            "very", "much", "many", "more", "little", "few", "long", "short", "big", "small",
            "right", "left", "here", "where", "why", "who", "whose", "whom", "before", "during",
            "going", "coming", "heading", "leaving", "working", "doing", "making", "looking", "getting", "trying",
            "waiting", "eating", "drinking", "sleeping", "walking", "driving", "running", "talking", "meeting", "calling",
            "need", "help", "find", "tell", "ask", "feel", "try", "leave", "keep",
            "let", "begin", "seem", "talk", "turn", "start", "might", "show", "hear", "play",
            "run", "move", "live", "believe", "hold", "bring", "happen", "write", "provide", "sit",
            "stand", "lose", "pay", "meet", "include", "continue", "set", "learn", "change", "lead",
            "understand", "watch", "follow", "stop", "create", "speak", "read", "allow", "add", "spend",
            "grow", "open", "walk", "win", "offer", "remember", "consider", "appear", "buy", "wait",
            "serve", "die", "send", "expect", "build", "stay", "fall", "cut", "reach", "kill",
            "remain", "suggest", "raise", "pass", "sell", "require", "report", "decide", "pull", "dinner",
            "lunch", "breakfast", "coffee", "tea", "water", "food", "happy", "tired", "busy", "free",
            "ready", "done", "late", "early", "fine", "bad", "best", "better", "worse", "same",
            "different", "next", "last", "own", "able", "true", "false", "real", "full", "easy",
            "hard", "fast", "slow", "hot", "cold", "warm", "rain", "sun", "friend", "family",
            "status", "update", "check", "running", "server", "dashboard", "desk", "plan", "trade", "trades",
            "replied", "replies", "replying", "reply", "received", "responded", "returned", "reached",
            "reviewed", "removed", "reminded", "reported", "requested", "resolved", "checked", "updated",
            "tried", "started", "finished", "worked", "sent", "seen", "done", "gone", "taken", "given",
            "written", "spoken", "broken", "chosen", "known", "shown", "told", "said", "made", "found",
            "heard", "left", "kept", "felt", "paid", "met", "built", "bought", "brought", "thought",
            "forgot", "forget", "forgetting", "forgets", "forgotten", "forgive", "forgave", "forgiven",
            "remembered", "slept", "woke", "woken", "ate", "eaten", "drank", "drunk", "fell", "fallen",
            "wrote", "grew", "grown", "knew", "three", "through", "throw", "threw", "thrown", "drove", "driven", "stole", "stolen",
            "wore", "worn", "tore", "torn", "beat", "beaten", "hid", "hidden", "ran", "swam",
            "began", "begun", "sang", "sung", "rang", "rung", "shook", "shaken", "took", "gave",
            "came", "went", "got", "gotten", "sat", "stood", "understood", "lost", "won", "held",
            "led", "fed", "meant", "spent", "lent", "bent", "caught", "taught", "fought", "sought",
            "clear", "world", "word", "project", "beautiful", "beauty",
            "comfortable", "comfort", "important", "importance", "definitely", "definite", "spelling",
            "receive", "address", "separate", "occurred", "weird", "luck", "until"
        )

        private val commonEnglishWordSet: Set<String> by lazy {
            commonEnglishWords.map { it.lowercase() }.toSet()
        }

        private val commonTypoCorrections = mapOf(
            "teh" to "the",
            "tehe" to "the",
            "thx" to "thanks",
            "helo" to "hello",
            "recieve" to "receive",
            "adress" to "address",
            "adres" to "address",
            "seperate" to "separate",
            "occured" to "occurred",
            "wierd" to "weird",
            "definitly" to "definitely",
            "definately" to "definitely",
            "improtant" to "important",
            "beutiful" to "beautiful",
            "comforatble" to "comfortable",
            "speling" to "spelling",
            "wich" to "which",
            "tomorow" to "tomorrow",
            "tommorrow" to "tomorrow",
            "untill" to "until",
            "becuase" to "because",
            "beleive" to "believe",
            "freind" to "friend"
        )

        /** Apostrophe-less contractions; applied on commit, not while the word is being typed. */
        private val contractionFixes = mapOf(
            "dont" to "don't", "didnt" to "didn't", "doesnt" to "doesn't", "isnt" to "isn't", "wasnt" to "wasn't",
            "werent" to "weren't", "arent" to "aren't", "havent" to "haven't", "hasnt" to "hasn't", "hadnt" to "hadn't",
            "couldnt" to "couldn't", "shouldnt" to "shouldn't", "wouldnt" to "wouldn't", "cant" to "can't", "wont" to "won't",
            "im" to "I'm", "ive" to "I've", "youre" to "you're", "youve" to "you've", "youll" to "you'll",
            "theyre" to "they're", "theyve" to "they've", "thats" to "that's", "whats" to "what's", "theres" to "there's",
            "wheres" to "where's", "hows" to "how's", "aint" to "ain't", "wouldve" to "would've", "couldve" to "could've",
            "shouldve" to "should've", "alot" to "a lot"
        )

        /** Chat slang, tech words and common Hinglish that must never be "corrected". */
        private val protectedWords = setOf(
            "lol", "lmao", "omg", "btw", "idk", "tbh", "imo", "imho", "brb", "ttyl", "pls", "plz", "ok", "okay",
            "ya", "yea", "nah", "haha", "hahaha", "hehe", "hmm", "umm", "gonna", "wanna", "gotta", "kinda", "sorta",
            "dunno", "yep", "nope", "bro", "sis", "wifi", "app", "apps", "emoji", "ios", "android", "mac", "macbook",
            "iphone", "ipad", "google", "gmail", "whatsapp", "zoom", "uber", "grab", "ai", "api", "url", "http",
            "https", "www", "com", "github", "xcode", "gradle", "kotlin", "adb", "apk", "danang", "pattaya", "jomtien",
            "gemini", "chatgpt", "claude", "grok", "binance", "crypto",
            "kya", "hai", "hain", "nahi", "nahin", "haan", "acha", "accha", "achha", "theek", "thik", "kaise",
            "kaisa", "kaha", "kahan", "kab", "kyun", "kyu", "kuch", "bhi", "aur", "mein", "tum", "aap", "hum",
            "yaar", "bhai", "chalo", "abhi", "baad", "pehle", "karo", "karna", "kar", "raha", "rahi", "rahe",
            "gaya", "gayi", "hoga", "tha", "thi", "hoon", "mujhe", "tujhe", "kal", "aaj", "bas", "matlab", "sab",
            "wala", "wali", "toh", "phir", "kitna", "kitne", "kaun", "yeh", "woh", "bolo", "dekho", "samjha",
            "pata", "chahiye", "lekin", "sahi", "galat", "khana", "paani", "ghar", "dost"
        )

        val validTwoLetterWords = setOf(
            "a", "i", "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me",
            "my", "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we", "ya", "yo", "ah", "eh", "uh"
        )

        fun contextTokens(text: String): List<String> =
            text.lowercase().replace('’', '\'').split(Regex("[^\\p{L}\\p{N}']+")).filter { it.isNotEmpty() }

        private val pastParticipleAuxiliaries = setOf(
            "have", "has", "had", "haven't", "hasn't", "hadn't",
            "been", "was", "were", "being", "get", "got"
        )

        private val irregularParticiples = setOf(
            "been", "done", "gone", "seen", "sent", "taken", "given", "written",
            "spoken", "broken", "chosen", "known", "shown", "told", "said", "made",
            "found", "heard", "left", "kept", "felt", "paid", "met", "built",
            "bought", "brought", "thought", "caught", "taught", "read", "run"
        )

        private fun looksLikePastParticiple(word: String): Boolean {
            val lower = word.lowercase()
            return lower.endsWith("ed") || lower.endsWith("en") || irregularParticiples.contains(lower)
        }

        private val commonNextWordBigrams = mapOf(
            "quickly" to listOf("as", "and", "enough", "to"),
            "as" to listOf("possible", "soon", "well", "much", "long"),
            "possible" to listOf("to", "for", "and", "after"),
            "soon" to listOf("as", "after", "enough", "then"),
            "quite" to listOf("a", "well", "good", "sure"),
            "such" to listOf("a", "as", "an", "good"),
            "rather" to listOf("than", "not", "be"),
            "quick" to listOf("question", "call", "reply", "look"),
            "than" to listOf("i", "the", "ever", "you"),
            "whatever" to listOf("you", "happens", "is"),
            "sounds" to listOf("good", "great", "like"),
            "looking" to listOf("forward", "for", "at"),
            "forgot" to listOf("to", "where", "what", "about", "that", "my"),
            "forget" to listOf("to", "about", "what", "where", "that", "it"),
            "remember" to listOf("where", "what", "when", "that", "how", "if"),
            "where" to listOf("you", "we", "they", "it", "is", "are"),
            "what" to listOf("you", "happened", "time", "is", "are", "do"),
            "when" to listOf("you", "we", "it", "is", "are", "did"),
            "how" to listOf("you", "are", "much", "long", "many", "about"),
            "why" to listOf("you", "are", "did", "not", "is", "do"),
            "you" to listOf("are", "can", "want", "need", "will", "should"),
            "were" to listOf("you", "there", "going", "at", "in", "on"),
            "are" to listOf("going", "welcome", "ready", "still", "not", "free"),
            "to" to listOf("tell", "go", "be", "see", "get", "check"),
            "about" to listOf("it", "that", "the", "you", "this", "what"),
            "just" to listOf("forgot", "got", "wanted", "checked", "saw", "woke"),
            "want" to listOf("to", "you", "it", "some", "more", "this"),
            "need" to listOf("to", "you", "it", "some", "more", "help"),
            "going" to listOf("to", "home", "out", "now", "back", "there"),
            "have" to listOf("to", "you", "a", "some", "time", "it"),
            "did" to listOf("you", "not", "it", "we", "they", "that"),
            "do" to listOf("you", "not", "it", "we", "they", "that"),
            "think" to listOf("about", "so", "it", "we", "you", "that"),
            "know" to listOf("where", "what", "when", "if", "how", "that"),
            "tell" to listOf("you", "me", "him", "her", "them", "us"),
            "see" to listOf("you", "what", "if", "it", "that", "him"),
            "check" to listOf("it", "with", "on", "the", "if", "that"),
            "that" to listOf("you", "we", "is", "was", "it", "sounds"),
            "if" to listOf("you", "we", "it", "there", "they", "anything"),
            "my" to listOf("phone", "place", "way", "car", "friend", "room"),
            "i" to listOf("am", "was", "will", "just", "think", "forgot"),
            "i'm" to listOf("in", "on", "at", "going", "not", "sorry"),
            "it" to listOf("was", "is", "will", "looks", "sounds", "takes"),
            "this" to listOf("is", "was", "weekend", "morning", "evening", "week"),
            "good" to listOf("morning", "afternoon", "evening", "night", "idea", "plan", "luck"),
            "love" to listOf("you", "it", "to", "that", "this", "the"),
            "hope" to listOf("you", "it", "to", "that", "everything", "so"),
            "because" to listOf("of", "I", "it", "the", "you", "we"),
            "thank" to listOf("you"),
            "thanks" to listOf("for", "a", "so"),
            "time" to listOf("is", "to", "for", "you", "do", "will"),
            "please" to listOf("let", "send", "call", "tell", "check", "do"),
            "its" to listOf("a", "not", "the", "going", "been", "just"),
            "it's" to listOf("a", "not", "the", "going", "been", "just"),
            "gonna" to listOf("be", "have", "go", "get", "need", "do"),
            "wanna" to listOf("go", "be", "see", "get", "know", "do"),
            "ready" to listOf("to", "for", "when", "now", "soon"),
            "able" to listOf("to"),
            "will" to listOf("be", "you", "do", "have", "see", "get"),
            "would" to listOf("be", "you", "like", "have", "love", "not"),
            "could" to listOf("you", "be", "not", "have", "we", "I"),
            "should" to listOf("be", "we", "I", "you", "have", "not"),
            "can" to listOf("you", "I", "we", "be", "do", "get"),
            "talk" to listOf("to", "about", "soon", "later", "with"),
            "call" to listOf("me", "you", "him", "her", "back", "later"),
            "send" to listOf("me", "it", "the", "you", "them", "a"),
            "let" to listOf("me", "us", "you", "him", "it", "her"),
            "get" to listOf("it", "the", "a", "back", "to", "some"),
            "got" to listOf("it", "a", "the", "to", "my", "your"),
            "feel" to listOf("like", "better", "good", "bad", "free", "the"),
            "like" to listOf("to", "a", "the", "this", "that", "it"),
            "nice" to listOf("to", "one", "work", "day", "meeting", "idea"),
            "great" to listOf("to", "idea", "job", "news", "day", "work"),
            "really" to listOf("want", "need", "like", "good", "appreciate", "sorry"),
            "very" to listOf("much", "good", "well", "nice", "happy", "sorry"),
            "sorry" to listOf("about", "for", "I", "to", "but", "you"),
            "hello" to listOf("there", "everyone", "sir", "again", "how"),
            "hey" to listOf("there", "how", "man", "are", "what", "can"),
            "okay" to listOf("let", "I", "so", "thanks", "sure", "great"),
            "ok" to listOf("let", "I", "so", "thanks", "sure", "great"),
            "yes" to listOf("I", "please", "we", "that", "of", "sure"),
            "yeah" to listOf("I", "that", "sure", "it", "we", "me"),
            "sure" to listOf("thing", "I", "let", "will", "no", "that"),
            "maybe" to listOf("we", "I", "later", "tomorrow", "you", "not"),
            "tomorrow" to listOf("morning", "at", "I", "is", "we", "afternoon"),
            "today" to listOf("I", "is", "we", "at", "was", "it"),
            "tonight" to listOf("I", "at", "we", "is", "after", "maybe"),
            "for" to listOf("the", "a", "you", "your", "me", "this"),
            "at" to listOf("the", "home", "work", "least", "a", "my"),
            "on" to listOf("the", "my", "it", "a", "monday", "time"),
            "they" to listOf("are", "were", "have", "will", "said", "can"),
            "we" to listOf("are", "can", "will", "have", "should", "need"),
            "he" to listOf("is", "was", "has", "said", "will", "would"),
            "she" to listOf("is", "was", "has", "said", "will", "would"),
            "there" to listOf("is", "are", "was", "will", "you", "were"),
            "here" to listOf("is", "you", "we", "are", "it", "to"),
            "so" to listOf("I", "we", "it", "much", "you", "what"),
            "but" to listOf("I", "it", "we", "you", "if", "then"),
            "then" to listOf("we", "I", "you", "it", "what", "the"),
            "also" to listOf("I", "we", "you", "the", "a", "can"),
            "not" to listOf("sure", "a", "the", "going", "yet", "really"),
            "im" to listOf("not", "going", "sorry", "so", "at", "a"),
            "i'll" to listOf("be", "let", "do", "send", "call", "check"),
            "i've" to listOf("been", "got", "a", "just", "never", "had"),
            "don't" to listOf("know", "worry", "forget", "have", "think", "want"),
            "can't" to listOf("wait", "believe", "find", "make", "do", "see"),
            "live" to listOf("in", "with", "on", "at", "near", "there"),
            "in" to listOf("the", "a", "my", "this", "about", "case"),
            "the" to listOf("same", "best", "other", "first", "next", "one"),
            "a" to listOf("lot", "few", "little", "bit", "good", "great"),
            "and" to listOf("then", "I", "the", "a", "we", "you"),
            "your" to listOf("name", "email", "phone", "number", "message", "help"),
            "me" to listOf("know", "a", "the", "to", "your", "about"),
            "us" to listOf("know", "to", "a", "the", "some", "your"),
            "be" to listOf("a", "able", "there", "back", "sure", "in"),
            "been" to listOf("a", "there", "to", "thinking", "working", "busy"),
            "am" to listOf("I", "not", "going", "so", "at", "here"),
            "was" to listOf("a", "not", "the", "going", "just", "there"),
            "is" to listOf("a", "the", "it", "not", "there", "this"),
            "who" to listOf("is", "are", "was", "will", "can", "do"),
            "which" to listOf("one", "is", "are", "of", "was", "means"),
            "come" to listOf("to", "back", "on", "here", "over", "with"),
            "go" to listOf("to", "back", "home", "out", "ahead", "for"),
            "make" to listOf("sure", "a", "it", "the", "me", "some"),
            "take" to listOf("a", "it", "the", "care", "me", "your"),
            "give" to listOf("me", "it", "you", "a", "the", "them"),
            "ask" to listOf("him", "her", "them", "me", "if", "for"),
            "use" to listOf("the", "a", "this", "your", "it", "my"),
            "work" to listOf("on", "with", "at", "for", "out", "from"),
            "meet" to listOf("you", "me", "at", "up", "him", "her"),
            "buy" to listOf("a", "it", "the", "some", "me", "this"),
            "wait" to listOf("for", "a", "until", "I", "let", "here"),
            "help" to listOf("me", "you", "with", "us", "out", "them"),
            "free" to listOf("to", "for", "tonight", "tomorrow", "now", "today"),
            "home" to listOf("now", "soon", "later", "by", "at", "tomorrow")
        )

        // v1.60 grammar verb frames + conditional frequency (synthetic examples).
    fun verbFrameTokens(text: String): List<String> = text.lowercase().split(Regex("[^a-z]+")).filter { it.isNotEmpty() }
    fun verbFrameNextWords(contextBefore: String): List<String> {
        val t = verbFrameTokens(contextBefore); val last = t.lastOrNull() ?: return emptyList()
        val objects = setOf("people","person","him","her","them","you","us","me","everyone","someone","anyone")
        val verbs = setOf("pay","help","call","give","send","tell","ask","meet","see","bring","show","let","make","take","get","come","go","do","finish","fix","check","read","write","visit","join")
        if (t.takeLast(2) == listOf("i","am")) return listOf("waiting","working","good","sorry","here","ready","not","going","trying")
        if (t.size >= 3 && last == "me" && t[t.size-2] in verbs && t[t.size-3] in setOf("to","the")) return listOf("some","the","a","more","back")
        if (t.size >= 2 && last in verbs) {
            if (t[t.size-2] == "to") return listOf("me","you","him","her","them","us")
            if (t[t.size-2] == "the" && t.size >= 5 && t[t.size-3] in objects && (t[t.size-4] == "for" || t[t.size-4] in setOf("asking","telling","wanting","expecting"))) return listOf("me","you","him","her","them","us")
        }
        if (last in objects) {
            if (t.size >= 3 && t[t.size-2] == "for" && t[t.size-3] in setOf("waiting","wait","looking","hoping","asking","praying")) return listOf("to")
            if (t.size >= 2 && t[t.size-2] in setOf("asking","telling","wanting","waiting","expecting","helping","need","want","ask","tell","expect")) return listOf("to")
        }
        return emptyList()
    }
    fun verbFramePhrases(typed: String): List<String> {
        val t = verbFrameTokens(typed); val last = t.lastOrNull() ?: return emptyList()
        if (t.takeLast(2) == listOf("i","am")) return listOf("waiting for","working on","good","sorry","here","ready")
        val next = verbFrameNextWords(typed)
        if (next.firstOrNull() == "to") return listOf("to pay me","to help me","to call me","to come")
        if (t.size >= 2 && t[t.size-2] == "the" && next.firstOrNull() == "me") return listOf("me some money","me") // no phrase-replacement insertion on Android; word row steers to me
        if (t.size >= 3 && last == "me" && t[t.size-2] == "pay") return listOf("some money","the money","back")
        if (next.firstOrNull() == "me") return listOf("me some money","me")
        return emptyList()
    }
    val commonSentences = listOf("I will send it tomorrow","Thank you very much","Please wait a little","I understand","I will see what I can do","I am waiting for people to pay me","I am working on it","I am good, thanks","Please let me know","I will call you later","See you tomorrow","Good morning","How are you?","I am sorry","No problem","I will check and let you know","Please send me the details","I need some more time","I am on my way","Talk to you later")
    fun commonSentenceContinuations(typed: String): List<String> {
        val t = typed.trim().lowercase(); if (t.isEmpty()) return commonSentences.take(5)
        return commonSentences.filter { it.lowercase().startsWith(t) }.map { it.drop(t.length).trim() }.filter { it.isNotEmpty() }
    }

    fun contextualNextWords(sentence: String): List<String> {
        val grammar = verbFrameNextWords(sentence); if (grammar.isNotEmpty()) return grammar
            val words = sentence.trim().lowercase().split(Regex("\\s+"))
                .map { it.trim { c -> !c.isLetterOrDigit() && c != '\'' } }
                .filter { it.isNotEmpty() }
            if (words.size >= 3) {
                val k3 = "${words[words.size - 3]} ${words[words.size - 2]} ${words[words.size - 1]}"
                commonThreeWordNextWords[k3]?.let { return it }
            }
            if (words.size >= 2) {
                val k2 = "${words[words.size - 2]} ${words[words.size - 1]}"
                commonTwoWordNextWords[k2]?.let { return it }
            }
            words.lastOrNull()?.let { last -> commonOneWordNextWords[last]?.let { return it } }
            return emptyList()
        }

        /** Next words after a single common word, used when no longer phrase matches. */
        private val commonOneWordNextWords = mapOf(
            "because" to listOf("I", "of", "it", "you", "the", "we"),
            "their" to listOf("own", "new", "house", "way", "work", "family"),
            "quite" to listOf("a", "good", "well", "sure", "nice", "busy"),
            "thanks" to listOf("for", "so", "a", "again"),
            "thank" to listOf("you", "god", "goodness"),
            "really" to listOf("good", "nice", "want", "need", "like", "appreciate"),
            "probably" to listOf("not", "be", "the", "going"),
            "definitely" to listOf("not", "will", "a", "the"),
            "tomorrow" to listOf("morning", "at", "is", "night"),
            "until" to listOf("the", "then", "tomorrow", "next"),
            "believe" to listOf("me", "it", "that", "you"),
            "receive" to listOf("the", "a", "it", "your"),
            "friend" to listOf("of", "and", "is", "who"),
            "separate" to listOf("from", "the", "rooms", "ways"),
            "weird" to listOf("and", "but", "that", "thing"),
            "just" to listOf("a", "wanted", "got", "the"),
            "know" to listOf("what", "if", "how", "that"),
            "what" to listOf("is", "are", "do", "about"),
            "and" to listOf("I", "the", "then", "we"),
            "with" to listOf("the", "you", "me", "a")
        )

        private val commonThreeWordNextWords = mapOf(
            "where did you" to listOf("go", "disappear", "put", "find", "get", "stay"),
            "what did you" to listOf("say", "do", "get", "mean", "think", "buy"),
            "when did you" to listOf("get", "leave", "arrive", "send", "come"),
            "how did you" to listOf("do", "get", "find", "know"),
            "why did you" to listOf("do", "say", "leave", "ask"),
            "where are you" to listOf("going", "at", "staying", "now"),
            "what are you" to listOf("doing", "thinking", "eating", "saying"),
            "am heading to" to listOf("the", "work", "home", "bed", "town", "sleep"),
            "i hope you" to listOf("are", "have", "get", "feel", "enjoy", "can"),
            "let me know" to listOf("when", "if", "what", "how", "asap"),
            "be there in" to listOf("five", "a", "10", "an", "the"),
            "be back in" to listOf("five", "a", "10", "an", "the"),
            "be home in" to listOf("five", "a", "10", "an", "the"),
            "be ready in" to listOf("five", "a", "10", "an", "the"),
            "be done in" to listOf("five", "a", "10", "an", "the"),
            "see you in" to listOf("a", "the", "five", "an")
        )

        private val commonTwoWordNextWords = mapOf(
            "did you" to listOf("go", "disappear", "get", "see", "find", "put"),
            "do you" to listOf("want", "know", "have", "need", "think"),
            "are you" to listOf("going", "free", "here", "ready", "coming"),
            "have you" to listOf("been", "seen", "heard", "eaten", "tried"),
            "can you" to listOf("send", "check", "help", "tell", "let"),
            "what is" to listOf("the", "your", "this", "that", "it", "going"),
            "i love" to listOf("you", "it", "that", "this", "to", "the"),
            "heading to" to listOf("the", "work", "home", "bed", "town", "sleep"),
            "hope you" to listOf("are", "have", "get", "feel", "enjoy", "can"),
            "how are" to listOf("you", "things", "your", "we", "they"), "going to" to listOf("the", "to", "bed", "home", "be"), "you for" to listOf("your", "the", "all"), "what time" to listOf("is", "does", "do"),
            "see you" to listOf("soon", "later", "there", "tomorrow", "then"),
            "sounds good" to listOf("to", "for", "with"),
            "call you" to listOf("back", "later", "tomorrow", "when", "soon"),
            "to you" to listOf("later", "soon", "tomorrow"),
            "send me" to listOf("the", "a", "your", "an"),
            "me the" to listOf("details", "link", "file", "address", "report"),
            "so much" to listOf("for"),
            "much for" to listOf("your", "the", "everything"),
            "for your" to listOf("help", "time", "reply", "patience"),
            "me know" to listOf("if", "when", "what"),
            "know if" to listOf("you"),
            "if you" to listOf("need", "have", "can", "want", "are"),
            "you have" to listOf("any", "a", "time"),
            "have any" to listOf("questions", "updates"),
            "a little" to listOf("bit", "late", "more"),
            "running a" to listOf("little", "bit"),
            "i will" to listOf("be", "call", "send", "check", "let"),
            "will call" to listOf("you")
        )

        private val commonThreeWordContinuations = mapOf(
            "where did you" to listOf("go?", "disappear?", "put it?", "find it?", "get it?", "stay?"),
            "what did you" to listOf("say?", "do?", "get?", "mean?", "think?", "buy?"),
            "when did you" to listOf("get back?", "get here?", "leave?", "arrive?"),
            "how did you" to listOf("do that?", "get there?", "find it?", "know?"),
            "why did you" to listOf("do that?", "say that?", "leave?", "ask?"),
            "where are you" to listOf("going?", "right now?", "at?", "staying?"),
            "what are you" to listOf("doing?", "up to?", "thinking?", "eating?"),
            "am heading to" to listOf("the office now.", "work now.", "bed soon.", "meet you."),
            "i hope you" to listOf("are doing well!", "have a great day!", "feel better soon!"),
            "let me know" to listOf("when you are free.", "if you need anything.", "what you think.")
        )

        private val commonTwoWordContinuations = mapOf(
            "did you" to listOf("go?", "disappear?", "get it?", "see that?", "find it?", "make it home?"),
            "where did" to listOf("you go?", "you put it?", "you find it?"),
            "what did" to listOf("you say?", "you do?", "you get?"),
            "are you" to listOf("free today?", "free later?", "on your way?"),
            "do you" to listOf("want to go?", "have time today?", "know where it is?"),
            "can you" to listOf("send me that?", "let me know?", "check on that?"),
            "what is" to listOf("the plan?", "the status?", "the address?", "going on?"),
            "i love" to listOf("it!", "this so much!", "that idea!", "to hear that!"),
            "heading to" to listOf("the office now.", "work now.", "bed soon."),
            "hope you" to listOf("are doing well!", "have a great day!", "feel better soon!"),
            "see you" to listOf("soon!", "later!", "tomorrow!", "then."),
            "good morning" to listOf("everyone!", "to you!", "how are you?"),
            "how are" to listOf("you doing?", "you today?", "things going?")
        )

        private val commonContinuationPhrases = mapOf(
        "slept" to listOf("a lot", "very well", "well", "late", "early"),
        "woke" to listOf("up late", "up early", "up", "up feeling"),
            "forgot" to listOf("where you were", "what you said", "to tell you", "about that"),
            "forget" to listOf("about it", "to tell you", "where you were", "what I said"),
            "remember" to listOf("where you were", "what you said", "when we met"),
            "where" to listOf("did you go?", "did you disappear?", "are you?", "are you going?", "is it?"),
            "what" to listOf("you said", "happened there", "time are you free", "do you think"),
            "when" to listOf("you are free", "are you coming", "did you get back"),
            "know" to listOf("where you are", "what you mean", "if you are free"),
            "think" to listOf("about it", "we should go", "so too"),
            "want" to listOf("to go out", "to see you", "to check on"),
            "need" to listOf("to check that", "to go now", "to talk to you"),
            "going" to listOf("to be there", "home now", "to check on"),
            "just" to listOf("got home", "woke up", "checking in", "forgot about that"),
            "sorry" to listOf("for the delay", "I missed that", "about that"),
            "thanks" to listOf("for letting me know", "for the update", "so much"),
            "thank" to listOf("you so much", "you for the update")
        )

        private val qwertyCoords = mapOf(
            'q' to (0.0 to 0.0), 'w' to (1.0 to 0.0), 'e' to (2.0 to 0.0), 'r' to (3.0 to 0.0), 't' to (4.0 to 0.0),
            'y' to (5.0 to 0.0), 'u' to (6.0 to 0.0), 'i' to (7.0 to 0.0), 'o' to (8.0 to 0.0), 'p' to (9.0 to 0.0),
            'a' to (0.4 to 1.0), 's' to (1.4 to 1.0), 'd' to (2.4 to 1.0), 'f' to (3.4 to 1.0), 'g' to (4.4 to 1.0),
            'h' to (5.4 to 1.0), 'j' to (6.4 to 1.0), 'k' to (7.4 to 1.0), 'l' to (8.4 to 1.0),
            'z' to (1.0 to 2.0), 'x' to (2.0 to 2.0), 'c' to (3.0 to 2.0), 'v' to (4.0 to 2.0),
            'b' to (5.0 to 2.0), 'n' to (6.0 to 2.0), 'm' to (7.0 to 2.0)
        )
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS ngrams (
                prev_word TEXT NOT NULL,
                word TEXT NOT NULL,
                count INTEGER NOT NULL DEFAULT 1,
                last_used REAL NOT NULL,
                PRIMARY KEY (prev_word, word)
            );
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_ngrams_word ON ngrams(word);")
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS style_sentences (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                sentence TEXT NOT NULL UNIQUE,
                count INTEGER NOT NULL DEFAULT 1,
                last_used REAL NOT NULL
            );
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_sentences_last_used ON style_sentences(last_used DESC);")
        seedDefaultsIfNeeded(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    override fun onOpen(db: SQLiteDatabase) {
        super.onOpen(db)
        db.execSQL("CREATE TABLE IF NOT EXISTS user_vocab (lower TEXT PRIMARY KEY, display TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL);")
        db.execSQL("CREATE TABLE IF NOT EXISTS accepted_phrases(context_key TEXT NOT NULL, phrase TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(context_key, phrase))")
        db.execSQL("CREATE TABLE IF NOT EXISTS user_pairs (prev TEXT NOT NULL, lower TEXT NOT NULL, display TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL, PRIMARY KEY (prev, lower));")
        seedDefaultsIfNeeded(db)
    }

    private fun seedDefaultsIfNeeded(db: SQLiteDatabase) {
        val now = System.currentTimeMillis() / 1000.0 - 86400.0

        val wordCount = db.rawQuery("SELECT COUNT(*) FROM ngrams;", null).use { c ->
            if (c.moveToFirst()) c.getInt(0) else 0
        }
        if (wordCount == 0) {
            val starterWords = listOf(
                "" to "the", "" to "that", "" to "this", "" to "there", "" to "they", "" to "their",
                "" to "what", "" to "when", "" to "where", "" to "which", "" to "with", "" to "would",
                "" to "about", "" to "after", "" to "again", "" to "already", "" to "also", "" to "always",
                "" to "around", "" to "because", "" to "before", "" to "being", "" to "between", "" to "building",
                "" to "could", "" to "doing", "" to "going", "" to "good", "" to "great", "" to "have",
                "" to "having", "" to "heading", "" to "hello", "" to "here", "" to "home", "" to "just",
                "" to "know", "" to "later", "" to "like", "" to "looking", "" to "make", "" to "maybe",
                "" to "meeting", "" to "morning", "" to "much", "" to "need", "" to "never", "" to "next",
                "" to "night", "" to "okay", "" to "other", "" to "people", "" to "please", "" to "probably",
                "" to "really", "" to "right", "" to "should", "" to "since", "" to "some", "" to "something",
                "" to "soon", "" to "still", "" to "sure", "" to "thanks", "" to "thank", "" to "think",
                "" to "today", "" to "tomorrow", "" to "tonight", "" to "want", "" to "well", "" to "will",
                "" to "work", "" to "working", "" to "yeah", "" to "yesterday",
                "i" to "am", "am" to "heading", "heading" to "to", "going" to "to", "want" to "to",
                "need" to "to", "have" to "to", "thank" to "you", "see" to "you", "let" to "me"
            )
            db.beginTransaction()
            try {
                for ((prev, word) in starterWords) {
                    db.execSQL(
                        "INSERT OR IGNORE INTO ngrams (prev_word, word, count, last_used) VALUES (?, ?, 1, ?);",
                        arrayOf(prev, word, now)
                    )
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }

        run {
            val starterBigrams = listOf(
                "i" to "am", "i" to "will", "i" to "think", "i" to "need",
                "am" to "going", "am" to "on", "am" to "heading",
                "going" to "to", "heading" to "to", "want" to "to", "need" to "to", "have" to "to",
                "to" to "the", "to" to "be", "to" to "see", "to" to "get",
                "the" to "office", "the" to "meeting", "the" to "details",
                "on" to "my", "my" to "way", "way" to "there", "there" to "soon",
                "let" to "me", "me" to "know", "know" to "when", "when" to "you",
                "you" to "are", "are" to "free", "are" to "you", "how" to "are",
                "see" to "you", "you" to "soon", "you" to "later",
                "thank" to "you", "thanks" to "for", "for" to "the",
                "sounds" to "good", "good" to "morning", "to" to "me",
                "i'll" to "be", "be" to "there", "can" to "you", "could" to "you",
                "at" to "the", "in" to "the", "with" to "you", "right" to "now"
            )
            db.beginTransaction()
            try {
                for ((prev, word) in starterBigrams) {
                    db.execSQL(
                        "INSERT OR IGNORE INTO ngrams (prev_word, word, count, last_used) VALUES (?, ?, 1, ?);",
                        arrayOf(prev, word, now)
                    )
                }
                for (s in starterSentences) {
                    db.execSQL(
                        "INSERT OR IGNORE INTO style_sentences (sentence, count, last_used) VALUES (?, 1, ?);",
                        arrayOf(s, now)
                    )
                }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }
    }

    fun recordWord(word: String, previousWord: String = "", force: Boolean = false) {
        recordToken(word, previousWord)
        val trimmedWord = word.trim()
        if (trimmedWord.length < 2) return
        val lower = trimmedWord.lowercase()
        if (commonTypoCorrections.containsKey(lower)) return
        // Never learn multi-word strings or fragments, and don't learn typos the corrector can fix.
        if (lower.any { it.isWhitespace() }) return
        if (!force) {
            if (lower.length == 2 && !validTwoLetterWords.contains(lower) && !protectedWords.contains(lower)) return
            if (typoCorrection(lower) != null) {
                val best = typoCorrector.bestCorrection(lower)
                if (best != null && best.distance <= 0.6 && best.rank < 10000) return
            }
            // Half-typed words ("th", "tha", "becau") are not words: a word that isn't in the
            // dictionary but starts a common one is a fragment, so don't learn it.
            if (!commonEnglishWordSet.contains(lower) && !protectedWords.contains(lower)) {
                val rank = typoCorrector.rank(lower)
                if (lower.length == 3 && (rank ?: Int.MAX_VALUE) >= 6000) return
                val longer = typoCorrector.bestCompletionRank(lower)
                if (rank == null && longer != null && longer < 5000) return
            }
        }
        val cleanWord = if (lower == "i" || lower.startsWith("i'")) "I" + lower.drop(1) else lower
        val rawPrev = previousWord.trim().lowercase()
        val cleanPrev = commonTypoCorrections[rawPrev] ?: rawPrev
        val now = System.currentTimeMillis() / 1000.0
        writableDatabase.execSQL(
            """
            INSERT INTO ngrams (prev_word, word, count, last_used)
            VALUES (?, ?, 1, ?)
            ON CONFLICT(prev_word, word) DO UPDATE SET
                count = count + 1,
                last_used = excluded.last_used;
            """.trimIndent(),
            arrayOf(cleanPrev, cleanWord, now)
        )
    }

    private val typoCorrector: TypoCorrector by lazy { TypoCorrector.load(appContext) }

    private val prefs by lazy { appContext.getSharedPreferences("aikeyboard_autocorrect", Context.MODE_PRIVATE) }

    /** Words whose autocorrect he undid. Each rejection expires after 14 days, so a stray backspace
     *  can never permanently switch off a common fix like "becasue" -> "because". */
    private val rejectedAutocorrections: MutableSet<String> by lazy {
        val now = System.currentTimeMillis()
        val ttl = 14L * 24 * 3600 * 1000
        val live = HashSet<String>()
        for (e in prefs.getStringSet("rejected_ts", emptySet()) ?: emptySet()) {
            val i = e.lastIndexOf('|')
            val t = if (i > 0) e.substring(i + 1).toLongOrNull() else null
            if (i > 0 && t != null && now - t < ttl) live.add(e.substring(0, i))
        }
        // Old builds stored permanent rejections: drop them.
        prefs.edit().remove("rejected").remove("undone_once").putBoolean("rejected_r8_ttl", true).apply()
        java.util.Collections.synchronizedSet(live)
    }

    /** Loads the dictionary off the main thread so the first keystroke is not delayed. */
    fun warmUp() {
        typoCorrector.wordCount
        uncensoredDictionary.size
    }

    /** Total times the user committed this word, in any context. */
    fun userWordCount(word: String): Int =
        readableDatabase.rawQuery(
            "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE lower(word) = ?;",
            arrayOf(word.lowercase())
        ).use { c -> if (c.moveToFirst()) c.getInt(0) else 0 }

    private fun isDictionaryOrProtected(lower: String): Boolean =
        commonEnglishWordSet.contains(lower) || typoCorrector.contains(lower) ||
            protectedWords.contains(lower) || rejectedAutocorrections.contains(lower)

    /** A real word the user meant: dictionary, protected slang/tech/Hinglish, refused correction, or learned twice. */
    fun isValidWord(word: String): Boolean {
        val lower = word.trim().lowercase()
        if (lower.isEmpty()) return false
        if (userVocabHas(lower)) return true
        if (commonTypoCorrections.containsKey(lower) || contractionFixes.containsKey(lower)) return false
        return isDictionaryOrProtected(lower) || userWordCount(lower) >= 2
    }

    fun isOverrideCorrection(word: String): Boolean {
        val lower = word.lowercase()
        return commonTypoCorrections.containsKey(lower) || contractionFixes.containsKey(lower)
    }

    /**
     * Typo fix for a word: override map first, then the general dictionary corrector when the word
     * is not a real word and the best candidate is a clear winner. [isPartial]: the word is still
     * being typed, so leave it alone while it can still grow into a dictionary word.
     */
    fun typoCorrection(word: String, isPartial: Boolean = false): String? {
        val lower = word.trim().lowercase()
        // Never autocorrect a word he has typed before.
        if (userVocabHas(lower)) return null
        commonTypoCorrections[lower]?.let { return it }
        if (!isPartial) contractionFixes[lower]?.let { return it }
        if (lower.length < 3 || !lower.all { it in 'a'..'z' }) return null
        if (isDictionaryOrProtected(lower)) return null
        val best = typoCorrector.bestCorrection(lower) ?: return null
        if (!best.confident) return null
        // While typing, leave a word that can still grow into a real word alone, unless it is an
        // obvious slip of a very common word and every completion is rare ("adn" -> "and").
        if (isPartial) {
            val completionRank = typoCorrector.bestCompletionRank(lower)
            if (completionRank != null && !(best.distance <= 0.6 && best.rank < 1000 && completionRank > 20000)) return null
        }
        // Repeatedly typed words count as the user's own, except obvious slips of very common words.
        // (A typo learned a few times by mistake, e.g. "acheive", still gets fixed; only a word typed
        // many times is treated as deliberate.)
        val uses = userWordCount(lower)
        if (uses >= 2 && !(best.distance <= 0.6 && (best.rank < 1000 || (best.rank < 10000 && uses < 6)))) return null
        return best.word
    }

    /**
     * The sentence with already-finished typos fixed ("becasue " -> "because "), so next-word
     * prediction uses the word the user meant. The word still being typed is left as is.
     */
    fun correctedContext(sentence: String): String {
        if (!sentence.contains(' ')) return sentence
        val parts = sentence.split(" ").toMutableList()
        for (i in maxOf(0, parts.size - 4) until parts.size - 1) {
            val raw = parts[i]
            val core = raw.trim { !it.isLetterOrDigit() }
            if (core.length < 2 || !core.all { it in 'a'..'z' || it in 'A'..'Z' }) continue
            val fix = typoCorrection(core) ?: continue
            if (fix.equals(core, ignoreCase = true)) continue
            val cased = if (core.first().isUpperCase()) fix.replaceFirstChar { it.uppercaseChar() } else fix
            parts[i] = raw.replace(core, cased)
        }
        return parts.joinToString(" ")
    }

    /** Correction to write into the text field when a word is committed (space, punctuation, return). */
    fun autocorrection(word: String): String? {
        val fix = typoCorrection(word) ?: return null
        val lower = word.trim().lowercase()
        if (isOverrideCorrection(lower)) return fix
        // No system spell checker here: a word in the big reference list may be rare but real,
        // so only fix it towards a very close, common word.
        if (uncensoredDictionary.binarySearch(lower) >= 0) {
            val best = typoCorrector.bestCorrection(lower) ?: return null
            if (best.distance > 1.0 || best.rank > 10000 || best.margin < 0.5) return null
        }
        return fix
    }

    fun grammarAgreementCorrection(word: String, context: String): String? {
        val rejected = rejectedAutocorrections.contains(word.trim().lowercase())
        return GrammarNumberAgreement.correctionIfAllowed(word, context, rejected, ::isKnownWord)
    }

    /**
     * The user undid an autocorrect. Their word is kept for the rest of this session; it is kept
     * for good (and learned) only when they undo the same fix again in a later session, so one
     * stray backspace doesn't switch off a correction like "becasue" -> "because" forever.
     */
    fun rejectAutocorrection(original: String) {
        val lower = original.lowercase()
        rejectedAutocorrections.add(lower)
        val now = System.currentTimeMillis()
        val ttl = 14L * 24 * 3600 * 1000
        val kept = (prefs.getStringSet("rejected_ts", emptySet()) ?: emptySet()).filter { e ->
            val i = e.lastIndexOf('|'); val t = if (i > 0) e.substring(i + 1).toLongOrNull() else null
            t != null && now - t < ttl && e.substring(0, i) != lower
        }
        prefs.edit().putStringSet("rejected_ts", HashSet(kept.takeLast(500) + "$lower|$now")).apply()
    }

    private fun personalNextWordAllowed(lw: String, count: Int, contextTokens: List<String>, evidence: () -> List<List<String>>): Boolean {
        if (!lw.all { it.isLetter() || it == '\'' || it == '’' }) return false
        if (lw.length <= 2 && !validTwoLetterWords.contains(lw)) return false
        val rank = typoCorrector.rank(lw) ?: Int.MAX_VALUE
        if (commonEnglishWordSet.contains(lw) || rank < 1500 || lw.contains('\'') || lw.contains('’')) return true
        val inDictionary = rank != Int.MAX_VALUE || protectedWords.contains(lw)
        if (!inDictionary && count < 3) return false
        if (contextTokens.size < 2) return true
        val p2 = contextTokens[contextTokens.size - 2]
        val p1 = contextTokens[contextTokens.size - 1]
        return evidence().any { toks ->
            (0 until maxOf(0, toks.size - 2)).any { i -> toks[i] == p2 && toks[i + 1] == p1 && toks[i + 2] == lw }
        }
    }

    private fun savedSentenceTokens(limit: Int = 400): List<List<String>> {
        val rows = mutableListOf<String>()
        readableDatabase.rawQuery(
            "SELECT sentence FROM style_sentences ORDER BY last_used DESC LIMIT ?;",
            arrayOf(limit.toString())
        ).use { c -> while (c.moveToNext()) rows.add(c.getString(0)) }
        return rows.map { contextTokens(it) }
    }

    // Learn only what he typed (round 8): accepted suggested phrases are not his words.
    private val generatedPhrases = ArrayList<Pair<String, Long>>()

    /** Call when he accepts a multi-word suggestion; unless it is one of his own sentences (recall), it is kept out of learning. */
    /**
     * Record acceptance of a tapped multi-word generated phrase.
     * Mirror of Swift recordAcceptance: signal only, never authored
     * history. Single words are authored and are not recorded here.
     */
    fun recordAcceptance(context: String, phrase: String) {
        val trimmed = phrase.trim()
        if (!trimmed.contains(' ')) return
        val key = AcceptanceLearning.contextKey(context)
        val lower = trimmed.lowercase()
        val db = writableDatabase
        val updated = db.compileStatement(
            "UPDATE accepted_phrases SET count = MIN(count + 1, 20) WHERE context_key = ? AND phrase = ?"
        ).use { stmt ->
            stmt.bindString(1, key); stmt.bindString(2, lower); stmt.executeUpdateDelete()
        }
        if (updated == 0) {
            db.execSQL(
                "INSERT OR IGNORE INTO accepted_phrases(context_key, phrase, count) VALUES (?, ?, 1)",
                arrayOf(key, lower))
        }
    }

    /** Mirror of Swift acceptanceCount: exact or suffix context match. */
    fun acceptanceCount(context: String, phrase: String): Int {
        val words = AcceptanceLearning.contextTokens(context)
        if (words.isEmpty()) return 0
        val clauses = ArrayList<String>(); val args = ArrayList<String>()
        args.add(phrase.trim().lowercase())
        for (len in 1..minOf(3, words.size)) {
            val suffix = words.takeLast(len).joinToString(" ")
            clauses.add("(context_key = ? OR context_key LIKE '% ' || ?)")
            args.add(suffix); args.add(suffix)
        }
        val sql = "SELECT COALESCE(MAX(count), 0) FROM accepted_phrases WHERE phrase = ? AND (" +
            clauses.joinToString(" OR ") + ")"
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { c ->
            return if (c.moveToFirst()) c.getInt(0) else 0
        }
    }

    fun acceptanceBoost(context: String, phrase: String): Double =
        AcceptanceLearning.boostValue(acceptanceCount(context, phrase), exactContext = true)

    fun markGenerated(phrase: String) {
        val t = phrase.trim()
        if (!t.contains(' ') || ownSentenceExists(t)) return
        synchronized(generatedPhrases) {
            generatedPhrases.add(t to System.currentTimeMillis())
            while (generatedPhrases.size > 30) generatedPhrases.removeAt(0)
        }
    }

    private fun generatedSpanStart(sentence: String): Int {
        val now = System.currentTimeMillis()
        synchronized(generatedPhrases) {
            for ((g, at) in generatedPhrases.asReversed()) {
                if (now - at > 3_600_000L) continue
                val i = sentence.indexOf(g, ignoreCase = true)
                if (i >= 0) return i
            }
        }
        return -1
    }

    /** 1.5: a word worth keeping ahead of a nearby-key correction: common English, his own, or a frequent dictionary word. */
    fun isStrongWord(w: String): Boolean {
        val lw = w.lowercase()
        return commonEnglishWordSet.contains(lw) || userWordCount(lw) >= 1 || typoCorrector.isCommonWord(lw, 5000)
    }

    /** 1.5: a 3+ word phrase that is part of one of his last 200 sentences ("the internal test"). */
    fun ownRecentFragment(p: String): Boolean {
        val f = p.trim()
        if (f.split(Regex("\\s+")).size < 3) return false
        return readableDatabase.rawQuery(
            "SELECT 1 FROM (SELECT sentence FROM style_sentences ORDER BY rowid DESC LIMIT 200) WHERE instr(lower(sentence), lower(?)) > 0 LIMIT 1;",
            arrayOf(f)).use { it.moveToFirst() }
    }

    fun ownSentenceExists(s: String): Boolean =
        readableDatabase.rawQuery("SELECT 1 FROM style_sentences WHERE lower(sentence) = lower(?) LIMIT 1;", arrayOf(s))
            .use { it.moveToFirst() }

    fun phraseRowSentences(sentence: String = "", prefix: String = "", limit: Int = 5): List<String> {
        val personal = mutableListOf<PhraseRow.PersonalSentence>()
        readableDatabase.rawQuery("SELECT sentence, count, last_used FROM style_sentences ORDER BY id ASC", null).use { c ->
            while (c.moveToNext()) {
                val sentence = c.getString(0)
                val count = c.getInt(1) - if (sentence in starterSentences) 1 else 0
                personal.add(PhraseRow.PersonalSentence(sentence, count, c.getDouble(2)))
            }
        }
        return PhraseRow.promptCandidates(personal, commonSentences, secure = false, sentence = sentence, prefix = prefix, limit = limit)
    }

    fun recordSentence(sentence: String, learnTokens: Boolean = true) {
        invalidateOwnSentenceCache()
        val clean = sentence.trim()
        val gen = generatedSpanStart(clean)
        if (gen >= 0) {
            // Part came from an accepted suggestion: learn only the words typed before it; never store the sentence.
            if (learnTokens) {
                var p = ""
                for (t in clean.substring(0, gen).split(Regex("\\s+")).filter { it.isNotEmpty() }) { recordToken(t, p); p = t }
            }
            return
        }
        if (learnTokens) {
            // Learn once: every word and word pair in what was typed, exact casing.
            var p = ""
            for (t in clean.split(Regex("\\s+"))) { recordToken(t, p); p = t }
        }
        val wordsInSentence = clean.split(Regex("\\s+")).size
        if (wordsInSentence < 2) return
        val now = System.currentTimeMillis() / 1000.0
        writableDatabase.execSQL(
            """
            INSERT INTO style_sentences (sentence, count, last_used)
            VALUES (?, 1, ?)
            ON CONFLICT(sentence) DO UPDATE SET
                count = count + 1,
                last_used = excluded.last_used;
            """.trimIndent(),
            arrayOf(clean, now)
        )
    }

    fun removeWord(word: String) {
        val clean = word.trim()
        if (clean.isEmpty()) return
        writableDatabase.delete("ngrams", "lower(word) = lower(?)", arrayOf(clean))
    }

    fun removeSentence(sentence: String) {
        val clean = sentence.trim()
        if (clean.isEmpty()) return
        writableDatabase.delete("style_sentences", "lower(sentence) = lower(?)", arrayOf(clean))
    }

    /**
     * [contextBefore]: the sentence typed so far. Rare/personal learned words are only offered as the
     * next word when the user has written them after the same two preceding words.
     */
    fun prefixMatches(prefix: String, previousWord: String?, limit: Int = 4, includeUncensoredFallback: Boolean = true, contextBefore: String? = null): List<String> {
        var own = userWordPicks(prefix, previousWord, limit); if (prefix.isEmpty() && contextBefore != null) { val tokens = contextTokens(contextBefore); own = own.filter { personalNextWordAllowed(it.lowercase(), maxOf(1, userWordCount(it)), tokens) { savedSentenceTokens() } } }
        val base = prefixMatchesBase(prefix, previousWord, limit, includeUncensoredFallback, contextBefore)
        val grammar = verbFrameNextWords(contextBefore ?: previousWord ?: "").filter { prefix.isEmpty() || it.startsWith(prefix.lowercase()) }
        if (grammar.isNotEmpty()) return (grammar + own + base).distinctBy { it.lowercase() }.take(maxOf(limit, grammar.size))
        if (own.isEmpty()) return base
        val seen = HashSet<String>()
        return (own + base).filter { seen.add(it.lowercase()) }.take(limit)
    }

    private fun prefixMatchesBase(prefix: String, previousWord: String?, limit: Int, includeUncensoredFallback: Boolean, contextBefore: String?): List<String> {
        val rawPrev = (previousWord ?: "").trim().lowercase()
        val prev = commonTypoCorrections[rawPrev] ?: rawPrev
        val results = mutableListOf<String>()
        if (prefix.isEmpty()) {
            if (prev.isEmpty()) return emptyList()
            readableDatabase.rawQuery(
                """
                SELECT word, count FROM ngrams
                WHERE prev_word = ?
                ORDER BY count DESC, last_used DESC
                LIMIT ?;
                """.trimIndent(),
                arrayOf(prev, (limit * 4).toString())
            ).use { c ->
                val rawRows = mutableListOf<Pair<String, Int>>()
                while (c.moveToNext()) rawRows.add(c.getString(0) to c.getInt(1))
                val ctxTokens = contextTokens(contextBefore.orEmpty()).toMutableList()
                if (ctxTokens.isEmpty()) ctxTokens.add(prev) else ctxTokens[ctxTokens.size - 1] = prev
                var evidence: List<List<String>>? = null
                for ((w, cnt) in rawRows) {
                    val lw = w.lowercase()
                    if (commonTypoCorrections.containsKey(lw)) continue
                    // One-off pairs are noise ("then quite"): a next word needs repeated evidence
                    // unless it is a known English collocation for this word.
                    val curated = commonNextWordBigrams[prev]?.any { it.equals(lw, ignoreCase = true) } ?: false
                    if (cnt <= 1 && !curated) continue
                    if (!personalNextWordAllowed(lw, cnt, ctxTokens) { evidence ?: savedSentenceTokens().also { evidence = it } }) continue
                    results.add(w)
                    if (results.size >= limit) break
                }
            }
            val strongCollocations = setOf("good", "love", "thank", "thanks", "sounds", "see", "in", "at", "on", "of", "by", "right", "no")
            if (strongCollocations.contains(prev)) {
                commonNextWordBigrams[prev]?.firstOrNull()?.let { topCol ->
                    results.removeAll { it.equals(topCol, ignoreCase = true) }
                    results.add(0, topCol)
                }
            }
            if (results.size < limit) {
                val seen = results.map { it.lowercase() }.toMutableSet()
                commonNextWordBigrams[prev]?.forEach { w ->
                    if (results.size < limit && seen.add(w.lowercase())) results.add(w)
                }
            }
            if (!contextBefore.isNullOrEmpty()) { val ctxNext = contextWordMatches("", contextBefore, 1).filter { it != prev }; if (ctxNext.isNotEmpty()) { val rest = results.filter { it.lowercase() !in ctxNext.toSet() }.toMutableList(); rest.addAll(minOf(2, rest.size), ctxNext); results.clear(); results.addAll(rest) } }
            return results.take(limit)
        }

        val pattern = "$prefix%"
        readableDatabase.rawQuery(
            """
            SELECT word FROM ngrams
            WHERE word LIKE ? COLLATE NOCASE
              AND lower(word) != lower(?)
            GROUP BY lower(word)
            ORDER BY
                MAX(CASE WHEN prev_word = ? THEN 1 ELSE 0 END) DESC,
                SUM(count) DESC,
                MAX(last_used) DESC
            LIMIT ?;
            """.trimIndent(),
            arrayOf(pattern, prefix, prev, limit.toString())
        ).use { c ->
            while (c.moveToNext()) results.add(c.getString(0))
        }

        // Drop learned fragments ("th at", "thes") and one-off typos from prefix completions.
        results.retainAll { w ->
            val lw = w.lowercase()
            when {
                !lw.all { it.isLetter() || it == '\'' || it == '’' } -> false
                lw.length <= 2 -> validTwoLetterWords.contains(lw)
                // Three-letter entries in the big list are often fragments ("tha", "hel"): only common ones.
                lw.length == 3 && !commonEnglishWordSet.contains(lw) && !protectedWords.contains(lw) ->
                    (typoCorrector.rank(lw) ?: Int.MAX_VALUE) < 6000
                commonEnglishWordSet.contains(lw) || typoCorrector.contains(lw) || protectedWords.contains(lw) -> true
                else -> userWordCount(lw) >= 3 && typoCorrection(lw) == null
            }
        }
        val lowerPrefix = prefix.lowercase()
        val seen = results.map { it.lowercase() }.toMutableSet()

        if (results.size < limit && lowerPrefix.isNotEmpty()) {
            for (w in commonEnglishWords) {
                val lw = w.lowercase()
                if (lw.startsWith(lowerPrefix) && lw != lowerPrefix && seen.add(lw)) {
                    results.add(w)
                    if (results.size >= limit * 2) break
                }
            }
        }

        if (includeUncensoredFallback && results.size < limit && lowerPrefix.length >= 3) {
            for (w in uncensoredPrefixMatches(lowerPrefix, limit * 2)) {
                val lw = w.lowercase()
                if (lw != lowerPrefix && seen.add(lw)) {
                    results.add(w)
                    if (results.size >= limit * 2) break
                }
            }
        }

        if (!contextBefore.isNullOrEmpty()) {
            val ctxWords = contextWordMatches(lowerPrefix, contextBefore, limit)
            if (ctxWords.isNotEmpty()) { val ctxSet = ctxWords.map { it.lowercase() }.toSet(); val merged = ctxWords + results.filter { it.lowercase() !in ctxSet }; results.clear(); results.addAll(merged) }
        }
        if (pastParticipleAuxiliaries.contains(prev) || prev.endsWith("'ve") || prev.endsWith("'d")) {
            return results.sortedByDescending { looksLikePastParticiple(it) }.take(limit)
        }

        return results.take(limit)
    }

    fun uncensoredPrefixMatches(prefix: String, limit: Int): List<String> {
        val dict = uncensoredDictionary
        if (prefix.isEmpty() || dict.isEmpty()) return emptyList()
        var lo = 0
        var hi = dict.size
        while (lo < hi) {
            val mid = lo + (hi - lo) / 2
            if (dict[mid] < prefix) lo = mid + 1 else hi = mid
        }
        val matches = mutableListOf<String>()
        var idx = lo
        while (idx < dict.size && dict[idx].startsWith(prefix)) {
            if (dict[idx] != prefix) {
                matches.add(dict[idx])
                if (matches.size >= limit) break
            }
            idx++
        }
        return matches
    }

    fun sentenceMatches(text: String, conversationContext: String = "", limit: Int = 6): List<String> {
        val currentLine = text.substringAfterLast('\n')
        val hasTrailingSpace = currentLine.lastOrNull()?.isWhitespace() == true
        val trimmed = currentLine.trim()
        val contextKeywords = extractKeywords(conversationContext)

        val allSaved = mutableListOf<String>()
        readableDatabase.rawQuery(
            "SELECT sentence FROM style_sentences ORDER BY last_used DESC, count DESC LIMIT 80;",
            null
        ).use { c ->
            while (c.moveToNext()) {
                val s = c.getString(0)
                val words = s.lowercase().split(Regex("[^a-z']+"))
                if (words.none { commonTypoCorrections.containsKey(it) }) {
                    allSaved.add(s)
                }
            }
        }

        if (trimmed.isEmpty()) {
            if (conversationContext.isBlank()) {
                return allSaved.take(limit)
            }
            val lowerCtx = conversationContext.lowercase()
            // Reply triggers come from the other person's text, never from Jordan's own "Me:" lines.
            val recentCtx = lowerCtx.lines().filterNot { it.trimStart().startsWith("me:") }.joinToString("\n").takeLast(240)
            val reciprocalPairs = listOf(
                "have any money" to listOf("I'm sorry to hear that", "What do you need?", "How can I help?"),
                "no money" to listOf("I'm sorry to hear that", "What do you need?", "How can I help?"),
                "good morning" to listOf("Good morning!", "Good morning! How are you?"),
                "good afternoon" to listOf("Good afternoon!"),
                "good evening" to listOf("Good evening!"),
                "good night" to listOf("Good night!", "Sleep well!"),
                "goodnight" to listOf("Good night!", "Sleep well!"),
                "happy birthday" to listOf("Happy birthday!", "Thank you!"),
                "how are you" to listOf("I'm doing well, thanks! How about you?", "Good, thanks! You?"),
                "thank you" to listOf("You're welcome!", "No problem!"),
                "thanks" to listOf("You're welcome!", "No problem!"),
                // Replies to the other person's message (screen/clipboard context).
                "are you free" to listOf("Yes, I'm free!", "Sorry, I'm busy then.", "What time?"),
                "want to" to listOf("Sounds good!", "Sure, what time?", "I'd love to!"),
                "where are you" to listOf("Where do you mean?", "I'm not sure yet", "Can I tell you later?"),
                "what time" to listOf("What time suits you?", "Let me check", "Can we decide later?"),
                "are you coming" to listOf("Yes, on my way!", "Running a bit late."),
                "can you" to listOf("Sure, no problem!", "Sorry, I can't right now."),
                "did you" to listOf("Yes, I did!", "Not yet."),
                "call me" to listOf("Calling you now.", "Will call you in a bit."),
                "sorry" to listOf("No worries!", "It's okay!"),
                "congrat" to listOf("Thank you so much!")
            )
            val isQuestion = conversationContext.contains("?")
            val synthesized = mutableListOf<String>()
            for ((trigger, replies) in reciprocalPairs) {
                if (recentCtx.contains(trigger)) synthesized.addAll(replies)
            }

            if (lowerCtx.contains("search lookup query")) {
                synthesized.addAll(listOf("How to ", "What is ", "Best way to ", "Latest update on "))
            } else if (lowerCtx.contains("website link url")) {
                synthesized.addAll(listOf("https://", "Check out this link:", "Here is the link:"))
            } else if (lowerCtx.contains("email follow up details")) {
                synthesized.addAll(
                    listOf(
                        "Hi, following up on this.",
                        "Thanks for reaching out!",
                        "Please find the details below.",
                        "Let me know if you have any questions."
                    )
                )
            } else if (lowerCtx.contains("notes writing body") && contextKeywords.isEmpty()) {
                synthesized.addAll(
                    listOf(
                        "Here are the key points:",
                        "Following up on our discussion,",
                        "Action items for today:",
                        "Let me know your thoughts."
                    )
                )
            } else if (lowerCtx.contains("chat message reply") && contextKeywords.isEmpty()) {
                synthesized.addAll(
                    listOf(
                        "On my way there soon.",
                        "Sounds good to me!",
                        "I'll check and get back to you.",
                        "Let me know when you are free."
                    )
                )
            } else if (contextKeywords.isNotEmpty()) {
                val kw1 = contextKeywords[0]
                val kw2 = contextKeywords.getOrNull(1)
                if (isQuestion) {
                    synthesized.add("Yes, $kw1 looks good.")
                    synthesized.add("Let me check on $kw1 and get back to you.")
                    synthesized.add("I'll handle $kw1 shortly.")
                    synthesized.add("Can you share more about $kw1?")
                } else {
                    synthesized.add("Let me check on $kw1 now.")
                    synthesized.add("Sounds good on $kw1!")
                    synthesized.add("I'll follow up on $kw1 shortly.")
                    if (kw2 != null) {
                        synthesized.add("Checking $kw1 and $kw2 right now.")
                    }
                }
            }

            val sortedScored = allSaved.map { sentence ->
                val tokens = extractKeywords(sentence).map { it.lowercase() }.toSet()
                val overlap = contextKeywords.count { tokens.contains(it.lowercase()) }
                var score = overlap * 30
                val lower = sentence.lowercase()
                if (isQuestion && (lower.startsWith("yes") || lower.startsWith("i") || lower.startsWith("sure") || lower.startsWith("on my") || lower.startsWith("let me"))) {
                    score += 10
                }
                sentence to score
            }.sortedByDescending { it.second }
            val matchingSaved = sortedScored.filter { it.second >= 30 }.map { it.first }
            val otherSaved = sortedScored.filter { it.second < 30 }.map { it.first }
            val orderedCandidates = if (contextKeywords.isEmpty()) {
                sortedScored.map { it.first } + synthesized
            } else {
                matchingSaved + synthesized + otherSaved
            }

            val result = mutableListOf<String>()
            val seen = HashSet<String>()
            for (item in orderedCandidates) {
                if (seen.add(item.lowercase())) {
                    result.add(item)
                    if (result.size >= limit) break
                }
            }
            return result
        }

        val rawTypedWords = trimmed.split(Regex("\\s+")).filter { it.isNotEmpty() }
        val typedWords = if (hasTrailingSpace && rawTypedWords.isNotEmpty()) {
            val last = rawTypedWords.last()
            val fixed = typoCorrection(last)
            if (fixed != null) rawTypedWords.dropLast(1) + fixed else rawTypedWords
        } else {
            rawTypedWords
        }
        val trimmedLower = typedWords.joinToString(" ").lowercase()
        val sentenceHead = if (hasTrailingSpace) {
            typedWords.joinToString(" ")
        } else {
            typedWords.dropLast(1).joinToString(" ")
        }
        val lastTypedLower = typedWords.lastOrNull()?.lowercase()?.trim { c -> !c.isLetterOrDigit() && c != '\'' }.orEmpty()

        // Live n-gram chains ("see you" -> "are free") walk single-word bigrams and drift off topic,
        // so they are no longer offered as phrases (relevance gate).

        val contextCompletions = mutableListOf<String>()
        if (hasTrailingSpace && contextKeywords.isNotEmpty() &&
            lastTypedLower in setOf("on", "about", "for", "with", "the", "checking", "regarding")
        ) {
            val kw1 = contextKeywords[0]
            contextCompletions.add("$kw1 right now.")
            contextCompletions.add("$kw1 and update you.")
        }

        val scoredCompletions = mutableListOf<Pair<String, Int>>()
        for (sentence in allSaved) {
            val sLower = sentence.lowercase()
            if (sLower == trimmedLower) continue

            val sTokens = extractKeywords(sentence).map { it.lowercase() }.toSet()
            val ctxBoost = contextKeywords.count { sTokens.contains(it.lowercase()) } * 15

            if (sLower.startsWith(trimmedLower) && sentence.length > trimmed.length) {
                val nextChar = sLower[trimmedLower.length]
                val boundaryOk = !hasTrailingSpace || nextChar.isWhitespace()
                if (boundaryOk) {
                    completionSuffix(sentence, sentenceHead)?.let {
                        scoredCompletions.add(it to (120 + ctxBoost))
                    }
                    continue
                }
            }

            val genericAnchorStopwords = setOf(
                "the", "and", "for", "that", "this", "with", "you", "are", "was", "were",
                "have", "has", "had", "not", "but", "what", "when", "where", "how", "who",
                "from", "your", "just", "now", "can", "will", "would", "could", "should",
                "to", "in", "on", "at", "of", "it", "is", "be", "do", "me", "my", "we", "am",
                "so", "if", "or", "an", "as", "by", "he", "she", "they", "love", "good", "hope", "know", "let"
            )
            // Reuse the rest of a saved sentence mid-sentence only when the last 2-3 typed words match
            // it and include a content word; one shared word leaked unrelated personal text.
            if (hasTrailingSpace && typedWords.size >= 2) {
                val anchorWords = typedWords.takeLast(minOf(3, typedWords.size))
                    .map { w -> w.lowercase().trim { c -> !c.isLetterOrDigit() && c != '\'' } }
                val hasContentWord = anchorWords.any { it.length >= 3 && !genericAnchorStopwords.contains(it) }
                if (hasContentWord) {
                    val anchor = anchorWords.joinToString(" ") + " "
                    val idx = if (sLower.startsWith(anchor)) 0 else sLower.indexOf(" " + anchor).let { if (it >= 0) it + 1 else -1 }
                    if (idx >= 0 && idx + anchor.length <= sentence.length) {
                        val tail = sentence.substring(idx + anchor.length).trim()
                        if (tail.split(Regex("\\s+")).size >= 2) {
                            scoredCompletions.add(tail to (60 + ctxBoost))
                        }
                    }
                }
            }
        }
        val rankedSaved = scoredCompletions.sortedByDescending { it.second }.map { it.first }
        val commonContinuations = mutableListOf<String>()
        if (hasTrailingSpace) {
            if (typedWords.size >= 3) {
                val k3 = "${typedWords[typedWords.size - 3].lowercase()} ${typedWords[typedWords.size - 2].lowercase()} $lastTypedLower"
                commonContinuations.addAll(commonThreeWordContinuations[k3].orEmpty())
            }
            if (typedWords.size >= 2) {
                val k2 = "${typedWords[typedWords.size - 2].lowercase()} $lastTypedLower"
                commonContinuations.addAll(commonTwoWordContinuations[k2].orEmpty())
            }
            commonContinuations.addAll(commonContinuationPhrases[lastTypedLower].orEmpty())
        } else if (lastTypedLower.isNotEmpty()) {
            if (typedWords.size == 1) {
                commonContinuationPhrases[lastTypedLower]?.forEach { commonContinuations.add("${typedWords[0]} $it") }
            }
            val pool = mutableListOf<String>()
            if (typedWords.size >= 4) {
                val k3 = "${typedWords[typedWords.size - 4].lowercase()} ${typedWords[typedWords.size - 3].lowercase()} ${typedWords[typedWords.size - 2].lowercase()}"
                pool.addAll(commonThreeWordContinuations[k3].orEmpty())
            }
            if (typedWords.size >= 3) {
                val k2 = "${typedWords[typedWords.size - 3].lowercase()} ${typedWords[typedWords.size - 2].lowercase()}"
                pool.addAll(commonTwoWordContinuations[k2].orEmpty())
            }
            if (typedWords.size >= 2) {
                pool.addAll(commonContinuationPhrases[typedWords[typedWords.size - 2].lowercase()].orEmpty())
            }
            commonContinuations.addAll(pool.filter { it.lowercase().startsWith(lastTypedLower) })
        }

        val grammarBase = if (hasTrailingSpace) currentLine else verbFrameTokens(currentLine).dropLast(1).joinToString(" ")
        var grammarPhrases = verbFramePhrases(grammarBase)
        if (!hasTrailingSpace) grammarPhrases = grammarPhrases.filter { it.lowercase().startsWith(lastTypedLower) }
        val restAll = rankedSaved + contextCompletions + commonSentenceContinuations(grammarBase) + commonContinuations
        val restPhrases = if (grammarPhrases.isEmpty()) restAll else restAll.filter { verbFrameTokens(it).intersect(verbFrameTokens(currentLine).takeLast(3).toSet()).isNotEmpty() }
        val combined = mutableListOf<String>()
        val seen = HashSet<String>()
        for (candidate in grammarPhrases + restPhrases) {
            val clean = candidate.trim()
            val hasJunkToken = clean.split(Regex("\\s+")).any { token ->
                val t = token.lowercase().trim { c -> !c.isLetterOrDigit() }
                t.isNotEmpty() && t.length <= 2 && t.all { it.isLetter() } && !validTwoLetterWords.contains(t)
            }
            if (hasJunkToken) continue
            val wordCount = clean.split(Regex("\\s+")).size
            val isTerminalSingleWord = hasTrailingSpace && typedWords.size >= 2
            if (wordCount < 2 && !isTerminalSingleWord) continue
            if (seen.add(clean.lowercase())) {
                combined.add(clean)
                if (combined.size >= limit) break
            }
        }
        return combined
    }

    private fun extractKeywords(text: String): List<String> {
        if (text.isBlank()) return emptyList()
        val stopWords = setOf(
            "the", "and", "for", "that", "this", "with", "you", "are", "was", "were",
            "have", "has", "had", "not", "but", "what", "when", "where", "how", "who",
            "from", "your", "just", "now", "can", "will", "would", "could", "should",
            "timezone", "time", "app", "window", "selected", "visible", "untitled",
            "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
            "http", "https", "www", "com", "org", "net", "search", "lookup", "query",
            "email", "follow", "details", "chat", "message", "reply", "website", "link", "url",
            "notes", "writing", "body"
        )
        val rawTokens = text
            .split(Regex("[^A-Za-z0-9]+"))
            .filter { it.length in 3..24 && !stopWords.contains(it.lowercase()) }
        val seen = HashSet<String>()
        val unique = mutableListOf<String>()
        for (token in rawTokens.asReversed()) {
            if (seen.add(token.lowercase())) {
                unique.add(token)
            }
        }
        return unique
    }

    private fun completionSuffix(fullSentence: String, head: String): String? {
        if (head.isEmpty()) return fullSentence
        if (!fullSentence.lowercase().startsWith(head.lowercase())) return null
        if (fullSentence.length <= head.length || !fullSentence[head.length].isWhitespace()) return null
        val tail = fullSentence.drop(head.length).trim()
        return tail.ifEmpty { null }
    }

    private fun buildLivePhrases(typedWords: List<String>, hasTrailingSpace: Boolean, maxCount: Int): List<String> {
        if (typedWords.isEmpty()) return emptyList()
        val lastRaw = typedWords.last()
        val prevRaw = typedWords.getOrNull(typedWords.size - 2).orEmpty()

        val startingChains = mutableListOf<List<String>>()
        if (hasTrailingSpace) {
            val nextWords = prefixMatches("", lastRaw, limit = maxCount)
            for (next in nextWords) {
                startingChains.add(typedWords + next)
            }
        } else {
            val completions = prefixMatches(lastRaw, prevRaw, limit = maxCount)
            for (comp in completions) {
                val base = typedWords.dropLast(1).toMutableList()
                val normalized = if (lastRaw.firstOrNull()?.isUpperCase() == true && comp.isNotEmpty()) {
                    comp.replaceFirstChar { it.uppercaseChar() }
                } else {
                    comp
                }
                base.add(normalized)
                startingChains.add(base)
            }
            if (startingChains.isEmpty()) {
                startingChains.add(typedWords)
            }
        }

        val phrases = mutableListOf<String>()
        for (chain in startingChains) {
            val words = chain.toMutableList()
            val used = words.map { it.lowercase() }.toMutableSet()
            for (step in 0 until 3) {
                val tail = words.lastOrNull() ?: break
                val nextCandidates = prefixMatches("", tail, limit = 3)
                val next = nextCandidates.firstOrNull { commonEnglishWordSet.contains(it.lowercase()) && used.add(it.lowercase()) } ?: break
                words.add(next)
                if (words.size >= 6) break
            }
            if (words.size >= 3 && words.size > typedWords.size) {
                phrases.add(words.joinToString(" "))
            }
        }
        return phrases.take(maxCount)
    }

    fun recentStyleSnippets(limit: Int = 6): List<String> {
        val results = mutableListOf<String>()
        readableDatabase.rawQuery(
            "SELECT sentence FROM style_sentences ORDER BY last_used DESC LIMIT ?;",
            arrayOf(limit.toString())
        ).use { c ->
            while (c.moveToNext()) results.add(c.getString(0))
        }
        return results
    }

    fun topWords(limit: Int = 5): List<String> {
        val fetched = mutableListOf<String>()
        readableDatabase.rawQuery(
            """
            SELECT word FROM ngrams
            GROUP BY lower(word)
            ORDER BY SUM(count) DESC, MAX(last_used) DESC
            LIMIT ?;
            """.trimIndent(),
            arrayOf((limit * 4).toString())
        ).use { c ->
            while (c.moveToNext()) fetched.add(c.getString(0))
        }
        // Only real, common words as generic next-word fillers: never a typo or a rare one-off.
        fetched.retainAll { w ->
            val lw = w.lowercase()
            (commonEnglishWordSet.contains(lw) || typoCorrector.isCommonWord(lw)) && typoCorrection(lw) == null
        }
        val defaults = listOf("the", "I", "to", "you", "and")
        val seen = fetched.map { it.lowercase() }.toMutableSet()
        for (d in defaults) {
            if (seen.add(d.lowercase())) fetched.add(d)
        }
        return fetched.take(limit)
    }

    /**
     * Whether to offer the typed letters themselves as the first suggestion. Only for a real word
     * the user is likely finishing ("be", "quite"), never for fragments in the frequency list
     * ("th", "wh", "hel", "pro", "bec") when a longer word is more common.
     */
    // ---- Round 7c: learn once, never empty, full-sentence recall (same policy as the Swift core) ----

    private fun cleanToken(raw: String): String? {
        var t = raw.trim()
        val lead = setOf('(', '"', '“', '[', '{', '<', '\'', '‘')
        val trail = setOf('.', ',', '!', '?', ';', ':', ')', '"', '”', ']', '}', '>', '\'', '’', '‘')
        while (t.isNotEmpty() && t.first() in lead) t = t.drop(1)
        while (t.isNotEmpty() && t.last() in trail) t = t.dropLast(1)
        if (t.length < 2 || t.length > 64 || t.any { it.isWhitespace() }) return null
        if (t.none { it.isLetterOrDigit() }) return null
        return t
    }

    /** Learn a word after one use with its exact casing (names, WhatsApp, emails, +84...). */
    fun recordToken(raw: String, previous: String = "") {
        val tok = cleanToken(raw) ?: return
        val lower = tok.lowercase()
        if (commonTypoCorrections.containsKey(lower)) return
        val letterish = tok.all { it.isLetter() || it == '\'' || it == '’' || it == '-' }
        if (letterish) {
            if (lower.length == 2 && !validTwoLetterWords.contains(lower) && !protectedWords.contains(lower)) return
            if (typoCorrection(lower) != null) {
                val best = typoCorrector.bestCorrection(lower)
                if (best != null && best.distance <= 0.6 && best.rank < 10000) return
            }
            if (!commonEnglishWordSet.contains(lower) && !protectedWords.contains(lower)) {
                val rank = typoCorrector.rank(lower)
                if (lower.length == 3 && (rank ?: Int.MAX_VALUE) >= 6000) return
                val longer = typoCorrector.bestCompletionRank(lower)
                if (rank == null && longer != null && longer < 5000) return
            }
        }
        var display = tok
        if (tok.first().isUpperCase() && tok.drop(1).none { it.isUpperCase() } &&
            (commonEnglishWordSet.contains(lower) || typoCorrector.contains(lower))) display = lower
        if (lower == "i" || lower.startsWith("i'")) display = "I" + lower.drop(1)
        val prevLower = cleanToken(previous)?.lowercase().orEmpty()
        // Round 11: a capital at the start of a sentence is the keyboard's auto-capital, not his casing for the word.
        if (prevLower.isEmpty() && display == tok && tok.first().isUpperCase() && tok.drop(1).none { it.isUpperCase() } && lower != "i" && !lower.startsWith("i'")) {
            userDisplay(lower)?.let { display = it }
        }
        val now = System.currentTimeMillis() / 1000.0
        val db = writableDatabase
        db.execSQL(
            "INSERT INTO user_vocab (lower, display, count, last_used) VALUES (?, ?, 1, ?) ON CONFLICT(lower) DO UPDATE SET display = CASE WHEN excluded.display = lower(excluded.display) AND display != lower(display) THEN display ELSE excluded.display END, count = count + 1, last_used = excluded.last_used;",
            arrayOf(lower, display, now)
        )
        if (prevLower.isNotEmpty()) {
            db.execSQL(
                "INSERT INTO user_pairs (prev, lower, display, count, last_used) VALUES (?, ?, ?, 1, ?) ON CONFLICT(prev, lower) DO UPDATE SET display = CASE WHEN excluded.display = lower(excluded.display) AND display != lower(display) THEN display ELSE excluded.display END, count = count + 1, last_used = excluded.last_used;",
                arrayOf(prevLower, lower, display, now)
            )
        }
    }

    fun dictionaryCompletions(prefix: String, limit: Int = 6): List<String> = typoCorrector.topCompletions(prefix, limit)

    fun prefixTypoCompletions(prefix: String, limit: Int = 8): List<String> =
        typoCorrector.prefixTypoCompletions(prefix, limit)

    fun matchesTypedPrefix(word: String, prefix: String): Boolean {
        val typed = prefix.lowercase()
        val candidate = word.lowercase()
        if (typed.isEmpty() || candidate.startsWith(typed) || candidate == typed) return true
        val correction = typoCorrection(prefix, isPartial = true) ?: typoCorrection(prefix)
        return candidate == correction?.lowercase() || typoCorrector.isOneEditPrefixMatch(typed, candidate)
    }

    fun userVocabHas(lower: String): Boolean =
        readableDatabase.rawQuery("SELECT 1 FROM user_vocab WHERE lower = ? LIMIT 1;", arrayOf(lower)).use { it.moveToFirst() }

    // 1.10: brand casing ("iphone" -> "iPhone") and confirmation continuations ("Yes, correct," -> "that's what I meant").
    fun casedDisplay(word: String): String? {
        val lower = word.lowercase()
        val own = userDisplay(lower)
        if (own != null && own.drop(1).any { it.isUpperCase() } && own != own.uppercase()) return own
        BRAND_CASING[lower]?.let { return it }
        return own
    }

    fun brandFix(word: String): String? {
        val lower = word.lowercase()
        val b = BRAND_CASING[lower] ?: return null
        if (b == word) return null
        val own = userDisplay(lower)
        // Different mixed-case form he chose himself wins; knowing the brand form must not block fixing "whatsapp"/"Iphone".
        if (own != null && own != b && own != lower && own.drop(1).any { it.isUpperCase() }) return null
        if (word.drop(1).any { it.isUpperCase() }) return null
        // Do not honor typo-rejection for brand casing: clearing the field after "whatsapp"->"WhatsApp"
        // undoes via Backspace and would otherwise permanently block the brand fix.
        return b
    }

    /** Exact casing of a word he has typed (null if never typed). */
    fun userDisplay(word: String): String? =
        readableDatabase.rawQuery("SELECT display FROM user_vocab WHERE lower = ? LIMIT 1;", arrayOf(word.lowercase()))
            .use { if (it.moveToFirst()) it.getString(0) else null }

    /** Words he typed before come first: completions of the prefix, or the word he used after the previous word last time. */
    /** 1.3: "YOU" typed in caps once is not his casing for a common word. */
    fun unshout(w: String): String {
        val l = w.lowercase()
        if (w.length < 2 || w == l || w != w.uppercase() || w.none { it.isLetter() }) return w
        return if (commonEnglishWordSet.contains(l) || (typoCorrector.rank(l) ?: Int.MAX_VALUE) < 3000) l else w
    }

    private val beForms = setOf("are", "is", "am", "was", "were", "be", "been", "being", "i'm", "you're", "we're", "they're", "he's", "she's", "it's", "im", "youre")

    /** 1.3: after a form of "be", the -ing verb to offer ("are cont" -> "continuing"), or null. */
    fun ingPick(words: List<String>, prefix: String, previousWord: String?): String? {
        val pw = previousWord?.lowercase() ?: return null
        if (!beForms.contains(pw) || prefix.length < 2 || words.take(3).any { it.lowercase().endsWith("ing") }) return null
        val lp = prefix.lowercase()
        fun ingForm(w: String): String? {
            val l = w.lowercase(); if (l.length < 3 || l.endsWith("ing")) return null
            val c = ArrayList<String>(); c.add(l + "ing")
            if (l.endsWith("e") && !l.endsWith("ee")) c.add(0, l.dropLast(1) + "ing")
            if (!"aeiouwxy".contains(l.last())) c.add(l + l.last() + "ing")
            return c.firstOrNull { it.startsWith(lp) && typoCorrector.rank(it) != null }
        }
        return words.take(8).firstNotNullOfOrNull { ingForm(it) }
            ?: typoCorrector.topCompletions(lp, 40).firstOrNull { it.endsWith("ing") && it.length >= lp.length + 3 }
    }

    /** 1.4 (parity with Swift 1.3): singular vs plural from the nearest determiner ("every 5 minutes", "these choices", "a sentence"). */
    fun numberAgree(words: List<String>, context: String, prefix: String): List<String> {
        // v1.74: after a possessive ("My what") only nouns follow, never whatever/whatso.
        val ctxTokens = context.lowercase().split(Regex("[^a-z]+")).filter { it.isNotEmpty() }.toMutableList()
        if (ctxTokens.lastOrNull() == prefix.lowercase()) ctxTokens.removeAt(ctxTokens.lastIndex)
        if (ctxTokens.lastOrNull() in setOf("my", "your", "his", "her", "our", "their", "its")) {
            val banned = setOf("what", "whatever", "whatsoever", "whatso", "when", "where", "why", "who", "which", "while", "is", "are", "was", "were", "the", "a", "an")
            val lp = prefix.lowercase()
            val nouns = listOf("WhatsApp", "name", "number", "phone", "email", "address", "wife", "husband", "friend", "family", "home", "work", "office", "car", "brother", "sister", "mother", "father")
            val out = nouns.filter { lp.isEmpty() || it.lowercase().startsWith(lp) }.toMutableList()
            for (w in words) if (w.lowercase() !in banned && out.none { it.equals(w, true) }) out.add(w)
            return out
        }
        return GrammarNumberAgreement.correctCandidates(words, context, prefix, ::isKnownWord)
    }

    fun userWordPicks(prefix: String, previousWord: String?, limit: Int = 3): List<String> {
        val prev = cleanToken(previousWord.orEmpty())?.lowercase().orEmpty()
        val rows = ArrayList<String>()
        if (prefix.isEmpty()) {
            if (prev.isEmpty()) return emptyList()
            readableDatabase.rawQuery(
                "SELECT display FROM user_pairs WHERE prev = ? ORDER BY last_used DESC, count DESC LIMIT ?;",
                arrayOf(prev, limit.toString())
            ).use { c -> while (c.moveToNext()) rows.add(c.getString(0)) }
        } else {
            val esc = prefix.lowercase().replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
            readableDatabase.rawQuery(
                "SELECT v.display, v.count FROM user_vocab v WHERE v.lower LIKE ? ESCAPE '\\' AND (v.lower != ? OR v.count >= 3) " +
                    "ORDER BY (SELECT COUNT(*) FROM user_pairs p WHERE p.prev = ? AND p.lower = v.lower) DESC, (v.count + CASE WHEN v.last_used > strftime('%s','now') - 86400 THEN 12 WHEN v.last_used > strftime('%s','now') - 259200 THEN 8 WHEN v.last_used > strftime('%s','now') - 604800 THEN 4 ELSE 0 END) DESC, v.last_used DESC LIMIT ?;",
                arrayOf(esc + "%", prefix.lowercase(), prev, (limit * 12).toString())
            ).use { c ->
                while (c.moveToNext()) {
                    val w = c.getString(0); val lw = w.lowercase()
                    // A common dictionary word typed only once or twice is not "his" word yet.
                    if (c.getInt(1) < 3 && (commonEnglishWordSet.contains(lw) || (typoCorrector.rank(lw) ?: Int.MAX_VALUE) < 1500)) continue
                    rows.add(w)
                }
            }
        }
        return rows.take(limit).map { unshout(it) }
    }

    /** v1.2 (parity with Swift recentTopic): uncommon words he typed in the last 3 days, weighted by recency, that complete the prefix. */
    private fun nbSub(a: Char, b: Char): Double {
        if (a == b) return 0.0
        val c1 = qwertyCoords[a] ?: return 1.2
        val c2 = qwertyCoords[b] ?: return 1.2
        return if (kotlin.math.hypot(c1.first - c2.first, c1.second - c2.second) <= 1.5) 0.4 else 1.2
    }

    /** 1.5 (parity with Swift): nearby-key slips ("gjr" -> "the"), real words only, weighted by frequency, his use and context. */
    fun neighborTypoMatches(typed: String, previousWord: String?, limit: Int = 3): List<String> {
        val t = typed.lowercase()
        if (t.length < 2 || t.length > 14 || !t.all { it in 'a'..'z' }) return emptyList()
        var shortKnown = false
        if (commonEnglishWordSet.contains(t) || typoCorrector.rank(t) != null) {
            if (t.length != 2) return emptyList()
            shortKnown = true
        }
        val n = t.length
        fun cost(w: String): Double {
            var best = Double.MAX_VALUE
            for (len in listOf(n, n - 1, n + 1)) {
                if (len < 1 || len > w.length) continue
                val c = w.substring(0, len)
                val dp = Array(n + 1) { DoubleArray(len + 1) { 9.0 } }
                dp[0][0] = 0.0
                for (i in 0..n) for (j in 0..len) {
                    val cur = dp[i][j]; if (cur >= 9.0) continue
                    if (i < n && j < len) dp[i + 1][j + 1] = minOf(dp[i + 1][j + 1], cur + nbSub(t[i], c[j]))
                    if (i < n) dp[i + 1][j] = minOf(dp[i + 1][j], cur + 1.0)
                    if (j < len) dp[i][j + 1] = minOf(dp[i][j + 1], cur + 1.0)
                }
                best = minOf(best, dp[n][len] + (if (len == n) 0.0 else 0.3))
            }
            return best
        }
        val budget = if (n <= 3) 1.45 else 0.45 * n * 0.75 + 0.3
        val pool = HashMap<String, Pair<Int, Int>>()
        commonEnglishWords.forEachIndexed { i, w -> pool[w.lowercase()] = Pair(i, 0) }
        readableDatabase.rawQuery("SELECT lower, count FROM user_vocab ORDER BY count DESC LIMIT 3000;", null).use { c ->
            while (c.moveToNext()) {
                val w = c.getString(0).lowercase(); val k = c.getInt(1)
                val e = pool[w]
                if (e != null) pool[w] = Pair(e.first, k) else if (k >= 2 || typoCorrector.rank(w) != null) pool[w] = Pair(4000, k)
            }
        }
        val prev = previousWord.orEmpty().lowercase().trim { !it.isLetter() && it != '\'' }
        val ctxNext = if (prev.isEmpty()) emptySet() else contextNextWordsScored(prev + " ").take(8).map { it.word.lowercase() }.toSet()
        val scored = ArrayList<Triple<String, Double, Boolean>>()
        for ((w, info) in pool) {
            if (w.length < n - 1 || !w.all { it.isLetter() }) continue
            if (w.startsWith(t) || w == t) continue
            if (nbSub(t[0], w[0]) > 0.4) continue
            val c = cost(w)
            if (c > budget || c <= 0.0) continue
            var sc = c + 0.12 * kotlin.math.ln(1.0 + info.first) - minOf(0.5, 0.12 * info.second)
            if (w in ctxNext) sc -= 0.6
            if (w.length == n) sc -= 0.15
            val okShort = !shortKnown || (w.length == 2 && (typoCorrector.rank(w) ?: Int.MAX_VALUE) < 150 && t.indices.all { nbSub(t[it], w[it]) <= 0.4 })
            if (okShort) scored.add(Triple(w, sc, true))
        }
        return scored.sortedBy { it.second }.take(limit).map { it.first }
    }

    private fun pKey(x: String) = x.lowercase().replace('’', '\'').trim { it.isWhitespace() || (it in "!?.,;:\"()[]" ) }
    private fun pFirst(p: String) = pKey(p.trim().split(Regex("\\s+")).firstOrNull().orEmpty())
    private val alignFunc = setOf("the", "a", "an", "to", "of", "and", "for", "with", "in", "on", "at", "is", "are", "was", "were", "be", "been", "but", "or", "by", "as", "if", "so", "my", "your", "i", "you", "it", "that", "this", "we", "he", "she", "they", "me", "will", "would", "can", "could", "do", "have", "has", "had")

    fun completionPhrase(phrase: String, context: String): String? {
        return PhraseCandidateCompletion.stripTypedWords(phrase, context)
    }

    /** 1.5 (parity with Swift alignPhrases): phrases extend the words currently suggested. */
    fun alignPhrases(words: List<String>, phrases: List<String>, prefix: String, context: String, recalled: List<String>): Pair<List<String>, List<String>> {
        var ws = words
        val lp = prefix.lowercase()
        var ctxBase = context
        if (prefix.isNotEmpty() && ctxBase.lowercase().endsWith(lp)) ctxBase = ctxBase.dropLast(prefix.length)
        if (lp.isNotEmpty() && isRepeatedLetterMash(lp)) return Pair(words, emptyList())
        val alignedPhrases = phrases.mapNotNull { completionPhrase(it, ctxBase) }
        val recSet = recalled.mapNotNull { completionPhrase(it, ctxBase) }.map { pKey(it) }.toSet()
        val junctionCtxA = if (ctxBase.isEmpty() || ctxBase.endsWith(" ")) ctxBase else "$ctxBase "
        fun shownOf(l: List<String>) = l.filter { !it.contains(' ') && !it.startsWith("ⓘ") }
        if (lp.isEmpty() && ctxBase.isNotBlank()) {
            val shownKeys = shownOf(ws).take(6).map { pKey(it) }.toMutableList()
            val extra = ArrayList<String>()
            val pv = ctxBase.trim().split(Regex("\\s+")).lastOrNull()?.lowercase()?.trim { !it.isLetter() } ?: ""
            for (p in alignedPhrases) {
                if (pKey(p) in recSet) continue
                val f = pFirst(p)
                if (f.isEmpty() || f in shownKeys) continue
                if (f in alignFunc && pv !in listOf("to", "into", "from", "on", "at", "in")) continue
                extra.add(p.trim().split(Regex("\\s+")).first().trim { !it.isLetterOrDigit() && it != '\'' })
                shownKeys.add(f)
            }
            if (extra.isNotEmpty()) {
                val at = minOf(1, ws.size)
                ws = (ws.take(at) + extra + ws.drop(at)).distinctBy { pKey(it) }
            }
        }
        val shown = shownOf(ws)
        val top = shown.take(3)
        val topKeys = top.map { pKey(it) }
        val shown6 = shown.take(6).map { pKey(it) }
        val out = ArrayList<String>()
        val seenP = HashSet<String>()
        for (p in alignedPhrases) {
            val k = pKey(p)
            if (!seenP.add(k)) continue
            if (k in recSet || pFirst(p) in shown6) {
                // v1.23 (parity with Swift v1.13): sharing the first word with a pill is not enough.
                if (k !in recSet && !phraseContinuesContext(junctionCtxA, p, trustLead = true)) continue
                out.add(p)
            }
        }
        for (lead in top) {
            val lk = pKey(lead)
            if (out.any { pKey(it) !in recSet && pFirst(it) == lk }) continue
            val cands = ArrayList<String>()
            contextPhrase(ctxBase, lead, 4)?.let { cands.add(it) }
            for (v in 0..1) buildPhrase(lead, v, 4)?.let { cands.add(it) }
            for (c in cands) {
                val np = naturalPrefix(c) ?: continue
                if (np.trim().split(Regex("\\s+")).size < 2 || pFirst(np) != lk || !phraseIsNatural(np)) continue
                if (!phraseContinuesContext(junctionCtxA, np, trustLead = true)) continue
                val nk = pKey(np)
                if (out.any { pKey(it).startsWith(nk + " ") || nk.startsWith(pKey(it) + " ") }) continue
                if (seenP.add(nk)) { out.add(np); break }
            }
        }
        // 1.5 (parity with Swift): mid-word, extend a shown word with the words HE most often writes after it.
        if (lp.isNotEmpty()) {
            val dangling = setOf("and", "or", "but", "the", "a", "an", "to", "of", "in", "on", "at", "for", "with", "by", "from", "as", "if", "that", "is", "are", "was", "my", "your", "will", "can", "i")
            for (lead in top) {
                val lk = pKey(lead)
                if (out.any { pKey(it) !in recSet && pFirst(it) == lk }) continue
                for (n1 in userWordPicks("", lk, 4)) {
                    val k1 = n1.lowercase()
                    if (k1 == lk || k1 in listOf("and", "is", "of") || !isShowablePill(n1, "")) continue
                    val cands = ArrayList<String>()
                    for (n2 in userWordPicks("", k1, 3)) if (n2.lowercase() != k1 && isShowablePill(n2, "")) cands.add("$lead $n1 $n2")
                    cands.add("$lead $n1")
                    var added = false
                    for (c in cands) {
                        val n = naturalPrefix(c) ?: continue
                        val nt = n.trim().split(Regex("\\s+"))
                        if (nt.size < 2 || pFirst(n) != lk || !phraseIsNatural(n)) continue
                        if (!phraseContinuesContext(junctionCtxA, n, trustLead = true)) continue
                        if (nt.last().lowercase() in dangling && n.last().isLetter()) continue
                        val pvT = ctxBase.trim().split(Regex("\\s+")).lastOrNull()?.lowercase() ?: ""
                        if (pvT.isNotEmpty() && nt[1].lowercase() == pvT) continue
                        val nk = pKey(n)
                        if (out.any { pKey(it).startsWith(nk + " ") || nk.startsWith(pKey(it) + " ") }) continue
                        if (seenP.add(nk)) { out.add(n); added = true; break }
                    }
                    if (added) break
                }
            }
        }
        val rec = out.filter { pKey(it) in recSet }
        val rest = out.filter { pKey(it) !in recSet }
        // 1.5: a phrase from what he just wrote ("the internal test") comes first.
        var ordered = rest.withIndex().sortedWith(compareBy({ if (ownRecentFragment(it.value)) -1 else { val i = topKeys.indexOf(pFirst(it.value)); if (i < 0) 9 else i } }, { it.index })).map { it.value }
        // v1.23 (parity with Swift v1.13): no pill could be extended from the words already typed; offer the
        // grammatical continuation of those words ("aren't good" -> "enough now").
        if (ordered.isEmpty() && junctionCtxA.isNotBlank()) {
            val cw = phraseContextWords(junctionCtxA)
            if (cw.size >= 2) {
                grammaticalComplements(cw[cw.size - 2], cw[cw.size - 1])?.let { comps ->
                    for (comp in comps) {
                        val cp = contextPhrase(junctionCtxA, comp, 3)
                        if (cp != null && phraseContinuesContext(junctionCtxA, cp, trustLead = false) && seenP.add(pKey(cp))) {
                            ordered = ordered + cp
                            break
                        }
                    }
                }
            }
        }
        return Pair(ws, (rec + ordered).take(4))
    }

    /** 1.5 (parity with Swift recentTopic): after "to/into/from/on", the noun phrase he wrote most recently after "the" ("the internal test"). */
    fun recentTopicPhrase(previousWord: String): String? {
        val pv = previousWord.lowercase().trim { !it.isLetter() }
        if (pv !in listOf("to", "into", "from", "on")) return null
        val now = System.currentTimeMillis() / 1000.0
        val pair = HashMap<String, Pair<String, Double>>()
        fun content(t: String): Boolean { val l = t.lowercase(); return l.length >= 3 && l !in phraseFunctionWords && l !in functionWordsR8 && l.all { it.isLetter() || it == '\'' } }
        readableDatabase.rawQuery(
            "SELECT sentence, last_used FROM style_sentences WHERE last_used > ? ORDER BY last_used DESC LIMIT 400;",
            arrayOf((now - 3 * 86400).toString())
        ).use { c ->
            while (c.moveToNext()) {
                val hours = maxOf(0.0, (now - c.getDouble(1)) / 3600.0)
                val w = 1 + 6 * Math.pow(0.5, hours / 12)
                val toks = ctxTokens(c.getString(0))
                for (i in 1 until toks.size - 1) {
                    if (toks[i - 1].lowercase() != "the" || !content(toks[i]) || !content(toks[i + 1])) continue
                    val k = toks[i].lowercase() + " " + toks[i + 1].lowercase()
                    val e = pair[k]; pair[k] = Pair(e?.first ?: (toks[i] + " " + toks[i + 1]), (e?.second ?: 0.0) + w)
                }
            }
        }
        val best = pair.values.filter { it.second >= 5 }.maxByOrNull { it.second } ?: return null
        return "the " + best.first
    }

    fun recentTopicWords(prefix: String, limit: Int = 1): List<String> {
        val lp = prefix.lowercase()
        if (lp.length < 2) return emptyList()
        val now = System.currentTimeMillis() / 1000.0
        val single = HashMap<String, Pair<String, Double>>()
        readableDatabase.rawQuery(
            "SELECT sentence, last_used FROM style_sentences WHERE last_used > ? ORDER BY last_used DESC LIMIT 400;",
            arrayOf((now - 3 * 86400).toString())
        ).use { c ->
            while (c.moveToNext()) {
                val hours = maxOf(0.0, (now - c.getDouble(1)) / 3600.0)
                val w = 1 + 6 * Math.pow(0.5, hours / 12)
                for (tok in ctxTokens(c.getString(0))) {
                    val l = tok.lowercase()
                    if (l.length < 3 || !l.all { it.isLetter() || it == '\'' }) continue
                    if (commonEnglishWordSet.contains(l) || (typoCorrector.rank(l) ?: Int.MAX_VALUE) < 1500) continue
                    if (!l.startsWith(lp) || l == lp) continue
                    val e = single[l]; single[l] = Pair(e?.first ?: tok, (e?.second ?: 0.0) + w)
                }
            }
        }
        return single.values.filter { it.second >= 5 }.sortedByDescending { it.second }.take(limit).map { it.first }
    }

    /** Full-sentence recall: the whole sentence typed before, verbatim, when the typed start (2+ words) matches. Device-only. */
    fun recalledSentence(typed: String): String? {
        val t = typed.trim()
        if (t.split(Regex("\\s+")).size < 2) return null
        val esc = t.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
        return readableDatabase.rawQuery(
            "SELECT sentence FROM style_sentences WHERE sentence LIKE ? ESCAPE '\\' AND length(sentence) > CAST(? AS INTEGER) ORDER BY count DESC, last_used DESC LIMIT 1;",
            arrayOf(esc + "%", t.length.toString())
        ).use { if (it.moveToFirst()) it.getString(0) else null }
    }

    private val starterWords = listOf("I", "Hi", "The", "Thanks", "Yes", "Hey", "Can", "Sure")
    private val fillerWords = listOf("the", "a", "to", "I", "you", "and", "it", "is", "that", "of")
    private val defaultNextWord = mapOf("the" to "same", "a" to "lot", "to" to "be", "you" to "can", "i" to "think", "and" to "then", "it" to "is", "that" to "is", "of" to "the", "is" to "it", "in" to "the", "my" to "own")
    private val starterPhrases = listOf("How are you?", "Sounds good!", "Thanks, I'll check")

    /** Pads the word pills to at least [count]: starters, next-word n-grams, frequent completions, closest matches. Never empty. */
    /** Next words after a content word nothing else knows ("quiet ", "colour "), by word shape; null when known. */
    fun contentWordFallback(previousWord: String): List<String>? {
        val p = previousWord.lowercase().trim { !it.isLetter() }
        if (p.length < 3 || !p.all { it.isLetter() }) return null
        if (commonNextWordBigrams[p] != null || contextualNextWords(p).isNotEmpty()) return null
        if (p in functionWordsR8) return null
        if (userWordPicks("", p, 1).isNotEmpty()) return null
        if (p.endsWith("ly")) return listOf("and", "to", "the")
        val adj = listOf("ful", "ous", "ive", "able", "ible", "less", "ic", "al", "ish", "est", "er")
        if (p in adjectiveWordsR8 || adj.any { p.endsWith(it) }) return listOf("and", "enough", "for")
        if (p.endsWith("ing")) return listOf("the", "to", "a")
        if (p.endsWith("ed")) return listOf("to", "the", "by")
        return listOf("and", "is", "of")
    }
    private val functionWordsR8 = setOf("the", "and", "but", "for", "nor", "yet", "with", "from", "into", "onto", "upon", "about", "over", "under", "after", "before", "than", "then", "that", "this", "these", "those", "there", "their", "they", "them", "your", "yours", "ours", "his", "her", "hers", "its", "our", "who", "whom", "whose", "which", "what", "when", "where", "why", "how", "are", "was", "were", "been", "being", "has", "had", "having", "does", "did", "doing", "can", "could", "will", "would", "shall", "should", "may", "might", "must", "not", "also", "very", "just", "only")
    private val adjectiveWordsR8 = setOf("quiet", "nice", "good", "bad", "big", "small", "happy", "sad", "busy", "free", "cool", "warm", "cold", "hot", "new", "old", "great", "fine", "late", "early", "safe", "clean", "cheap", "expensive", "beautiful", "pretty", "quick", "slow", "fast", "easy", "hard", "close", "far", "full", "empty", "tired", "sick", "ready", "sure", "glad", "sorry", "calm", "loud", "soft", "dark", "bright", "huge", "tiny", "rich", "poor", "young", "true", "real", "perfect", "amazing", "awesome", "lovely", "strange", "weird", "funny", "serious", "simple")


    // ---- Round 10: corrections unlearn the wrong word ("teh cat" fixed to "the cat") ----
    @Volatile private var lastFieldText = ""

    /** A word he typed earlier in the same text was replaced by a close variant: (wrong, corrected, previous word). */
    fun correctionPair(old: String, new: String): Triple<String, String, String>? {
        fun toks(s: String) = s.split(Regex("\\s+")).map { it.trim { ch -> !ch.isLetterOrDigit() && ch != '\'' } }.filter { it.isNotEmpty() }
        val o = toks(old); val n = toks(new)
        var i = 0
        while (i < o.size && i < n.size && o[i].equals(n[i], ignoreCase = true)) i++
        if (i >= o.size || i >= n.size) return null
        val w = o[i]; val c = n[i]; val lw = w.lowercase(); val lc = c.lowercase()
        if (lw == lc || !lw.all { it.isLetter() || it == '\'' } || !lc.all { it.isLetter() || it == '\'' }) return null
        val d = editDistance(lw, lc)
        if (d > (if (maxOf(lw.length, lc.length) <= 4) 1 else 2)) return null
        return Triple(w, c, if (i > 0) n[i - 1] else "")
    }

    fun editDistance(a: String, b: String): Int {
        if (a.isEmpty()) return b.length; if (b.isEmpty()) return a.length
        val d = Array(a.length + 1) { IntArray(b.length + 1) }
        for (i in 0..a.length) d[i][0] = i; for (j in 0..b.length) d[0][j] = j
        for (i in 1..a.length) for (j in 1..b.length) {
            val c = if (a[i - 1] == b[j - 1]) 0 else 1
            d[i][j] = minOf(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + c)
            if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i][j] = minOf(d[i][j], d[i - 2][j - 2] + 1)
        }
        return d[a.length][b.length]
    }

    /** Call with the current paragraph text when a word is committed; unlearns a word he went back and corrected. */
    fun observeFieldText(text: String): Pair<String, String>? {
        val old = lastFieldText; lastFieldText = text
        if (old.isEmpty()) return null
        val p = correctionPair(old, text) ?: return null
        return if (unlearnCorrection(p.first, p.second)) Pair(p.first, p.second) else null
    }
    fun resetFieldText() { lastFieldText = "" }

    /** Removes a mistyped word he corrected (only if learned from his typing: count <= 3); fixes remembered sentences. */
    fun unlearnCorrection(wrong: String, corrected: String): Boolean {
        invalidateOwnSentenceCache()
        val lw = wrong.lowercase(); val lc = corrected.lowercase()
        if (lw == lc || lw.isEmpty() || lc.isEmpty()) return false
        val count = readableDatabase.rawQuery("SELECT count FROM user_vocab WHERE lower = ?;", arrayOf(lw)).use { if (it.moveToFirst()) it.getInt(0) else -1 }
        if (count < 1 || count > 3) return false
        val db = writableDatabase
        db.execSQL("DELETE FROM user_vocab WHERE lower = ?;", arrayOf(lw))
        db.execSQL("DELETE FROM user_pairs WHERE prev = ? OR lower = ?;", arrayOf(lw, lw))
        db.execSQL("DELETE FROM ngrams WHERE (lower(word) = ? OR prev_word = ?) AND count <= 3;", arrayOf(lw, lw))
        val rows = ArrayList<Pair<Long, String>>()
        db.rawQuery("SELECT id, sentence FROM style_sentences WHERE instr(' ' || lower(sentence) || ' ', ?) > 0 OR instr(' ' || lower(sentence) || ' ', ?) > 0;", arrayOf(" $lw ", " $lw.")).use { c ->
            while (c.moveToNext()) rows.add(Pair(c.getLong(0), c.getString(1)))
        }
        for ((id, s) in rows) {
            val fixed = s.split(" ").joinToString(" ") { t ->
                val core = t.trim { !it.isLetterOrDigit() && it != '\'' }
                if (core.lowercase() == lw && core.isNotEmpty()) t.replaceFirst(core, corrected) else t
            }
            db.execSQL("UPDATE OR REPLACE style_sentences SET sentence = ? WHERE id = ?;", arrayOf<Any>(fixed, id))
        }
        return true
    }


    // ---- Round 10: context n-grams from his own sentences (3/2/1 words of context, recency weighted) ----
    private class OwnRows(val at: Long, val toks: List<List<String>>, val disp: List<List<String>>, val w: DoubleArray,
                          val pos: Map<String, List<IntArray>>, val bigrams: Set<String>, val trigrams: Set<String>)
    @Volatile private var ownCache: OwnRows? = null
    fun invalidateOwnSentenceCache() { ownCache = null }
    private fun ctxTokens(s: String): List<String> =
        s.split(Regex("\\s+")).map { it.trim { ch -> !ch.isLetterOrDigit() && ch != '\'' } }.filter { it.isNotEmpty() }

    private fun ownRows(): OwnRows {
        val now = System.currentTimeMillis()
        ownCache?.let { if (now - it.at < 20_000) return it }
        val toks = ArrayList<List<String>>(); val disp = ArrayList<List<String>>(); val ws = ArrayList<Double>()
        readableDatabase.rawQuery("SELECT sentence, count, last_used FROM style_sentences ORDER BY last_used DESC LIMIT 3000;", null).use { c ->
            while (c.moveToNext()) {
                val d = ctxTokens(c.getString(0) ?: continue)
                val n = c.getInt(1); val t = c.getDouble(2)
                val days = maxOf(0.0, (now / 1000.0 - t) / 86400.0)
                disp.add(d); toks.add(d.map { it.lowercase() }); ws.add(minOf(n, 5) * (1 + 2 / (1 + days)))
            }
        }
        val pos = HashMap<String, MutableList<IntArray>>(); val bi = HashSet<String>(); val tri = HashSet<String>()
        toks.forEachIndexed { ri, r ->
            r.forEachIndexed { j, t ->
                pos.getOrPut(t) { ArrayList() }.add(intArrayOf(ri, j))
                if (j + 1 < r.size) bi.add(t + " " + r[j + 1])
                if (j + 2 < r.size) tri.add(t + " " + r[j + 1] + " " + r[j + 2])
            }
        }
        val o = OwnRows(now, toks, disp, ws.toDoubleArray(), pos, bi, tri)
        ownCache = o
        return o
    }

    data class CtxWord(val word: String, val score: Double, val strong: Boolean)

    /** Next words after the typed context, best first; strong = backed by 2+ words of context or a curated continuation. */
    fun contextNextWordsScored(sentence: String): List<CtxWord> {
        val toks = ctxTokens(sentence).toMutableList()
        if (sentence.isNotEmpty() && !sentence.last().isWhitespace() && toks.isNotEmpty()) toks.removeAt(toks.size - 1)
        if (toks.isEmpty()) return emptyList()
        val low = toks.map { it.lowercase() }
        val score = HashMap<String, Double>(); val strong = HashSet<String>(); val disp = HashMap<String, String>()
        val rows = ownRows()
        for (n in minOf(3, low.size) downTo 1) {
            val key = low.takeLast(n)
            val wN = if (n == 3) 9.0 else if (n == 2) 4.0 else 1.0
            for (p in rows.pos[key[0]].orEmpty()) {
                val r = rows.toks[p[0]]; val j = p[1]
                if (j + n >= r.size || r.subList(j, j + n) != key) continue
                val nx = r[j + n]
                score[nx] = (score[nx] ?: 0.0) + wN * rows.w[p[0]]
                if (n >= 2) strong.add(nx)
                if (disp[nx] == null) disp[nx] = rows.disp[p[0]][j + n]
            }
        }
        val curated = contextualNextWords(low.takeLast(3).joinToString(" ")) + commonNextWordBigrams[low.last()].orEmpty()
        curated.forEachIndexed { k, c ->
            val lc = c.lowercase()
            score[lc] = (score[lc] ?: 0.0) + maxOf(0.5, 3 - k * 0.4); strong.add(lc)
            if (disp[lc] == null) disp[lc] = c
        }
        return score.entries.sortedByDescending { it.value }.mapNotNull { (k, v) ->
            val shown = if (k == "i") "I" else (casedDisplay(k) ?: disp[k] ?: k)
            if (!isShowablePill(shown, "") || shown.any { it.isDigit() }) null else CtxWord(shown, v, k in strong)
        }
    }

    private val phraseFunctionWords = setOf("the", "a", "an", "to", "of", "and", "for", "with", "in", "on", "at", "is", "are", "was", "were", "be", "been", "but", "or", "by", "as", "if", "so", "my", "your", "i", "you", "it", "that", "this", "we", "he", "she", "they", "me", "him", "her", "them", "us", "there", "here", "then", "than", "not", "do", "did", "have", "has", "had", "will", "would", "can", "could", "what", "which", "who", "when", "am")
    private val extraTrigrams = setOf("as soon as", "as much as", "as well as", "let me know", "thank you so", "thank you for", "see you soon", "see you later", "talk to you", "on my way", "a lot of", "in a few", "a few minutes", "at the moment", "by the way", "in the morning", "for the update", "how are you", "what do you", "do you want", "do you have", "i am going", "i will be", "i have been", "it is not", "is it possible")

    private fun ownBigramFrequent(a: String, b: String): Boolean =
        readableDatabase.rawQuery("SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE prev_word = ? AND lower(word) = ?;", arrayOf(a, b)).use { it.moveToFirst() && it.getInt(0) >= 5 }

    /** A phrase reads naturally: every word pair and triple is backed by his sentences or curated English. */
    private fun phrasePairOK(a: String, b: String): Boolean {
        if (phraseCollocations[a]?.any { it.lowercase() == b } == true) return true
        if (a in adjectiveLike && b in listOf("enough", "yet", "anymore", "really")) return true
        if (a in listOf("enough", "yet") && b in listOf("now", "today")) return true
        if (a in modalVerbs && b in modalComplements) return true
        if (b in prepositionWords && a !in phraseFunctionWords) return true
        if (a in prepositionWords && b in determinerWords) return true
        if (b in determinerWords && a in listOf("see", "get", "send", "check", "call", "want", "know", "tell", "find", "use", "read", "watch")) return true
        return false
    }

    fun phraseIsNatural(phrase: String): Boolean {
        val t = ctxTokens(phrase).map { it.lowercase().replace("’", "\'") }
        if (t.size < 2) return false
        // v1.23 (parity with Swift v1.13): a phrase never stops on a dangling function word ("quickly as").
        val lastCh = phrase.lastOrNull()
        if (t.last() in alignDanglingK && lastCh != null && lastCh.isLetterOrDigit()) return false
        val rows = ownRows()
        val cur = BooleanArray(t.size - 1)
        for (k in 0 until t.size - 1) {
            cur[k] = isStrongBigram(t[k], t[k + 1]) || phrasePairOK(t[k], t[k + 1])
            if (!cur[k] && (t[k] + " " + t[k + 1]) !in rows.bigrams) return false
        }
        for (k in 0 until t.size - 2) {
            val tri = t[k] + " " + t[k + 1] + " " + t[k + 2]
            if (tri in rows.trigrams || tri in extraTrigrams) continue
            val pairKey = t[k] + " " + t[k + 1]
            if (cur[k] && commonTwoWordNextWords[pairKey]?.any { it.equals(t[k + 2], true) } == true) continue
            if (cur[k] && phraseCollocations[pairKey]?.any { it.equals(t[k + 2], true) } == true) continue
            if (t[k + 1] == "as" && t[k + 2] == "possible") continue
            if (t[k + 1] in prepositionWords && t[k + 2] in determinerWords) continue
            return false
        }
        return true
    }

    private val alignDanglingK = setOf("and", "or", "but", "the", "a", "an", "to", "of", "in", "on", "at", "for", "with", "by", "from", "as", "if", "that", "than", "because", "so", "is", "are", "was", "were", "am", "my", "your", "our", "their", "his", "her", "its", "after", "into", "about", "without", "during", "until", "between")

    /** The longest leading part (2+ words) of a phrase that reads naturally, without a dangling tail word. */
    fun naturalPrefix(phrase: String): String? {
        val toks = phrase.split(" ").filter { it.isNotEmpty() }.toMutableList()
        while (toks.size >= 2) {
            while (toks.size > 2 && toks.last().lowercase().trim { !it.isLetter() } in phraseTailStopR9) toks.removeAt(toks.size - 1)
            val cand = toks.joinToString(" ")
            val tail = toks.last().lowercase().trim { !it.isLetter() }
            val head = toks.first().lowercase().trim { !it.isLetter() }
            val bothFunction = toks.size == 2 && head in phraseFunctionWords && tail in phraseFunctionWords && !ownBigramFrequent(head, tail)
            if (!(toks.size == 2 && tail in phraseTailStopR9 && tail != "i") && !bothFunction && phraseIsNatural(cand)) return cand
            toks.removeAt(toks.size - 1)
        }
        return null
    }

    /** Extends a lead word with the words that most often follow it in this context. */
    fun contextPhrase(context: String, lead: String, maxWords: Int = 4): String? {
        val toks = arrayListOf(lead)
        val ctx = ArrayList(phraseContextWords(context))
        val fresh = ctx.isEmpty()
        ctx.add(lead.lowercase())
        while (toks.size < maxWords) {
            val used = toks.map { it.lowercase() }.toSet()
            val nx = phraseNextWordsK(ctx, allowPersonal = !fresh).firstOrNull { it.lowercase() !in used } ?: break
            val trial = toks + nx
            if (trial.size >= 3 && !phraseIsNatural(trial.joinToString(" "))) break
            toks.add(nx)
            ctx.add(nx.lowercase())
        }
        while (toks.size > 2 && toks.last().lowercase() in phraseTailStopR9) toks.removeAt(toks.size - 1)
        if (toks.size < 2) return null
        val phrase = toks.joinToString(" ")
        val cont = phraseContinuesContext(context, phrase, trustLead = true)
        if (!cont) return null
        return phrase
    }


    // ---- Round 9: phrases built from the word pills ("quickly" -> "quickly as possible") ----
    private val phraseTailStopR9 = setOf("the", "a", "an", "to", "of", "and", "for", "with", "in", "on", "at", "is", "are", "but", "or", "by", "as", "if", "so", "my", "your", "i")

    private fun strings(sql: String, vararg args: String): List<String> {
        val out = ArrayList<String>()
        readableDatabase.rawQuery(sql, args as Array<String>).use { c -> while (c.moveToNext()) out.add(c.getString(0)) }
        return out
    }

    private fun ownContinuation(word: String, maxExtra: Int): List<String> {
        val lw = word.lowercase()
        val sentences = strings("SELECT sentence FROM style_sentences WHERE instr(' ' || lower(sentence) || ' ', ?) > 0 ORDER BY count DESC, last_used DESC LIMIT 6;", " " + lw + " ")
        val enders = ".,!?;:"
        for (s in sentences) {
            val toks = s.trim().split(" ").filter { it.isNotEmpty() }
            val i = toks.indexOfFirst { it.lowercase() == lw }
            if (i < 0 || i >= toks.size - 1) continue
            val out = ArrayList<String>()
            for (t in toks.drop(i + 1)) { out.add(t); if (t.last() in enders || out.size >= maxExtra) break }
            val last = out.last().trim { it in enders }
            if (last.isEmpty()) continue
            out[out.size - 1] = last
            return out
        }
        return emptyList()
    }

    /** Likely next words after a word: his own pairs, n-grams, curated continuations, then word-shape guesses. */
    fun nextWordsAfter(word: String): List<String> {
        val w = word.lowercase().trim { !it.isLetter() && it != '\'' }
        if (w.isEmpty()) return emptyList()
        val all = ArrayList<String>()
        all += userWordPicks("", w, 3)
        all += strings("SELECT word FROM ngrams WHERE prev_word = ? AND word != '' ORDER BY count DESC LIMIT 4;", w)
        all += contextualNextWords(w)
        all += commonNextWordBigrams[w].orEmpty()
        all += contentWordFallback(w).orEmpty()
        val seen = HashSet<String>()
        return all.map { if (it.lowercase() == "i") "I" else it }
            .filter { it.lowercase() != w && it.none { ch -> ch.isDigit() } && seen.add(it.lowercase()) && isShowablePill(it, "") }
    }

    private fun buildPhrase(lead: String, variant: Int, maxWords: Int): String? {
        val lw = lead.lowercase()
        val tokens = arrayListOf(lead)
        val commonLead = commonEnglishWordSet.contains(lw) || (typoCorrector.rank(lw) ?: Int.MAX_VALUE) < 1500
        if (variant == 0 && !commonLead) {
            val own = ownContinuation(lw, maxWords - 1)
            if (own.isNotEmpty() && own.all { isShowablePill(it, "") && it.none { ch -> ch.isDigit() } }) tokens.addAll(own)
        }
        if (tokens.size == 1) {
            var cur = lw
            val used = hashSetOf(lw)
            while (tokens.size < 3) {
                val cands = nextWordsAfter(cur).filter { it.lowercase() !in used }
                val c = (if (tokens.size == 1) cands.getOrNull(variant) ?: cands.firstOrNull() else cands.firstOrNull()) ?: break
                tokens.add(c); used.add(c.lowercase()); cur = c.lowercase()
            }
        }
        while (tokens.size > 2 && tokens.last().lowercase() in phraseTailStopR9) tokens.removeAt(tokens.size - 1)
        return if (tokens.size >= 2) tokens.joinToString(" ") else null
    }

    /** 2-4 word phrases extending the top word pills; own sentences first, then n-grams, then common continuations. */
    fun extendWordsToPhrases(words: List<String>, prefix: String, exclude: List<String>, limit: Int = 3, maxWords: Int = 4, context: String = ""): List<String> {
        val seen = HashSet<String>()
        (exclude + words).forEach { seen.add(it.lowercase().trim()) }
        val leads = words.map { it.trim() }.filter { it.isNotEmpty() && !it.contains(' ') && !it.startsWith("ⓘ") && isShowablePill(it, prefix) }.take(3)
        if (prefix.isNotEmpty() && isRepeatedLetterMash(prefix)) return emptyList()
        val out = ArrayList<String>()
        var ctxBase = context
        if (prefix.isNotEmpty() && ctxBase.lowercase().endsWith(prefix.lowercase())) ctxBase = ctxBase.dropLast(prefix.length)
        val junctionCtxE = if (ctxBase.isEmpty() || ctxBase.endsWith(" ")) ctxBase else "$ctxBase "
        for (variant in 0..1) for (lead in leads) {
            if (out.size >= limit) return out
            val built = if (variant == 0) (contextPhrase(ctxBase, lead, maxWords) ?: buildPhrase(lead, 0, maxWords)) else buildPhrase(lead, variant, maxWords)
            val p = built?.let { naturalPrefix(it) }
            if (p != null && phraseContinuesContext(junctionCtxE, p, trustLead = true) && seen.add(p.lowercase())) out.add(p)
        }
        // A request ("can you send me the ...") with nothing better: finish the noun politely ("details please").
        if (out.isEmpty()) {
            val lc = " " + ctxBase.lowercase() + " "
            if (listOf(" can you ", " could you ", " would you ", " please ", " send me ", " share the ", " give me ").any { lc.contains(it) }) {
                for (lead in leads.take(2)) if (lead.lowercase() !in phraseFunctionWords) {
                    val p = "$lead please"
                    if (seen.add(p.lowercase())) out.add(p)
                }
            }
        }
        return out
    }

    fun guessWords(prefix: String, previousWord: String, atStart: Boolean, have: List<String>, count: Int = 3): List<String> {
        if (prefix.isEmpty() && !atStart) {
            contentWordFallback(previousWord)?.let { cf ->
                val seenC = HashSet<String>()
                // Words he has typed after this word come before generic guesses ("zorbex" -> "cat").
                val own = userWordPicks("", previousWord, 3)
                return (own + have + cf).filter { seenC.add(it.lowercase()) }.take(maxOf(count, have.size))
            }
        }
        val out = ArrayList<String>()
        val seen = HashSet<String>()
        fun add(w: String) { val t = w.trim(); if (t.isNotEmpty() && seen.add(t.lowercase())) out.add(t) }
        val lp = prefix.lowercase()
        val fix0 = if (prefix.isEmpty()) null else (typoCorrection(prefix) ?: typoCorrection(prefix, isPartial = true))?.lowercase()
        have.filter { w ->
            if (prefix.isEmpty()) true else {
                val lw = w.lowercase()
                lw == lp || (fix0 != null && lw == fix0) || (lw.startsWith(lp) && isPresentableWord(lw))
            }
        }.forEach(::add)
        if (fix0 != null && fix0 != lp && out.size < count) add(fix0); /* v1.50: personal completions take slots 2-3 */ if (prefix.isNotEmpty()) { var slot = minOf(1, out.size); for (w in userWordPicks(prefix, previousWord, 3)) { if (slot >= 3) break; if (seen.add(w.lowercase())) { out.add(slot, w); slot++ } } }
        fun completes() = out.any { it.lowercase().startsWith(lp) && it.length > prefix.length }
        if (out.size >= count && (prefix.isEmpty() || isKnownWord(prefix) || completes())) return out
        val prev = previousWord.lowercase().trim { !it.isLetter() && it != '\'' }
        if (prefix.isEmpty()) {
            if (atStart || prev.isEmpty()) starterWords.forEach(::add)
            if (prev.isNotEmpty()) {
                contextualNextWords(prev).forEach(::add)
                (commonNextWordBigrams[prev] ?: emptyList()).forEach(::add)
                prefixMatches("", prev, limit = 6, includeUncensoredFallback = false).forEach(::add)
            }
            topWords(10).forEach(::add)
            fillerWords.forEach(::add)
        } else {
            typoCorrector.topCompletions(prefix, 6).forEach(::add)
            englishCompletions(prefix, 6).forEach(::add)
            if (out.size < count) fuzzyWordMatches(prefix, limit = 6).filter { it.lowercase().startsWith(lp.take(2)) }.forEach(::add)
            if (out.size < count) fillerWords.forEach(::add)
            // Only complete real words (or ones he learned): never the typed fragment or a misspelling.
            out.removeAll { it.lowercase() == lp && !(isPresentableWord(lp) && shouldEchoTypedWord(lp)) }
        }
        return out.take(maxOf(count, have.size))
    }

    /** True when a pill is made only of complete real words (dictionary or learned): never a typed
     *  fragment ("qui", "th") or a misspelling ("quicly"). Digits and contractions are fine. */
    // v1.32: learned non-words that are clear corruptions (edit distance 2-3) of a dictionary word, sharing its
    // first two letters and last letter ("iterebary" -> "itinerary"). Dictionary words, protected words, brands,
    // capitalised names he typed, words used 3+ times, inflections ("completions") and compounds ("backspace") stay.
    private val corruptionCache = HashMap<String, Boolean>()
    fun isLearnedCorruption(word: String): Boolean {
        val lw = word.lowercase()
        if (lw.length < 7 || !lw.all { it in 'a'..'z' }) return false
        synchronized(corruptionCache) { corruptionCache[lw]?.let { return it } }
        val r = computeLearnedCorruption(lw)
        synchronized(corruptionCache) { if (corruptionCache.size > 2000) corruptionCache.clear(); corruptionCache[lw] = r }
        return r
    }

    private fun vocabCountAndDisplay(lw: String): Pair<Int, String?> =
        readableDatabase.rawQuery("SELECT count, display FROM user_vocab WHERE lower = ? LIMIT 1;", arrayOf(lw)).use {
            if (it.moveToFirst()) Pair(it.getInt(0), it.getString(1)) else Pair(0, null)
        }

    private fun computeLearnedCorruption(lw: String): Boolean {
        if (typoCorrector.contains(lw) || commonEnglishWordSet.contains(lw) || protectedWords.contains(lw)) return false
        if (BRAND_CASING.containsKey(lw)) return false
        val (cnt, disp) = vocabCountAndDisplay(lw)
        if (disp != null && disp.firstOrNull()?.isUpperCase() == true) return false
        if (cnt >= 3) return false
        return typoCorrector.isCorruptionOfDictionaryWord(lw)
    }

    fun isShowablePill(item: String, typedPrefix: String): Boolean {
        val t = item.trim()
        if (t.isEmpty()) return false
        val typed = typedPrefix.lowercase()
        val tokens = t.split(" ").filter { it.isNotEmpty() }
        if (tokens.size == 1) {
            val lw = t.lowercase().trim { !it.isLetterOrDigit() && it != '\'' && it != '\u2019' }
            if (lw.isEmpty()) return false
            // v1.32: a learned typo/corruption ("iterebary") is never a word suggestion, even if it is in his history.
            if (lw.length >= 3 && isLearnedCorruption(lw)) return false
            if (userVocabHas(lw)) return true
            if (lw.any { it.isDigit() }) return false
            if (lw.contains('\'') || lw.contains('\u2019')) return true
            if (typed.isNotEmpty() && lw == typed) return isPresentableWord(lw) && shouldEchoTypedWord(lw)
            // v1.27 (parity with Swift v1.11 + v1.24/v1.26): never show a shorter partial of what he is typing
            // ("sugges" while typing "suggesti"), unless it is the correction of an extra-letter typo ("untill" -> "until").
            if (typed.isNotEmpty() && lw.length < typed.length && typed.startsWith(lw)) {
                val fix = (typoCorrection(typed, isPartial = true) ?: typoCorrection(typed))?.lowercase()
                if (lw != fix) return false
            }
            return isPresentableWord(lw)
        }
        for (tok in tokens) {
            val lw = tok.lowercase().trim { !it.isLetterOrDigit() && it != '\'' && it != '\u2019' }
            if (lw.length == 1 && lw != "a" && lw != "i") return false
            if (lw.isEmpty() || lw.length == 1 || lw.any { it.isDigit() } || lw.contains('\'') || lw.contains('\u2019') || tok.contains('@')) continue
            if (isLearnedCorruption(lw)) return false
            if (userVocabHas(lw)) continue
            if (!isPresentableWord(lw)) return false
        }
        return true
    }

    /** A word fit to be shown or built on: not a typo the corrector would fix. */
    fun isPresentableWord(word: String): Boolean {
        val lw = word.lowercase()
        if (lw.isEmpty()) return false
        if (userVocabHas(lw)) return true
        if (lw in VULGAR_WORDS) return false   // 1.6: only when he typed it himself
        return typoCorrection(lw) == null && (isKnownWord(lw) || lw.length <= 2)
    }

    /** One low-confidence phrase so the phrase row is never empty. */
    fun guessPhrase(
        candidates: List<String>, sentence: String, hasTrailingSpace: Boolean, prefix: String,
        previousWord: String, topWords: List<String>, maxWords: Int = 6
    ): String? {
        val atStart = sentence.isBlank()
        val typed = prefix.lowercase()
        val prev = previousWord.lowercase()
        if (typed.isNotEmpty() && isRepeatedLetterMash(typed)) return null
        for (raw in candidates) {
            val phrase = raw.trim()
            val tokens = phrase.split(Regex("\\s+")).map { it.lowercase().trim { c -> !c.isLetterOrDigit() && c != '\'' } }.filter { it.isNotEmpty() }
            val first = tokens.firstOrNull() ?: continue
            if (tokens.size > maxWords) continue
            if (!atStart && tokens.size < 2) continue
            if (typed.isNotEmpty() && !first.startsWith(typed)) continue
            if (prev.isNotEmpty() && typed.isEmpty() && prev in tokens) continue
            val clean = tokens.all { t ->
                val letters = t.filter { it.isLetter() }
                letters.isEmpty() || typoCorrection(letters) == null
            }
            val phraseCtx = when {
                atStart -> ""
                typed.isNotEmpty() && sentence.lowercase().endsWith(typed) -> sentence.dropLast(typed.length)
                else -> sentence
            }
            if (clean && phraseContinuesContext(phraseCtx, phrase, trustLead = false)) return phrase
        }
        if (atStart) {
            topWords.firstOrNull { it.lowercase() in phraseOpeners }?.let { lead ->
                contextPhrase("", lead, 3)?.let { return it }
            }
            return "I am"
        }
        // Never build a phrase on a misspelled partial word ("quicly the").
        var lead: String? = topWords.firstOrNull { w ->
            val lw = w.lowercase()
            isPresentableWord(lw) && (typed.isEmpty() || lw.startsWith(typed))
        }
        if (lead == null && typed.isNotEmpty()) {
            val fix = typoCorrection(typed) ?: typoCorrection(typed, isPartial = true)
            if (fix != null && fix.lowercase() != typed) lead = fix
        }
        if (lead == null && typed.isNotEmpty() && typoCorrection(typed) == null && isKnownWord(typed)) lead = prefix
        val leadWord = lead?.trim() ?: return null
        val phraseCtx = if (typed.isNotEmpty() && sentence.lowercase().endsWith(typed)) sentence.dropLast(typed.length) else sentence
        contextPhrase(phraseCtx, leadWord, 3)?.let { return it }
        val l = leadWord.lowercase()
        val next = phraseNextWordsK(phraseContextWords(phraseCtx) + l).firstOrNull()
        if (next != null && next.lowercase() != l) {
            val built = "$leadWord $next"
            if (phraseContinuesContext(phraseCtx, built, trustLead = true)) return built
        }
        return null
    }

    private fun isStrongBigram(prev: String, word: String): Boolean {
        if (prev.isEmpty()) return false
        if (commonNextWordBigrams[prev]?.any { it.lowercase() == word } == true) return true
        if (contextualNextWords(prev).any { it.lowercase() == word }) return true
        return readableDatabase.rawQuery(
            "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE prev_word = ? AND lower(word) = ?;", arrayOf(prev, word)
        ).use { it.moveToFirst() && it.getInt(0) >= 2 }
    }

    /**
     * Phrase gate (round 7b policy): mid-word the first word must complete the typed letters; after a space
     * the first word must be a top-6 next word or a strong bigram; at the start a conversation or common
     * words; no off-topic tails ("see the pen"), typos or repeats.
     */
    fun relevantPhrases(
        phrases: List<String>, sentence: String, hasTrailingSpace: Boolean, prefix: String,
        previousWord: String, topWords: List<String>, hasConversation: Boolean, maxWords: Int = 6, limit: Int = 3,
        contextText: String = ""
    ): List<String> {
        val atStart = sentence.isBlank()
        val midWord = !atStart && !hasTrailingSpace && prefix.isNotEmpty()
        val agree = topWords.take(6).map { it.lowercase() }.toSet()
        val prev = previousWord.lowercase()
        val typed = prefix.lowercase().trim { !it.isLetterOrDigit() }
        val maxWords = minOf(maxWords, 6) // hard cap: phrase suggestions <= 6 words
        val ctxTokens = contextText.lowercase().split(Regex("[^\\p{L}']+")).filter { it.isNotEmpty() }.toSet()
        val phraseCtx = when {
            atStart -> ""
            midWord && typed.isNotEmpty() && sentence.lowercase().endsWith(typed) -> sentence.dropLast(typed.length)
            else -> sentence
        }
        val seen = HashSet<String>()
        val out = ArrayList<String>()
        for (raw in phrases) {
            val phrase = completionPhrase(raw, phraseCtx)?.trim() ?: continue
            val tokens = phrase.split(Regex("\\s+")).map { it.lowercase().trim { c -> !c.isLetterOrDigit() && c != '\'' && c != '’' } }
                .filter { it.isNotEmpty() }
            val first = tokens.firstOrNull() ?: continue
            if (tokens.size > maxWords || !seen.add(phrase.lowercase())) continue
            if (midWord) {
                if (tokens.size < 2 || !first.startsWith(typed) || first == typed) continue
                if (first !in agree && (typoCorrector.rank(first) ?: Int.MAX_VALUE) >= 3000) continue
            } else if (!atStart) {
                if (tokens.size < 2) continue
                if (first !in agree && !isStrongBigram(prev, first)) continue
                if (prev.isNotEmpty() && prev in tokens) continue
            }
            if (!(atStart && hasConversation)) {
                val checked = if (atStart) tokens else tokens.drop(1)
                val supported = checked.all { t ->
                    val letters = t.filter { it.isLetter() || it == '\'' || it == '’' }
                    when {
                        letters.isEmpty() || t.any { it.isDigit() } -> true
                        (typoCorrector.rank(letters) ?: Int.MAX_VALUE) < 1500 -> true
                        letters in ctxTokens -> true
                        else -> userWordCount(letters) >= 1 || userVocabHas(letters)
                    }
                }
                if (!supported) continue
            }
            val clean = tokens.all { t ->
                val letters = t.filter { it.isLetter() || it == '\'' || it == '’' }
                when {
                    letters.isEmpty() || t.any { it.isDigit() } -> true
                    letters.contains('\'') || letters.contains('’') -> true
                    typoCorrection(letters) != null -> false
                    else -> letters.length == 1 || isValidWord(letters)
                }
            }
            if (!clean) continue
            // v1.23 (parity with Swift v1.13/v1.15): the phrase has to continue the words already typed.
            val leadIsPill = first in agree || (midWord && first.startsWith(typed))
            if (!phraseContinuesContext(phraseCtx, phrase, leadIsPill)) continue
            out.add(phrase)
            if (out.size == limit) break
        }
        return out
    }

    fun shouldEchoTypedWord(word: String): Boolean {
        val lower = word.trim().lowercase()
        if (lower.isEmpty() || !isKnownWord(lower)) return false
        val inCommonSet = commonEnglishWordSet.contains(lower)
        if (lower.length <= 3 && !inCommonSet && !validTwoLetterWords.contains(lower)) return false
        val own = typoCorrector.rank(lower) ?: Int.MAX_VALUE
        if (inCommonSet || (lower.length >= 4 && own < 1500)) return true  // "than" even though "thanks" is common
        val longer = typoCorrector.bestCompletionRank(lower)
        if (longer != null && longer < own) return false
        return true
    }

    fun isKnownWord(word: String): Boolean {
        val lower = word.trim().lowercase()
        if (lower.isNotEmpty() && userVocabHas(lower)) return true
        if (lower.isEmpty() || commonTypoCorrections.containsKey(lower)) return false
        if (commonEnglishWordSet.contains(lower)) return true
        // Real dictionary words ("quite") are known even if never typed; typos the history learned
        // by mistake ("adn") are not.
        if (typoCorrector.isCommonWord(lower) || protectedWords.contains(lower)) return true
        if (typoCorrection(lower) != null) return false
        return readableDatabase.rawQuery(
            "SELECT 1 FROM ngrams WHERE lower(word) = ? LIMIT 1;",
            arrayOf(lower)
        ).use { c -> c.moveToFirst() }
    }


    fun englishCompletions(prefix: String, limit: Int = 3): List<String> {
        val lower = prefix.trim().lowercase()
        if (lower.length < 2) return emptyList()
        return commonEnglishWords
            .filter { it.lowercase().startsWith(lower) && it.lowercase() != lower }
            .take(limit)
    }

    fun fuzzyWordMatches(input: String, limit: Int = 3): List<String> {
        val target = input.trim().lowercase()
        if (target.isEmpty()) return emptyList()

        val userPool = mutableListOf<String>()
        readableDatabase.rawQuery(
            """
            SELECT word FROM ngrams
            GROUP BY lower(word)
            ORDER BY SUM(count) DESC, MAX(last_used) DESC
            LIMIT 250;
            """.trimIndent(),
            null
        ).use { c ->
            while (c.moveToNext()) userPool.add(c.getString(0))
        }

        val seen = HashSet<String>()
        val rankedPool = ArrayList<String>(commonEnglishWords.size + userPool.size)
        for (w in commonEnglishWords + userPool) {
            if (seen.add(w.lowercase())) rankedPool.add(w)
        }

        return rankedPool.mapIndexedNotNull { idx, candidate ->
            val lower = candidate.lowercase()
            if (lower == target) return@mapIndexedNotNull null
            val dist = qwertyEditDistance(target, lower)
            val prefixBonus = when {
                lower.startsWith(target) -> -0.9
                lower.firstOrNull() == target.firstOrNull() -> -0.2
                else -> 0.0
            }
            val subseqBonus = if (isSubsequence(target, lower)) -0.25 else 0.0
            val freqPenalty = idx * 0.0025
            candidate to (dist + prefixBonus + subseqBonus + freqPenalty)
        }
            .sortedBy { it.second }
            .take(limit)
            .map { it.first }
    }

    private fun isSubsequence(sub: String, full: String): Boolean {
        if (sub.length > full.length) return false
        var i = 0
        for (ch in full) {
            if (i < sub.length && sub[i] == ch) i++
        }
        return i == sub.length
    }

    private fun qwertyEditDistance(a: String, b: String): Double {
        if (a.isEmpty()) return b.length.toDouble()
        if (b.isEmpty()) return a.length.toDouble()
        val dp = Array(a.length + 1) { DoubleArray(b.length + 1) }
        for (i in 0..a.length) dp[i][0] = i.toDouble()
        for (j in 0..b.length) dp[0][j] = j.toDouble()
        for (i in 1..a.length) {
            for (j in 1..b.length) {
                if (a[i - 1] == b[j - 1]) {
                    dp[i][j] = dp[i - 1][j - 1]
                } else {
                    val c1 = qwertyCoords[a[i - 1]]
                    val c2 = qwertyCoords[b[j - 1]]
                    val subCost = if (c1 != null && c2 != null &&
                        hypot(c1.first - c2.first, c1.second - c2.second) <= 1.5
                    ) 0.45 else 1.0
                    val delCost = if (i >= 2 && a[i - 1] == a[i - 2]) 0.35 else 1.0
                    val insCost = if (j >= 2 && b[j - 1] == b[j - 2]) 0.35 else 1.0
                    var best = min(dp[i - 1][j - 1] + subCost, min(dp[i - 1][j] + delCost, dp[i][j - 1] + insCost))
                    if (i >= 2 && j >= 2 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
                        best = min(best, dp[i - 2][j - 2] + 0.55)
                    }
                    dp[i][j] = best
                }
            }
        }
        return dp[a.length][b.length]
    }
    /** 1.8: how often he typed this word after any previous word. */
    fun typedWordCount(lower: String): Int =
        readableDatabase.rawQuery("SELECT COALESCE(SUM(count),0) FROM ngrams WHERE word = ? COLLATE NOCASE;", arrayOf(lower)).use { if (it.moveToFirst()) it.getInt(0) else 0 }

    /** 1.8 (mirrors refineWordRow on the Mac/iOS): no URL fragments; words of 5+ letters already in the sentence go
     *  behind fresh ones; at a 2-3 letter prefix a rare word he barely typed gives its slot to a very common completion. */

    /** 1.8: lead with exact typed letters, then completions; add noun "'s" forms (Yesterday -> Yesterday's). */
    private val POSSESSIVE_NOUNS = setOf("yesterday","today","tomorrow","tonight","week","month","year","weekend","morning","evening","night","everyone","everybody","someone","somebody","nobody","anyone","anybody","mom","dad","mother","father","brother","sister","friend","wife","husband","company","team","client","customer","agent","owner","people","children","world","country","city","government","family","doctor","teacher","manager")
    fun moreCompletions(words: List<String>, prefix: String, minTotal: Int = 7): List<String> {
        val lp = prefix.lowercase()
        if (lp.length < 2 || prefix.any { it.isWhitespace() } || words.size >= minTotal) return words
        val out = words.toMutableList()
        val curlyApos = "’"
        val seen = words.map { it.lowercase().replace(curlyApos, "'") }.toMutableSet()
        val cap = prefix.firstOrNull()?.isUpperCase() == true
        fun addCased(w: String) {
            val lw = w.lowercase()
            if (!seen.add(lw) || !isShowablePill(w, prefix) || lw in VULGAR_WORDS) return
            out.add(if (cap) lw.replaceFirstChar { it.uppercaseChar() } else lw)
        }
        for (w in (typoCorrector.topCompletions(lp, 16) + prefixMatches(lp, "", 14, false, ""))) {
            val lw = w.lowercase()
            if (!lw.startsWith(lp) || lw == lp) continue
            addCased(w)
            if (out.size >= minTotal) return out
        }
        if (out.size < minTotal && lp.length >= 3) {
            val shorter = lp.dropLast(1)
            for (w in typoCorrector.topCompletions(shorter, 16)) {
                val lw = w.lowercase()
                val share = lw.zip(lp).takeWhile { it.first == it.second }.count()
                if (share < minOf(3, lp.length - 1) || lw == lp) continue
                addCased(w)
                if (out.size >= minTotal) return out
            }
            val stem2 = lp.take(2)
            for (w in neighborTypoMatches(prefix, "", 8)) {
                if (!w.lowercase().startsWith(stem2)) continue
                addCased(w)
                if (out.size >= minTotal) return out
            }
        }
        return out
    }

    fun withLiteralAndPossessives(words: List<String>, prefix: String): List<String> {
        val raw = prefix
        if (raw.isEmpty() || raw.any { it.isWhitespace() }) return words
        val out = mutableListOf<String>()
        val seen = mutableSetOf<String>()
        val apos = "'"
        val curly = "’"
        fun add(w: String) {
            val k = w.lowercase().replace(curly, apos)
            if (seen.add(k)) out.add(w)
        }
        if (!isRepeatedLetterMash(raw)) add(raw)   // literal first, even if a fragment; never a held-key mash
        casedDisplay(raw)?.let { b -> if (b != raw && b.equals(raw, ignoreCase = true)) out.add(b) }
        val cap = raw.firstOrNull()?.isUpperCase() == true
        fun cased(w: String): String {
            BRAND_CASING[w.lowercase()]?.let { b -> if (userDisplay(w.lowercase())?.drop(1)?.any { it.isUpperCase() } != true) return b }
            if (!cap || w.isEmpty()) return w
            if (w.lowercase() == raw.lowercase()) return raw
            return w.replaceFirstChar { it.uppercaseChar() }
        }
        for (w in words) {
            val lw = w.lowercase()
            if (lw == raw.lowercase()) continue
            val cw = cased(w)
            add(cw)
            val hasApos = lw.contains(apos) || lw.contains(curly)
            if (cap && lw in POSSESSIVE_NOUNS && cw.length >= 4 && !lw.endsWith("s") && !hasApos) {
                val poss = cw + apos + "s"
                if (poss.lowercase().startsWith(raw.lowercase()) || lw.startsWith(raw.lowercase())) add(poss)
            }
        }
        if (cap) {
            val lp = raw.lowercase()
            for (noun in POSSESSIVE_NOUNS) {
                if (noun.startsWith(lp) && noun.length > lp.length && !noun.endsWith("s")) {
                    val cw = cased(noun)
                    add(cw)
                    add(cw + apos + "s")
                }
            }
        }
        return out
    }

    fun refineWordRow(words: List<String>, prefix: String, sentence: String): List<String> {
        val lp = prefix.lowercase()
        fun junk(w: String) = w.contains("/") || w.contains("@") || w.lowercase().contains(".com") || w.contains("_")
        var out = words.filter { !junk(it) || it.lowercase() == lp }.toMutableList()
        if (out.isEmpty()) return words
        if (lp.isEmpty()) return out
        val before = sentence.lowercase().dropLast(lp.length).split(Regex("[^\\p{L}']+")).filter { it.length >= 5 }.toSet()
        if (before.isNotEmpty()) {
            val fresh = out.filter { it.lowercase() !in before }; val again = out.filter { it.lowercase() in before }
            if (fresh.isNotEmpty()) out = (fresh + again).toMutableList()
        }
        if (lp.length in 2..3 && out.size >= 3) {
            val pool = typoCorrector.topCompletions(lp, 4).filter { w -> (typoCorrector.rank(w) ?: 99999) <= 400 && out.take(3).none { it.lowercase() == w } }.toMutableList()
            for (slot in listOf(2, 1)) {
                if (pool.isEmpty()) break
                val w = out[slot]; val r = typoCorrector.rank(w) ?: 99999
                if (r > 1500 && maxOf(userVocabCount(w.lowercase()), typedWordCount(w.lowercase())) < 3) {
                    val c = pool.removeAt(0)
                    out.removeAll { it.lowercase() == c }
                    out.add(minOf(slot, out.size), c)
                }
            }
        }
        // First word of a sentence: a usual opener ("Based", "Instead") gets slot 3 over a mid-sentence word.
        val head = sentence.dropLast(lp.length).trimEnd(' ')
        val atStart = head.isEmpty() || head.endsWith(".") || head.endsWith("!") || head.endsWith("?") || head.endsWith("\n")
        if (atStart && lp.length in 1..3 && out.size >= 3) {
            val shown = out.take(3).map { it.lowercase() }.toSet()
            val opener = sentenceOpeners.firstOrNull { o -> o.lowercase().startsWith(lp) && o.lowercase() != lp && o.lowercase() !in shown }
            val w = out[2].lowercase()
            if (opener != null && sentenceOpeners.none { it.lowercase() == w } &&
                (maxOf(userVocabCount(w), typedWordCount(w)) < 5 || (typoCorrector.rank(opener) ?: 99999) < (typoCorrector.rank(w) ?: 99999))) {
                out.removeAll { it.lowercase() == opener.lowercase() }
                out.add(2, if (prefix.first().isUpperCase()) opener else opener.lowercase())
            }
        }
        return out
    }
    private val sentenceOpeners = listOf("I", "The", "It", "This", "That", "We", "You", "They", "There", "What", "When", "How", "Why", "Where", "Can", "Could", "Would", "Will", "Do", "Did", "Is", "Are", "Was", "If", "In", "On", "At", "As", "After", "Also", "And", "But", "By", "So", "For", "From", "Just", "Let", "Maybe", "My", "No", "Not", "Now", "Ok", "Please", "Sorry", "Thanks", "Then", "Yes", "Hi", "Hello", "Hey", "Because", "Before", "Since", "Well", "Sure", "All", "Any", "Anyway", "Actually", "Again", "Instead", "Based", "Besides", "Basically")

    fun userVocabCount(lower: String): Int =
        readableDatabase.rawQuery("SELECT count FROM user_vocab WHERE lower = ? LIMIT 1;", arrayOf(lower)).use { if (it.moveToFirst()) it.getInt(0) else 0 }

    /** 1.7: his usage decides between near-ties (more-typed first); if he typed neither, dictionary frequency ("qui" -> quite). */
    fun preferCommonPrefixOrder(words: List<String>, prefix: String): List<String> {
        if (prefix.length < 3) return words
        val out = words.toMutableList()
        for ((a, b) in listOf("quite" to "quiet")) {
            val ia = out.indexOfFirst { it.lowercase() == a }; val ib = out.indexOfFirst { it.lowercase() == b }
            if (ia < 0 || ib < 0) continue
            // Typed once or twice (e.g. accepted suggestions) is not his usage yet.
            var ca = userVocabCount(a); var cb = userVocabCount(b)
            if (ca < 3) ca = 0; if (cb < 3) cb = 0
            val aFirst: Boolean? = when {
                ca != cb -> ca > cb
                ca == 0 -> { val ra = typoCorrector.rank(a) ?: Int.MAX_VALUE; val rb = typoCorrector.rank(b) ?: Int.MAX_VALUE; if (ra != rb) ra < rb else null }
                else -> null
            }
            if (aFirst != null && aFirst != (ia < ib)) { val t = out[ia]; out[ia] = out[ib]; out[ib] = t }
        }

        // 1.10: with no real usage, pin quite as the first qui* completion (after the literal).
        val lp = prefix.lowercase()
        if (lp == "qui" || lp.startsWith("qui")) {
            var ca = userVocabCount("quite"); var cb = userVocabCount("quiet")
            if (ca < 3) ca = 0; if (cb < 3) cb = 0
            if (ca == 0 && cb == 0) {
                val iq = out.indexOfFirst { it.equals("quite", ignoreCase = true) }
                if (iq >= 0) {
                    val lit = out.firstOrNull()?.equals(lp, ignoreCase = true) == true
                    val dest = if (lit) 1 else 0
                    if (iq != dest) { val item = out.removeAt(iq); out.add(minOf(dest, out.size), item) }
                }
            }
        }
        return out
    }


    // ---- v1.23 Android parity with Swift v1.13-v1.16: phrases continue the words already typed,
    // grammar junction guard, held-key mash filtering, near-duplicate phrase dedupe. ----
    private val clauseIdioms = setOf(
        "good morning", "good afternoon", "good evening", "good night", "good day", "good grief",
        "see you", "thank you", "thanks so", "of course", "right now", "right away",
        "long time", "long story", "no problem", "no worries", "just asking", "just checking",
        "you were", "you are", "next time", "how are", "nice to", "sounds good"
    )
    private val adjectiveLike = setOf(
        "good", "bad", "sure", "ready", "able", "free", "clear", "fine", "great", "nice", "right", "wrong",
        "late", "early", "hard", "easy", "busy", "available", "possible", "true", "happy", "sorry", "done",
        "long", "short", "big", "small", "new", "old", "same", "real", "ok", "okay", "tired", "sick",
        "better", "worse", "open", "full", "strong", "safe", "glad", "afraid"
    )
    private val beNegations = setOf("not", "never", "aren't", "isn't", "wasn't", "weren't", "ain't", "arent", "isnt", "wasnt", "werent")
    private val doNegations = setOf("don't", "doesn't", "didn't", "dont", "doesnt", "didnt")
    private val negationWords = setOf(
        "not", "no", "never", "aren't", "isn't", "wasn't", "weren't", "ain't", "don't", "doesn't", "didn't",
        "can't", "won't", "couldn't", "wouldn't", "shouldn't", "haven't", "hasn't", "hadn't", "cannot",
        "arent", "isnt", "wasnt", "werent", "dont", "doesnt", "didnt", "cant", "wont"
    )
    private val looseLinkers = setOf("and", "but", "so", "then", "or", "because", "if", "when", "also")
    private val prepositionWords = setOf("of", "from", "to", "for", "with", "on", "in", "at", "by", "about", "into", "over", "after", "before")
    private val determinerWords = setOf("the", "a", "an", "this", "that", "these", "those", "my", "your", "his", "her", "our", "their", "its")
    private val modalVerbs = setOf("can", "could", "will", "would", "should", "may", "might", "must")
    private val modalComplements = setOf("see", "do", "get", "go", "be", "call", "check", "send", "help", "make", "let", "have", "know", "try", "find", "tell")
    private val phraseOpeners = setOf(
        "i", "hi", "hello", "hey", "the", "thanks", "thank", "yes", "no", "ok", "okay", "can", "could",
        "sure", "please", "sorry", "let", "we", "you", "it", "this", "that", "how", "what", "when", "where",
        "why", "just", "so", "and", "but", "oh", "well", "maybe", "i'm", "i'll", "it's"
    )
    private val phraseCollocations = mapOf(
        "on my" to listOf("way", "phone", "end", "side"),
        "on the" to listOf("way", "phone", "other", "same"),
        "from the" to listOf("start", "beginning", "same", "other", "last"),
        "from this" to listOf("one", "point", "moment", "side"),
        "in the" to listOf("morning", "meantime", "office", "end"),
        "you can" to listOf("see", "do", "get", "call", "check", "send"),
        "can see" to listOf("the", "it", "that", "how"),
        "as you" to listOf("can", "know", "said", "wish", "want"),
        "to the" to listOf("same", "office", "store", "next", "other"),
        "of the" to listOf("same", "other", "way", "one"),
        "see the" to listOf("same", "other", "rest"),
        "the same" to listOf("one", "way", "thing"),
        "good enough" to listOf("now", "today"),
        "sure yet" to listOf("about"),
        "my phone" to listOf("number"),
        "my way" to listOf("there", "home", "over")
    )
    private val imperativeVerbs = setOf(
        "use", "open", "send", "start", "try", "check", "click", "tap", "launch", "record",
        "buy", "call", "go", "make", "take", "give", "get", "show", "tell", "ask", "appreciate", "install", "update", "create", "delete", "remove", "add", "edit", "save", "share", "copy", "paste"
    )
    private val conjugatedBe = setOf("am", "is", "are", "was", "were")
    private val allModals = setOf("can", "could", "will", "would", "should", "may", "might", "must", "can't", "couldn't", "won't", "wouldn't", "shouldn't", "cannot")
    private val thirdPersonSingularVerbs = setOf(
        "goes", "makes", "works", "shows", "seems", "takes", "gives", "comes",
        "wants", "needs", "likes", "looks", "feels", "says", "knows", "thinks", "does", "has", "is"
    )
    private val toInfinitiveTriggers = setOf(
        "want", "wants", "wanted", "need", "needs", "needed", "have", "has", "had",
        "going", "try", "trying", "tried", "like", "love", "hope", "plan", "decide", "decided",
        "ready", "able", "used", "supposed", "forgot", "remember", "how", "seem", "seems", "seemed"
    )
    private val vowelSoundExceptionConsonant = listOf("user", "use", "useful", "useless", "usual", "usually", "unit", "unique", "universal", "university", "union", "one", "once", "euro", "european")
    private val consonantSoundExceptionVowel = setOf("hour", "hours", "hourly", "honest", "honestly", "honor", "honour", "heir", "herb")
    private val subjectPronouns = setOf("i", "you", "he", "she", "it", "we", "they")
    private val whWords = setOf("what", "when", "where", "why", "how", "who", "which")
    // v1.32: words before "it"/"he"/"she" after which a bare verb is grammatical.
    private val bareVerbLicensers = setOf(
        "do", "does", "did", "don't", "doesn't", "didn't", "to",
        "let", "lets", "make", "makes", "made", "making", "help", "helps", "helped", "helping",
        "see", "sees", "saw", "seen", "watch", "watched", "hear", "heard", "feel", "felt",
        "notice", "noticed", "have", "has", "had", "having"
    )
    // v1.32: base-form verbs that need -s/-es after the subject "it" / "he" / "she".
    private val thirdPersonBareVerbs = setOf(
        "fix", "make", "go", "want", "need", "know", "think", "say", "get", "take", "come", "give", "see", "look",
        "seem", "become", "happen", "work", "feel", "try", "ask", "tell", "call", "help", "send", "show", "mean",
        "keep", "begin", "start", "hear", "play", "run", "move", "live", "believe", "bring", "write", "sit",
        "stand", "lose", "pay", "meet", "include", "continue", "learn", "change", "understand", "follow",
        "stop", "speak", "read", "spend", "grow", "open", "walk", "win", "offer", "remember", "love", "consider",
        "appear", "buy", "wait", "serve", "expect", "build", "stay", "fall", "reach", "remain",
        "suggest", "raise", "pass", "sell", "require", "decide", "pull", "break", "receive", "agree", "eat",
        "cover", "choose", "cause", "hope", "develop", "carry", "thank", "accept", "arrive",
        "depend", "describe", "explain", "forget", "enjoy", "check", "pick", "wear", "prefer", "drive", "sing",
        "sleep", "teach", "throw", "wake", "wish", "worry", "apply", "belong", "contain", "exist", "matter",
        "sound", "fit", "cost", "hurt", "allow", "answer", "avoid", "borrow",
        "charge", "collect", "compare", "complain", "confirm", "connect", "copy", "count", "deliver", "download",
        "earn", "enter", "fail", "fill", "finish", "handle", "hate", "improve", "install", "join",
        "laugh", "listen", "manage", "miss", "notice", "own", "prepare", "protect", "provide",
        "push", "realize", "refuse", "remove", "repeat", "replace", "reply", "report", "return",
        "save", "share", "sign", "solve", "study", "succeed", "support", "suppose", "travel", "trust",
        "turn", "upload", "use", "visit", "watch", "wonder", "like", "deserve", "mention", "recommend",
        "update", "verify", "load", "restart", "reset", "sync", "scroll"
    )

    private fun normTok(t: String): String = t.lowercase().replace('\u2019', '\'').trim { c -> !c.isLetterOrDigit() && c != '\'' }

    fun isRepeatedLetterMash(word: String): Boolean {
        val lw = word.lowercase()
        if (lw.length < 3 || !lw.all { it.isLetter() }) return false
        var run = 1
        for (i in 1 until lw.length) {
            run = if (lw[i] == lw[i - 1]) run + 1 else 1
            if (run >= 3) return true
        }
        return false
    }

    private fun selectsComplement(prev: String, lead: String): Boolean {
        val p = prev.lowercase(); val l = lead.lowercase()
        if (p in negationWords && l in adjectiveLike) return true
        if (p in setOf("very", "really", "so", "too", "quite", "pretty", "rather") && l in adjectiveLike) return true
        return false
    }

    private fun grammaticalComplements(prev: String, lead: String): List<String>? {
        val p = prev.lowercase(); val l = lead.lowercase()
        if (p !in beNegations || l !in adjectiveLike) return null
        if (l == "sure" || l == "ready" || l == "done" || l == "available") return listOf("yet", "enough", "now")
        return listOf("enough", "yet", "anymore", "now", "today")
    }

    private fun ctxTokensMarkedK(s: String): List<Pair<String, Boolean>> {
        val enders = ".,!?;:\u2026"
        return s.split(Regex("\\s+")).mapNotNull { raw ->
            val t = raw.trim { ch -> !ch.isLetterOrDigit() && ch != '\'' && ch != '\u2019' }
            if (t.isEmpty()) null else Pair(t, raw.lastOrNull()?.let { it in enders } ?: false)
        }
    }

    fun phraseContextWords(context: String): List<String> {
        val currentLine = context.substringAfterLast('\n')
        var marked = ctxTokensMarkedK(currentLine)
        if (currentLine.isNotEmpty() && currentLine.lastOrNull()?.isWhitespace() != true && marked.isNotEmpty()) marked = marked.dropLast(1)
        val b = marked.indexOfLast { it.second }
        if (b >= 0) marked = marked.drop(b + 1)
        return marked.map { it.first.lowercase().replace('\u2019', '\'') }
    }

    private fun ownNextWordsK(key: List<String>, limit: Int): List<String> {
        if (key.size < 2) return emptyList()
        val low = key.map { it.lowercase() }
        val cache = ownRows()
        val score = HashMap<String, Double>(); val disp = HashMap<String, String>()
        for ((ri, j) in cache.pos[low[0]].orEmpty()) {
            val r = cache.toks[ri]
            if (j + low.size >= r.size) continue
            if (r.subList(j, j + low.size) != low) continue
            val nx = r[j + low.size]
            if (nx == "|" || nx.isEmpty()) continue
            score[nx] = (score[nx] ?: 0.0) + cache.w[ri]
            if (nx !in disp) disp[nx] = cache.disp[ri][j + low.size]
        }
        return score.entries.sortedByDescending { it.value }.take(limit).map { disp[it.key] ?: it.key }
    }

    private fun phraseNextWordsK(ctx: List<String>, allowPersonal: Boolean = true): List<String> {
        val lead = ctx.lastOrNull()?.lowercase() ?: return emptyList()
        if (lead.isEmpty()) return emptyList()
        val prev = if (ctx.size >= 2) ctx[ctx.size - 2].lowercase() else null
        val out = ArrayList<String>()
        fun add(w: String) {
            val l = w.lowercase()
            if (l.isEmpty() || l == lead || out.any { it.lowercase() == l }) return
            if (!wordFollowsContext(ctx, l, allowPersonal)) return
            out.add(w)
        }
        if (allowPersonal && ctx.size >= 3) ownNextWordsK(ctx.takeLast(3), 4).forEach { add(it) }
        if (allowPersonal && ctx.size == 2) ownNextWordsK(ctx.takeLast(2), 4).forEach { add(it) }
        if (prev != null) {
            val two = prev + " " + lead
            phraseCollocations[two].orEmpty().forEach { add(it) }
            commonTwoWordNextWords[two].orEmpty().forEach { add(it) }
            if (ctx.size >= 3) {
                val three = ctx[ctx.size - 3].lowercase() + " " + two
                commonThreeWordNextWords[three].orEmpty().forEach { add(it) }
            }
            grammaticalComplements(prev, lead)?.forEach { add(it) }
        }
        commonNextWordBigrams[lead].orEmpty().forEach { add(it) }
        contextualNextWords(lead).forEach { add(it) }
        for (p in listOf("of", "to", "for", "the", "a", "it", "now")) add(p)
        return out
    }

    fun wordFollowsContext(context: List<String>, word: String, allowPersonal: Boolean = true): Boolean {
        val w = word.lowercase()
        if (w.isEmpty() || isRepeatedLetterMash(w)) return false
        val lead = context.lastOrNull()?.lowercase() ?: return false
        if (lead.isEmpty() || w == lead) return false
        val prev = if (context.size >= 2) context[context.size - 2].lowercase() else null
        if (prev != null && w == prev) return false
        if (prev != null) {
            val two = prev + " " + lead
            if (commonTwoWordNextWords[two]?.any { it.lowercase() == w } == true) return true
            if (phraseCollocations[two]?.any { it.lowercase() == w } == true) return true
            if (context.size >= 3) {
                val three = context[context.size - 3].lowercase() + " " + two
                if (commonThreeWordNextWords[three]?.any { it.lowercase() == w } == true) return true
                if (allowPersonal && ownNextWordsK(context.takeLast(3), 6).any { it.lowercase() == w }) return true
            }
            if (allowPersonal && context.size == 2 && ownNextWordsK(listOf(prev, lead), 6).any { it.lowercase() == w }) return true
            grammaticalComplements(prev, lead)?.let { if (w in it) return true }
        }
        if (isStrongBigram(lead, w)) {
            if (prev == null) return true
            if ((lead + " " + w) in clauseIdioms) return false
            if (selectsComplement(prev, lead)) return false
            if (isStrongBigram(prev, lead) || prev in looseLinkers) return true
            if (lead.endsWith("ly")) return true
        }
        if (prev == null || !selectsComplement(prev, lead)) {
            val leadKnown = commonEnglishWordSet.contains(lead) || commonNextWordBigrams[lead] != null || typoCorrector.rank(lead) != null
            if (w in prepositionWords && lead !in phraseFunctionWords && leadKnown) return true
            if (lead in prepositionWords && w in determinerWords) return true
        }
        return false
    }

    fun phraseContinuesContext(context: String, phrase: String, trustLead: Boolean = false): Boolean {
        val p = ctxTokens(phrase).map { it.lowercase().replace('\u2019', '\'') }
        if (p.size < 2 || p.any { isRepeatedLetterMash(it) }) return false
        val c = phraseContextWords(context)
        if (c.isEmpty()) {
            val f = p.first()
            if (p.size > 3 || f !in phraseOpeners) return false
            if (p == listOf("the", "same")) return false
        }
        val grown = ArrayList(c)
        for ((i, w) in p.withIndex()) {
            if (i == 0 && (trustLead || c.isEmpty())) {
                if (grown.lastOrNull() == w) return false
                grown.add(w)
                continue
            }
            if (!wordFollowsContext(grown, w, allowPersonal = c.isNotEmpty())) return false
            grown.add(w)
        }
        if (!grammarJunctionOK(context, phrase)) return false
        return phraseIsNatural(phrase)
    }

    private fun startsWithVowelSound(word: String): Boolean {
        val lw = word.lowercase()
        val first = lw.firstOrNull() ?: return false
        if (!first.isLetter()) return false
        if (lw in consonantSoundExceptionVowel) return true
        if (vowelSoundExceptionConsonant.any { lw.startsWith(it) }) return false
        return first in "aeiou"
    }

    fun grammarJunctionOK(context: String, phrase: String): Boolean {
        val p = phrase.split(Regex("\\s+")).map { normTok(it) }.filter { it.isNotEmpty() }
        if (p.isEmpty()) return false
        if (!GrammarNumberAgreement.isValidPhrase(context, phrase, ::isKnownWord)) return false
        for (i in 1 until p.size) if (p[i] == p[i - 1]) return false
        if (p.size >= 3 && p.toSet().size == 1) return false
        if (phrase.count { it == ',' } >= 2) return false
        val seenContent = HashSet<String>()
        for (w in p) if (w !in phraseFunctionWords && w.length >= 3 && !seenContent.add(w)) return false

        val c = phraseContextWords(context)
        // 24. v1.32 (parity with Swift): third-person singular subject "it" / "he" / "she" needs an agreeing verb,
        // not a bare base-form verb ("it " + "fix it.", "he go home", "she want to go"). Also checked when the
        // context is empty and the phrase itself starts with the pronoun. Fine: "it fixes", "it fixed",
        // "it can/did/will fix", questions/do-support ("did it fix"), causatives ("make it work"), imperatives.
        run {
            val toks = c + p
            if (toks.size >= 2) {
                for (i in 0 until toks.size - 1) {
                    val subj = toks[i]
                    if (subj !in listOf("it", "he", "she")) continue
                    val verb = toks[i + 1]
                    if (verb !in thirdPersonBareVerbs) continue
                    if (i + 1 < c.size) continue
                    if (i > 0) {
                        val b = toks[i - 1]
                        if (b in allModals || b in bareVerbLicensers) continue
                    }
                    return false
                }
            }
        }
        val lastCtx = c.lastOrNull() ?: return true
        val prevCtx = if (c.size >= 2) c[c.size - 2] else null
        val first = p[0]
        val second = if (p.size >= 2) p[1] else null

        if (first == lastCtx) return false

        if (lastCtx == "a" || lastCtx == "an") {
            if (first in prepositionWords || first in determinerWords || first in conjugatedBe || first == "as" || first == "that") return false
            if (first.firstOrNull()?.isLetter() == true) {
                val vowel = startsWithVowelSound(first)
                if (lastCtx == "a" && vowel) return false
                if (lastCtx == "an" && !vowel) return false
            }
        }
        if (lastCtx in determinerWords) {
            if (first in determinerWords || first in prepositionWords) return false
            if (first in imperativeVerbs && phrase.trim().endsWith(".")) return false
        }
        if (lastCtx in prepositionWords) {
            if (first in prepositionWords) return false
            if (first in conjugatedBe || first == "did" || first == "does" || first == "appreciate") return false
            if (lastCtx == "for" && first in imperativeVerbs) return false
            // v1.27: bare preposition + subject pronoun + finite verb ("Thanks for you want", "from you are")
            if (second != null &&
                lastCtx in setOf("for", "from", "with", "of", "at", "by", "into", "about") &&
                first in subjectPronouns &&
                second in setOf("want", "wants", "need", "needs", "know", "knows", "think", "thinks", "like", "likes",
                    "am", "is", "are", "was", "were", "have", "has", "can", "will", "would", "could", "should",
                    "do", "does", "did", "got")
            ) return false
        }
        if (lastCtx == "to" && prevCtx != null && prevCtx in toInfinitiveTriggers) {
            if (first in determinerWords || first in conjugatedBe || first in thirdPersonSingularVerbs || first in listOf("to", "going", "went", "did", "done")) return false
        }
        if (((lastCtx == "me" || lastCtx == "us") && prevCtx == "let") || lastCtx == "let's") {
            if (first in determinerWords || first in prepositionWords || first in conjugatedBe || first in thirdPersonSingularVerbs) return false
        }
        val modalPrev = prevCtx != null && prevCtx in allModals
        if (lastCtx == "i") {
            if (modalPrev && (first in conjugatedBe || first in allModals || first in thirdPersonSingularVerbs || first == "did")) return false
            if (first in listOf("is", "are", "has", "does")) return false
            if (first in allModals && second != null && second in subjectPronouns) return false
        } else if (lastCtx == "you" || lastCtx == "we" || lastCtx == "they") {
            if (modalPrev) {
                if (first in conjugatedBe || first in allModals || first in thirdPersonSingularVerbs || first == "did") return false
            } else {
                if (first in listOf("is", "am", "was", "has", "does")) return false
            }
        } else if (lastCtx == "he" || lastCtx == "she" || lastCtx == "it") {
            if (modalPrev) {
                if (first in conjugatedBe || first in allModals || first in thirdPersonSingularVerbs || first == "did") return false
            } else {
                if (first in listOf("am", "are", "were", "have", "do", "don't")) return false
            }
        }
        if (lastCtx in conjugatedBe) {
            if (first in conjugatedBe) return false
            if (prevCtx != null) {
                if (first == "you") return false
                if (first in imperativeVerbs) return false
            }
        }
        if (lastCtx in doNegations || lastCtx == "do" || lastCtx == "does" || lastCtx == "did") {
            if (first in determinerWords || first in conjugatedBe || first in allModals || first in thirdPersonSingularVerbs || first == "to" || first == "did") return false
            if (lastCtx in doNegations && (first in adjectiveLike || first in subjectPronouns)) return false
            if (phrase.trim().endsWith("?") && lastCtx in doNegations) return false
        }
        if (lastCtx in allModals) {
            if (first == "to" || first in conjugatedBe || first in allModals || first in thirdPersonSingularVerbs || first in whWords) return false
            val isInvertedQ = prevCtx == null || prevCtx in whWords
            if (!isInvertedQ && first in determinerWords) return false
            if (first in adjectiveLike) return false
        }
        if (lastCtx == "have" || lastCtx == "has" || lastCtx == "had") {
            if (first in listOf("went", "go", "is", "am", "are", "was", "were", "does", "did", "make", "take", "give", "see", "do")) return false
            if (first == "to" && second != null && second in determinerWords) return false
        }
        if (lastCtx == "much" && first in listOf("been", "is", "are", "was", "were")) return false
        if (lastCtx == "know") {
            if (first == "because") return false
            if (first == "what" && second == "about") return false
        }
        if (lastCtx == "checking" && first in listOf("is", "are", "was", "were", "did", "do", "does", "can", "will")) return false
        if (first == "iphone" && (second == "aren't" || second == "are")) return false
        if (lastCtx == "you" && prevCtx != null && prevCtx in listOf("call", "see", "thank", "help", "tell", "ask", "meet", "text", "email", "message", "contact", "update", "ping", "reach", "send")) {
            if (first in allModals || first in listOf("want", "need", "have", "are", "were", "do", "don't", "lie")) return false
        }
        if (p == listOf("the", "same") && lastCtx in listOf("for", "to", "of", "see")) return false

        // 18. v1.28: verb + object pronoun + new clause verb ("Can we meet " + "you want", "meet " + "me know").
        val objectVerbs = listOf("call", "see", "thank", "help", "tell", "ask", "meet", "text", "email", "message", "contact", "update", "ping", "reach", "send")
        if (lastCtx in objectVerbs && first in listOf("you", "me", "him", "her", "us", "them") && second != null) {
            if (second in allModals || second in listOf("want", "wants", "need", "needs", "know", "knows", "have", "has", "are", "were", "do", "don't", "think", "like")) return false
        }

        // 19. v1.29: modal / do-support + "not" takes a base verb, not an adjective or intensifier+adjective
        // ("I could not sure yet", "I could not really good").
        if (lastCtx == "not" && prevCtx != null && (prevCtx in allModals || prevCtx in listOf("do", "does", "did"))) {
            if (first in adjectiveLike) return false
            if (first in listOf("really", "very", "so", "too", "quite", "pretty", "super", "extremely", "totally") && second != null && second in adjectiveLike) return false
        }

        // 20. v1.28: "cannot" / "can't" take a base verb, not a preposition or determiner ("I cannot of the same").
        if (lastCtx in listOf("cannot", "can't", "cant")) {
            if (first in prepositionWords || first in determinerWords) return false
        }

        // 21. v1.28: linking "be" + adjective + singular noun needs an article ("The meeting is good idea").
        if (lastCtx in conjugatedBe && second != null &&
            first in listOf("good", "bad", "great", "nice", "terrible", "horrible", "brilliant", "stupid", "excellent") &&
            second in listOf("idea", "thing", "plan", "day", "time", "question", "place", "movie", "book", "person", "problem", "choice", "start", "way")) return false

        // 22. v1.28: in a question to "you", an infinitive must not take "you" as its object ("Do you want to tell you").
        if (lastCtx == "to" && prevCtx != null && prevCtx in toInfinitiveTriggers && second == "you" &&
            first in listOf("tell", "call", "see", "help", "ask", "meet", "text", "email", "message", "contact", "send", "give", "show", "remind", "join", "visit", "pick")) {
            val asksYou = c.zipWithNext().any { (a, b) -> a in listOf("do", "would", "will", "can", "could", "did", "should") && b == "you" }
            if (asksYou) return false
        }

        // 23. v1.29: preposition + standalone "a lot" / "a little" ("Thanks for a lot", "Thanks for a little").
        if (lastCtx in listOf("for", "to", "of", "with", "about", "from", "at", "on", "in") &&
            (p == listOf("a", "lot") || p == listOf("a", "little"))) return false

        // 25. v1.33: conjugated/negative "be" + bare base verb ("aren't check the software version",
        // "is install the app", "was go home").
        val bareActionVerbs = setOf(
            "check", "install", "send", "tell", "ask", "give", "take", "make", "find", "show",
            "try", "use", "leave", "bring", "turn", "click", "tap", "fix", "update", "restart",
            "download", "delete", "remove", "create", "save", "buy", "pay", "eat", "drink", "sleep",
            "come", "go", "want", "need", "know", "think", "see", "hear", "feel", "say", "do",
            "have", "get", "keep", "remember", "forget", "explain", "confirm", "verify", "submit",
            "cancel", "finish", "decide", "choose", "prefer", "enjoy", "hope", "wish", "expect",
            "believe", "understand", "agree", "disagree", "wait", "listen", "speak", "talk", "walk",
            "sit", "stand", "write", "learn", "teach", "spend", "afford", "manage", "avoid", "allow",
            "require", "suggest", "recommend", "mention", "notice", "realize", "assume", "suppose",
            "consider", "include", "involve", "contain", "depend", "belong", "exist", "happen",
            "occur", "seem", "appear", "become", "remain", "stay"
        )
        val beForms = setOf(
            "am", "is", "are", "was", "were", "isn't", "aren't", "wasn't", "weren't",
            "isnt", "arent", "wasnt", "werent", "i'm", "he's", "she's", "it's", "we're", "they're", "you're"
        )
        if (lastCtx in beForms && first in bareActionVerbs) return false

        // 26. v1.33: subordinating conjunction + bare imperative verb without a subject.
        val subordinators = setOf("if", "because", "unless", "although", "though", "whenever", "whereas")
        val detStarts = setOf("the", "a", "an", "your", "my", "this", "that", "our", "their", "his", "her")
        if (lastCtx in subordinators) {
            if (first in bareActionVerbs) return false
            if ((first == "open" || first == "close") && second != null && second in detStarts) return false
        }

        // 27. v1.33/v1.34: two bare transitive/imperative verbs in a row without "and"/"to"/subject.
        val leadActionVerbs = setOf(
            "check", "see", "send", "tell", "ask", "find", "get", "take", "give", "show",
            "open", "close", "read", "write", "call", "email", "text", "message", "fix", "update",
            "install", "download", "delete", "remove", "save", "click", "tap", "buy", "pay",
            "use", "bring", "leave", "keep", "put", "start", "finish", "try",
            "move", "schedule", "cancel", "review", "test", "build", "run", "push", "pull",
            "merge", "deploy", "share", "copy", "paste"
        )
        val followImperativeVerbs = setOf(
            "check", "look", "tap", "click", "install", "restart", "download", "delete", "remove",
            "create", "save", "send", "tell", "ask", "find", "show", "try", "use", "go", "come",
            "want", "need", "know", "think", "see", "have", "do", "make", "take", "give", "get",
            "buy", "pay", "write", "read",
            "launch", "shift", "move", "review", "schedule", "cancel", "share", "copy", "paste",
            "add", "edit", "start", "stop", "run", "test", "build", "push", "pull", "update", "fix",
            "call", "email", "text", "message"
        )
        if (lastCtx in leadActionVerbs) {
            if (first in followImperativeVerbs) return false
            if ((first == "open" || first == "close") && second != null && second in detStarts) return false
        }

        // 28. v1.33/v1.34: (a) "can"/"can't"/"cannot" + stative "want"/"need";
        // (b) determiner + verb-gerund + prep/determiner/object pronoun.
        if (lastCtx in listOf("can", "can't", "cant", "cannot") && (first == "want" || first == "need")) return false
        val verbGerunds = setOf(
            "preparing", "getting", "going", "trying", "checking", "looking", "coming", "making",
            "taking", "using", "doing", "saying", "being", "having", "sending", "wanting", "needing",
            "hoping", "asking", "telling", "showing", "calling", "putting", "keeping", "leaving",
            "bringing", "giving", "helping", "waiting", "watching", "talking", "walking", "running",
            "sitting", "standing", "working", "searching", "reviewing", "updating", "installing",
            "thinking", "relaxing", "heading"
        )
        val gerundBadFollow = setOf(
            "for", "to", "on", "in", "at", "with", "about", "from", "after", "before",
            "the", "a", "an", "my", "your", "our", "their", "his", "her", "this", "that",
            "it", "me", "you", "him", "us", "them"
        )
        if (lastCtx in determinerWords && first in verbGerunds &&
            second != null && second in gerundBadFollow) {
            return false
        }

        // 29. v1.34: mental/complement verbs cannot be followed directly by a bare verb or inverted question.
        val mentalVerbs = setOf(
            "think", "believe", "hope", "guess", "suppose", "assume", "know", "feel",
            "mean", "wish", "realize", "notice", "wonder", "doubt"
        )
        if (lastCtx in mentalVerbs) {
            if (first in bareActionVerbs) return false
            if (first == "miss" && second != null && (second in detStarts || second in setOf("it", "you", "him", "her", "them", "us", "me"))) return false
            if (second != null &&
                (first in allModals || first in setOf("do", "does", "did", "am", "is", "are", "was", "were")) &&
                second in subjectPronouns) {
                return false
            }
        }

        // 30. v1.34: two finite past-tense verbs directly in a row ("Sorry I missed forgot the meeting").
        val pastTransitiveVerbs = setOf(
            "missed", "forgot", "sent", "checked", "called", "asked", "told", "saw", "heard",
            "found", "got", "took", "gave", "made", "left", "lost", "finished", "started",
            "tried", "used", "wrote", "bought", "paid"
        )
        val pastFollowVerbs = setOf(
            "forgot", "missed", "went", "did", "said", "got", "took", "gave", "made", "came",
            "saw", "found", "sent", "told", "asked", "checked", "called", "tried", "used",
            "started", "finished", "left", "lost", "bought", "paid"
        )
        if (lastCtx in pastTransitiveVerbs && first in pastFollowVerbs) return false

        // 31. v1.34: smashed double questions (short wh-question + wh-word; yes/no question + new question).
        val whWords = setOf("what", "where", "when", "who", "why", "how", "which")
        if (first in whWords) {
            if (c.isNotEmpty() && c[0] in whWords && c.size <= 3) return false
            if (c.size >= 2) {
                val startsYN = c[0] in setOf("are", "is", "do", "does", "did", "can", "could", "will", "would", "have", "has", "were", "was") &&
                    c[1] in setOf("you", "it", "he", "she", "we", "they", "i")
                val whClauseTriggers = setOf(
                    "know", "tell", "me", "us", "see", "ask", "remember", "wonder", "explain",
                    "check", "find", "guess", "imagine", "understand", "hear", "believe", "think",
                    "say", "show", "care", "matter", "mind", "about", "for", "of", "on", "in", "at", "to"
                )
                if (startsYN && lastCtx !in whClauseTriggers &&
                    (phrase.trim().endsWith("?") || (first == "how" && second == "about"))) {
                    return false
                }
            }
        }

        // 32. v1.35: subordinating conjunction + wh-question / inverted question.
        val whAuxFollow = setOf("can", "could", "will", "would", "should", "do", "does", "did", "is", "are", "was", "were", "have", "has", "had")
        if (lastCtx in subordinators && first in whWords) {
            val endsQ = phrase.trim().endsWith("?")
            if (endsQ || (second != null && second in whAuxFollow) || (first == "how" && second == "about")) {
                return false
            }
        }

        // 33. v1.35: preposition + predicate-only adjective or finite past-tense verb.
        val prepCtx = setOf("for", "with", "about", "from", "at", "on", "in", "by", "without", "of")
        val predicateOnlyAdj = setOf(
            "glad", "sorry", "ready", "aware", "afraid", "ashamed", "grateful", "thankful",
            "pleased", "thrilled", "excited", "eager", "unable", "willing", "unwilling"
        )
        val purePastVerbs = setOf(
            "went", "came", "did", "was", "were", "had", "took", "gave", "told", "said",
            "got", "saw", "wrote", "forgot", "tried", "helped", "worked", "started", "asked", "called"
        )
        val ambigPastVerbs = setOf(
            "held", "sent", "checked", "missed", "paid", "found", "made", "bought", "brought", "finished"
        )
        val pastAdverbOrObj = setOf(
            "tight", "on", "up", "out", "in", "back", "again", "soon", "now", "later",
            "today", "yesterday", "it", "me", "you", "him", "her", "us", "them"
        )
        if (lastCtx in prepCtx) {
            if (first in predicateOnlyAdj) return false
            if (first in purePastVerbs) return false
            if (first in ambigPastVerbs && (second == null || second in pastAdverbOrObj)) return false
        }

        // 34. v1.35: modal/do-support + subject pronoun requires a bare base verb.
        val pastTenseAll = purePastVerbs + ambigPastVerbs + setOf(
            "left", "kept", "looked", "needed", "wanted", "used", "opened", "closed", "fixed",
            "updated", "installed", "deleted", "saved", "created", "moved", "shared", "copied",
            "pasted", "reviewed", "tested", "built", "ran", "pushed", "pulled", "merged", "deployed"
        )
        val gerundAll = verbGerunds + setOf(
            "meeting", "emailing", "texting", "messaging", "downloading", "fixing", "testing",
            "building", "sharing", "opening", "closing", "writing", "reading", "buying", "paying",
            "starting", "finishing"
        )
        if (prevCtx != null &&
            (prevCtx in allModals || prevCtx in setOf("do", "does", "did")) &&
            lastCtx in subjectPronouns) {
            if (first in pastTenseAll || first in gerundAll) return false
        }

        // 35. v1.35: "let + object pronoun" / "let's" requires a bare base verb.
        val letObj = setOf("me", "us", "him", "her", "them", "it")
        val adjAfterLet = adjectiveLike + setOf(
            "cheap", "expensive", "quick", "fast", "slow", "big", "small", "old", "new", "young",
            "long", "short", "high", "low", "hot", "cold", "warm", "cool", "dark", "light",
            "hard", "soft", "easy", "difficult", "simple", "smart", "funny", "weird", "strange",
            "crazy", "awesome", "amazing", "wonderful", "perfect", "correct", "wrong", "true", "false"
        )
        if ((prevCtx == "let" && lastCtx in letObj) || lastCtx == "let's" || lastCtx == "lets") {
            if (first in pastTenseAll || first in gerundAll || first in adjAfterLet) return false
        }

        // 36. v1.35: "make sure" / "be sure" cannot take a bare imperative verb.
        val sureLeads = setOf("make", "making", "made", "be", "am", "is", "are", "was", "were", "i'm", "you're", "we're", "they're")
        if (lastCtx == "sure" && prevCtx != null && prevCtx in sureLeads) {
            if (first in bareActionVerbs) return false
            if ((first == "open" || first == "close") && second != null && second in detStarts) return false
        }

        // 37. v1.35: ditransitive transfer verb + object pronoun cannot take an intransitive/mental -ing participle.
        val transferVerbs = setOf(
            "send", "sent", "sending", "give", "gave", "giving", "bring", "brought", "bringing",
            "email", "emailed", "text", "texted", "message", "messaged", "mail", "mailed",
            "forward", "forwarded", "hand", "handed", "pass", "passed", "offer", "offered",
            "lend", "lent", "owe", "owed", "pay", "paid", "buy", "bought"
        )
        val badTransferIng = setOf(
            "waiting", "looking", "hoping", "trying", "going", "coming", "thinking", "asking",
            "telling", "checking", "working", "talking", "walking", "running", "sitting", "standing",
            "relaxing", "heading", "preparing", "wondering", "feeling", "knowing", "wanting",
            "needing", "being", "having"
        )
        if (prevCtx != null && prevCtx in transferVerbs &&
            lastCtx in setOf("you", "me", "him", "her", "us", "them") &&
            first in badTransferIng) {
            return false
        }
        return true
    }

    fun dedupeNearDuplicatePhrases(phrases: List<String>, limit: Int = 3): List<String> {
        return PhraseCandidateCompletion.dedupe(phrases, limit)
    }


}


/** 1.10: proper casing for brand / product words. His own mixed-case form always wins. */
val BRAND_CASING: Map<String, String> = run {
    val forms = listOf("iPhone", "iPhones", "iPad", "iPads", "iOS", "macOS", "iPadOS", "watchOS", "tvOS", "visionOS", "iCloud", "iMessage",
        "iTunes", "iMac", "AirPods", "AirDrop", "AirPlay", "FaceTime", "MacBook", "MacBooks", "WhatsApp", "YouTube",
        "GitHub", "GitLab", "LinkedIn", "PayPal", "ChatGPT", "OpenAI", "TemkarKeys", "TikTok", "eBay", "JavaScript",
        "TypeScript", "PowerPoint", "OneDrive", "SharePoint", "WordPress", "DeepSeek", "TrueMoney", "WeChat",
        "PlayStation", "SoundCloud", "Wi-Fi")
    val m = HashMap<String, String>()
    for (f in forms) m[f.lowercase()] = f
    m["wifi"] = "Wi-Fi"
    m
}

/** 1.10: natural continuations after a confirmation opening, without an incoming message. Curated, never learned. */
// v1.51: salient imperative/recent context pick is slot 1, beating personal/dictionary.
fun pinContextPick(row: List<String>, prefix: String, context: String, atStart: Boolean): List<String> {
    val top = salientContextScores(context).firstOrNull { it.first.startsWith(prefix.lowercase()) && it.first != prefix.lowercase() } ?: return row
    if (top.second < 3.5) return row
    val pick = top.first
    val cased = if (atStart || prefix.firstOrNull()?.isUpperCase() == true) pick.replaceFirstChar { it.uppercase() } else pick
    return listOf(cased) + row.filter { it.lowercase() != pick }
}

fun confirmationContinuations(sentence: String): List<String> {
    val t = sentence.lowercase().replace('’', '\'').trimEnd()
    if (t.isEmpty()) return emptyList()
    val tail = t.takeLast(40)
    val comma = tail.endsWith(",")
    val base = if (comma) tail.dropLast(1) else tail
    fun ends(xs: List<String>) = xs.any { base == it || base.endsWith(" $it") }
    val toks = base.split(" ").map { it.trim { ch -> !ch.isLetter() } }
    if (ends(listOf("that's what", "thats what", "that is what"))
        || toks.takeLast(2) == listOf("thats", "what") || toks.takeLast(2) == listOf("that's", "what") || toks.takeLast(2) == listOf("that", "what")) {
        return listOf("I meant", "I said", "I was thinking")
    }
    if (!comma && ends(listOf("yes that's", "yes, that's", "yeah that's", "that's"))) return listOf("right", "what I meant", "correct")
    if (ends(listOf("yes, correct", "yes correct", "correct", "yes, exactly", "yes exactly", "exactly", "yes, right", "yes right",
            "right", "yes", "yeah", "yep", "true", "got it", "ok", "okay", "sure", "absolutely", "precisely", "indeed"))) {
        if (!comma && !(base.endsWith("correct") || base.endsWith("exactly"))) return emptyList()
        return listOf("that's what I meant", "that's right", "thanks")
    }
    return emptyList()

}

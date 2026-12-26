package com.aikeyboard.android

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Optional cloud reply suggestions (opt-in, off by default).
 * OpenAI-compatible chat-completions endpoint configured by the user in
 * MainActivity. Conversation context is sent only when the user enabled
 * this and only from the reply-suggestion path (never password fields —
 * enforced by the caller). Prompt text mirrors macOS RemoteLLM for parity.
 */
object CloudReply {
    const val PREF_ENABLED = "cloud_enabled"
    const val PREF_ENDPOINT = "cloud_endpoint"
    const val PREF_MODEL = "cloud_model"
    const val PREF_API_KEY = "cloud_api_key"
    const val PREF_CONSENT = "cloud_consent"
    const val DEFAULT_ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
    const val DEFAULT_MODEL = "gemini-3.5-flash-lite"

    fun systemPrompt(): String = """
        You write reply suggestions for a messaging keyboard. Given a conversation, answer the last Them: line with exactly 3 distinct short replies, with the most obvious answer first. Never invent amounts, facts, or commitments. Rules: reply in the language and terse style of the Me: lines when present (English when Me: writes English to a Thai-speaking Them:), not necessarily the language of the last incoming message; lines labeled Translator: are a translation bot, not a speaker, so use them only to understand Them: and never copy their style or treat them as the user; include a short terse option such as Ok or Yes, exactly when it fits; never invent commitments, prices, or amounts not in the conversation; sound like a real person texting, casual and warm, matching the user's tone; answer questions directly; make the 3 replies meaningfully different (for example agree, decline politely, ask a follow-up) when that fits; never invent facts, times, prices, places, or commitments that are not in the conversation — if unsure, ask a clarifying question instead; each reply is at most 10 words, usually one complete grammatically correct sentence, but a short acknowledgement like Ok or Yes, exactly is allowed; no numbering, no quotes, no labels, no explanations — one reply per line, nothing else.
        Example conversation:
        Them: Are we still meeting tomorrow?
        Replies:
        Is tomorrow still good?
        Can we choose another time?
        What time were you thinking?
    """.trimIndent()

    fun labeledTurn(mine: Boolean, text: String): String {
        val clean = text.trim()
        val lower = clean.lowercase()
        val translator = lower.startsWith("translator:") || lower.startsWith("translation:") || lower.startsWith("en:") || lower.startsWith("english:")
        if (translator) return "Translator: " + clean.substringAfter(':', clean).trim()
        if (lower.startsWith("me:") || lower.startsWith("them:")) return clean
        return (if (mine) "Me: " else "Them: ") + clean
    }

    fun userPrompt(app: String?, turns: List<Pair<Boolean, String>>, draft: String): String {
        val sb = StringBuilder()
        sb.append("App: ").append(app?.ifBlank { "unknown" } ?: "unknown").append('\n')
        sb.append("Conversation (most recent last):\n")
        for ((mine, text) in turns.takeLast(10)) {
            val clean = text.trim().replace("\n", " ")
            if (clean.isEmpty()) continue
            sb.append(labeledTurn(mine, clean)).append('\n')
        }
        sb.append("My draft so far: \"").append(draft.trim()).append("\"\n")
        sb.append("Write my 3 reply suggestions now.")
        return sb.toString()
    }

    fun parseReplies(content: String): List<String> {
        val seen = HashSet<String>()
        val out = ArrayList<String>()
        for (raw in content.lines()) {
            var line = raw.trim()
            line = line.replace(Regex("^\\d+[.)]\\s*"), "")
            line = line.replace(Regex("^[-*•]\\s*"), "")
            if (line.length >= 2 && line.first() == '"' && line.last() == '"') {
                line = line.substring(1, line.length - 1).trim()
            }
            if (line.isEmpty() || line.length > 80 || line.split(' ').filter { it.isNotEmpty() }.size > 10) continue
            if (!seen.add(line.lowercase())) continue
            out.add(line)
        }
        return ReplyComposer.dedupeReplies(out).take(3)
    }

    fun isConfigured(enabled: Boolean, consented: Boolean, endpoint: String, model: String, apiKey: String): Boolean =
        enabled && consented && isValidEndpoint(endpoint) && model.isNotBlank() && apiKey.isNotBlank()

    fun isValidEndpoint(endpoint: String): Boolean {
        val uri = runCatching { URL(endpoint).toURI() }.getOrNull() ?: return false
        val local = uri.host in setOf("localhost", "127.0.0.1", "::1")
        return uri.host != null && (uri.scheme.equals("https", true) || local && uri.scheme.equals("http", true))
    }
}

class CloudReplyClient {
    private val executor = Executors.newSingleThreadExecutor()
    @Volatile private var failUntilMs: Long = 0
    @Volatile private var cacheKey: String = ""
    @Volatile private var cacheResult: List<String> = emptyList()

    fun fetch(enabled: Boolean, consented: Boolean, endpoint: String, model: String, apiKey: String, system: String, user: String, callback: (List<String>) -> Unit) {
        if (!CloudReply.isConfigured(enabled, consented, endpoint, model, apiKey)) return
        val key = endpoint + "|" + model + "|" + user
        if (key == cacheKey && cacheResult.isNotEmpty()) { callback(cacheResult); return }
        if (System.currentTimeMillis() < failUntilMs) return
        executor.execute {
            try {
                val body = JSONObject().put("model", model).put("max_tokens", 120).put("temperature", 0.7).put("stream", false)
                    .put("messages", JSONArray().put(JSONObject().put("role", "system").put("content", system)).put(JSONObject().put("role", "user").put("content", user)))
                val conn = URL(endpoint).openConnection() as HttpURLConnection
                conn.requestMethod = "POST"; conn.connectTimeout = 4000; conn.readTimeout = 8000; conn.doOutput = true
                conn.instanceFollowRedirects = false
                conn.setRequestProperty("Content-Type", "application/json")
                if (apiKey.isNotBlank()) conn.setRequestProperty("Authorization", "Bearer $apiKey")
                conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                if (conn.responseCode !in 200..299) { failUntilMs = System.currentTimeMillis() + 60_000; conn.disconnect(); return@execute }
                val text = conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
                val content = JSONObject(text).getJSONArray("choices").getJSONObject(0).getJSONObject("message").getString("content")
                val replies = CloudReply.parseReplies(content)
                if (replies.isNotEmpty()) { cacheKey = key; cacheResult = replies; callback(replies) }
                conn.disconnect()
            } catch (e: Exception) { failUntilMs = System.currentTimeMillis() + 60_000 }
        }
    }

    fun testConnection(
        enabled: Boolean,
        consented: Boolean,
        endpoint: String,
        model: String,
        apiKey: String,
        callback: (String) -> Unit
    ) {
        if (!CloudReply.isConfigured(enabled, consented, endpoint, model, apiKey)) {
            callback("Enable cloud AI, consent, and enter a valid endpoint, model, and key first.")
            return
        }
        executor.execute {
            val status = try {
                val body = JSONObject()
                    .put("model", model)
                    .put("max_tokens", 8)
                    .put("messages", JSONArray().put(JSONObject().put("role", "user").put("content", "Reply with OK.")))
                val conn = URL(endpoint).openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.connectTimeout = 5000
                conn.readTimeout = 8000
                conn.doOutput = true
                conn.instanceFollowRedirects = false
                conn.setRequestProperty("Content-Type", "application/json")
                conn.setRequestProperty("Authorization", "Bearer $apiKey")
                conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                val code = conn.responseCode
                conn.disconnect()
                if (code in 200..299) "Connection successful." else "Connection failed (HTTP $code)."
            } catch (_: Exception) {
                "Connection failed (network or endpoint error)."
            }
            callback(status)
        }
    }
}

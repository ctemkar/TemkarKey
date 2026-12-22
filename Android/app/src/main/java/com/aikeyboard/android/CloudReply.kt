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
    const val DEFAULT_ENDPOINT = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
    const val DEFAULT_MODEL = "gemini-3.5-flash-lite"

    fun systemPrompt(): String = """
        You write reply suggestions for a messaging keyboard. Given a conversation, write exactly 3 short replies the user could send next. Rules: reply in the same language as the last incoming message; sound like a real person texting, casual and warm, matching the user's tone; answer questions directly; make the 3 replies meaningfully different (for example agree, decline politely, ask a follow-up) when that fits; never invent facts, times, prices, places, or commitments that are not in the conversation — if unsure, ask a clarifying question instead; each reply is one complete, grammatically correct sentence of at most 10 words; no numbering, no quotes, no labels, no explanations — one reply per line, nothing else.
        Example conversation:
        Them: Are we still meeting tomorrow?
        Replies:
        Yes, still on for tomorrow. See you then!
        Sorry, tomorrow won't work for me. Can we do Friday instead?
        What time were you thinking?
    """.trimIndent()

    fun userPrompt(app: String?, turns: List<Pair<Boolean, String>>, draft: String): String {
        val sb = StringBuilder()
        sb.append("App: ").append(app?.ifBlank { "unknown" } ?: "unknown").append('\n')
        sb.append("Conversation (most recent last):\n")
        for ((mine, text) in turns.takeLast(10)) {
            val clean = text.trim().replace("\n", " ")
            if (clean.isEmpty()) continue
            sb.append(if (mine) "Me: " else "Them: ").append(clean).append('\n')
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
            if (out.size == 3) break
        }
        return out
    }

    fun isConfigured(enabled: Boolean, endpoint: String, model: String, apiKey: String): Boolean =
        enabled && endpoint.isNotBlank() && model.isNotBlank() && apiKey.isNotBlank()
}

class CloudReplyClient {
    private val executor = Executors.newSingleThreadExecutor()
    @Volatile private var failUntilMs: Long = 0
    @Volatile private var cacheKey: String = ""
    @Volatile private var cacheResult: List<String> = emptyList()

    fun fetch(endpoint: String, model: String, apiKey: String, system: String, user: String, callback: (List<String>) -> Unit) {
        val key = endpoint + "|" + model + "|" + user
        if (key == cacheKey && cacheResult.isNotEmpty()) { callback(cacheResult); return }
        if (System.currentTimeMillis() < failUntilMs) return
        executor.execute {
            try {
                val body = JSONObject().put("model", model).put("max_tokens", 120).put("temperature", 0.7).put("stream", false)
                    .put("messages", JSONArray().put(JSONObject().put("role", "system").put("content", system)).put(JSONObject().put("role", "user").put("content", user)))
                val conn = URL(endpoint).openConnection() as HttpURLConnection
                conn.requestMethod = "POST"; conn.connectTimeout = 4000; conn.readTimeout = 8000; conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                if (apiKey.isNotBlank()) conn.setRequestProperty("Authorization", "Bearer $apiKey")
                conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                if (conn.responseCode !in 200..299) { failUntilMs = System.currentTimeMillis() + 60_000; return@execute }
                val text = conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
                val content = JSONObject(text).getJSONArray("choices").getJSONObject(0).getJSONObject("message").getString("content")
                val replies = CloudReply.parseReplies(content)
                if (replies.isNotEmpty()) { cacheKey = key; cacheResult = replies; callback(replies) }
            } catch (e: Exception) { failUntilMs = System.currentTimeMillis() + 60_000 }
        }
    }
}

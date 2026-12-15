package com.aikeyboard.android

import android.content.Context
import android.content.Intent
import org.json.JSONObject

/**
 * 1.2: in a launcher or search field the bar suggests apps (ranked by what he picked / searched before) instead of English words.
 * Apps come from a MAIN/LAUNCHER query (declared in <queries>); no usage-stats or QUERY_ALL_PACKAGES permission is used.
 */
object AppSuggester {
    val starterApps = listOf("Grab", "Grok", "WhatsApp", "LINE", "Gmail", "Outlook", "Binance", "Airbnb", "Agoda", "Maps", "Settings", "Camera", "Photos", "Messages", "TrueMoney", "Wise", "ChatGPT", "Gemini")
    private val knownLaunchers = setOf("com.google.android.apps.nexuslauncher", "com.android.launcher3", "com.google.android.googlequicksearchbox",
        "com.sec.android.app.launcher", "com.miui.home", "com.oppo.launcher", "com.transsion.hilauncher")
    @Volatile private var installed: List<String> = emptyList()
    @Volatile private var homePkgs: Set<String> = emptySet()
    @Volatile private var lastScan = 0L

    fun installedLabels(): List<String> = installed

    fun refresh(ctx: Context) {
        val now = System.currentTimeMillis()
        if (installed.isNotEmpty() && now - lastScan < 600_000L) return
        lastScan = now
        Thread {
            runCatching {
                val pm = ctx.packageManager
                val main = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                installed = pm.queryIntentActivities(main, 0).map { it.loadLabel(pm).toString() }.filter { it.isNotBlank() }.distinct()
                val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
                homePkgs = pm.queryIntentActivities(home, 0).map { it.activityInfo.packageName }.toSet()
            }
        }.start()
    }

    fun isLauncherPackage(pkg: String?): Boolean = pkg != null && (pkg in knownLaunchers || pkg in homePkgs)

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("aikeyboard_search", Context.MODE_PRIVATE)
    private fun load(ctx: Context): MutableMap<String, Int> {
        val m = mutableMapOf<String, Int>()
        runCatching { val j = JSONObject(prefs(ctx).getString("picks", "{}") ?: "{}"); j.keys().forEach { m[it] = j.getInt(it) } }
        return m
    }
    private fun save(ctx: Context, m: MutableMap<String, Int>) {
        if (m.size > 300) m.entries.sortedBy { it.value }.take(m.size - 300).forEach { m.remove(it.key) }
        prefs(ctx).edit().putString("picks", JSONObject(m as Map<*, *>).toString()).apply()
    }

    fun recordPick(ctx: Context, name: String) {
        val n = name.trim()
        if (n.isEmpty() || n.length > 60) return
        val m = load(ctx)
        val key = m.keys.firstOrNull { it.equals(n, true) } ?: n
        m[key] = (m[key] ?: 0) + 1
        save(ctx, m)
    }

    /** Text he submitted in a search box (short, no emails or links): remembered separately from normal typing. */
    fun recordTyped(ctx: Context, text: String) {
        val t = text.trim()
        if (t.length !in 2..40 || t.split(Regex("\\s+")).size > 4 || t.contains("@") || t.contains("://") || t.contains(".") || t.count { it.isDigit() } > 2) return
        val known = (starterApps + installed).firstOrNull { it.equals(t, true) }
        recordPick(ctx, known ?: t)
    }

    fun suggest(ctx: Context, query: String, limit: Int = 6): List<String> {
        val q = query.trim().lowercase()
        val best = LinkedHashMap<String, Pair<String, Double>>()
        fun add(name: String, s: Double) { val k = name.lowercase(); val e = best[k]; best[k] = if (e == null) name to s else e.first to (e.second + s) }
        val inst = installed
        // Only apps that are installed (plus what he searched for); the starter list just ranks the ones he likely uses.
        for (a in inst) {
            val si = starterApps.indexOfFirst { it.equals(a, true) }
            add(a, 1.0 + if (si >= 0) 20.0 - si * 0.5 else 0.0)
        }
        for ((n, c) in load(ctx)) add(n, c * 100.0)
        val rows = ArrayList<Triple<String, Int, Double>>()
        for ((k, v) in best) {
            if (q.isEmpty() || k.startsWith(q)) { rows.add(Triple(v.first, 0, v.second)); continue }
            val ws = k.split(' ', '-', '.', '_').filter { it.isNotEmpty() }
            if (ws.drop(1).any { it.startsWith(q) }) rows.add(Triple(v.first, 1, v.second))
        }
        rows.sortWith(compareBy<Triple<String, Int, Double>>({ it.second }, { -it.third }, { it.first }))
        return rows.take(limit).map { it.first }
    }
}

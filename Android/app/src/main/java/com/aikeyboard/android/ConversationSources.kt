package com.aikeyboard.android

import android.app.Notification
import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * What Jordan has already sent in this conversation (per app), so the next phrase builds on it and
 * doesn't repeat it. In memory only, last 6 messages, 30 minutes.
 */
object ConversationMemory {
    private val byApp = HashMap<String, ArrayDeque<Pair<Long, String>>>()

    @Synchronized
    fun recordSent(pkg: String?, text: String) {
        val clean = text.trim().replace('\n', ' ')
        if (pkg.isNullOrEmpty() || clean.length < 2 || clean.length > 400) return
        val q = byApp.getOrPut(pkg) { ArrayDeque() }
        if (q.lastOrNull()?.second == clean) return
        q.addLast(System.currentTimeMillis() to clean)
        while (q.size > 6) q.removeFirst()
    }

    @Synchronized
    fun recent(pkg: String?): List<String> {
        if (pkg.isNullOrEmpty()) return emptyList()
        val cutoff = System.currentTimeMillis() - 30 * 60_000L
        val q = byApp[pkg] ?: return emptyList()
        q.removeAll { it.first < cutoff }
        return q.map { it.second }
    }
}

/**
 * Last few incoming messages from notifications (sender + text), per messaging app. In memory only,
 * never stored or sent anywhere; cleared when Notification access is turned off.
 */
object NotificationContext {
    private data class Msg(val sender: String, val text: String, val at: Long)
    /** 1.7: incoming messages are reply context only for a short while. */
    const val TTL_MS = 15 * 60_000L
    private val byApp = HashMap<String, ArrayDeque<Msg>>()

    @Synchronized
    fun add(pkg: String, sender: String, text: String) {
        val clean = text.trim().replace('\n', ' ')
        if (clean.isEmpty() || clean.length > 500) return
        val q = byApp.getOrPut(pkg) { ArrayDeque() }
        // Re-posted message: it is the newest again.
        q.removeAll { it.text == clean && it.sender == sender.trim().take(40) }
        // 1.7: last message per conversation (sender) wins; older ones from the same sender drop out after 3.
        if (q.count { it.sender == sender.trim().take(40) } >= 3) q.remove(q.first { it.sender == sender.trim().take(40) })
        q.addLast(Msg(sender.trim().take(40), clean, System.currentTimeMillis()))
        while (q.size > 6) q.removeFirst()
    }

    @Synchronized
    fun clear() = byApp.clear()

    /** "Sender: text" lines for this app from the last 15 minutes, oldest first (newest last). */
    @Synchronized
    fun forApp(pkg: String?, includeShellTestPosts: Boolean = false): String {
        if (pkg.isNullOrEmpty()) return ""
        val cutoff = System.currentTimeMillis() - TTL_MS
        val msgs = (byApp[pkg].orEmpty() + if (includeShellTestPosts) byApp["com.android.shell"].orEmpty() else emptyList())
            .filter { it.at >= cutoff }.sortedBy { it.at }.takeLast(6)
        return msgs.joinToString("\n") { if (it.sender.isNotEmpty()) "${it.sender}: ${it.text}" else it.text }
    }

    fun enabled(context: Context): Boolean =
        context.getSharedPreferences("aikeyboard_context", Context.MODE_PRIVATE).getBoolean("use_notifications", true)
}

/**
 * Optional: off until the user grants Notification access in Settings. Keeps the last few incoming
 * messages from messaging apps as reply context (see NotificationContext).
 */
class MessageNotificationService : NotificationListenerService() {
    private val messagingApps = setOf(
        "com.whatsapp", "com.whatsapp.w4b", "org.telegram.messenger", "org.thoughtcrime.securesms",
        "com.facebook.orca", "com.google.android.apps.messaging", "jp.naver.line.android", "com.viber.voip",
        "com.zing.zalo", "com.instagram.android", "com.Slack", "com.discord", "com.microsoft.teams",
        "com.samsung.android.messaging", "com.kakao.talk", "com.wechat", "com.tencent.mm"
    )

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn ?: return
        if (!NotificationContext.enabled(this)) return
        val n = sbn.notification ?: return
        if ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return
        val isDebug = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val extras = n.extras ?: return
        val styleMsgs = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        val isMessaging = sbn.packageName in messagingApps || n.category == Notification.CATEGORY_MESSAGE ||
            styleMsgs != null || (isDebug && sbn.packageName == "com.android.shell")
        if (!isMessaging || sbn.packageName == packageName) return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        if (styleMsgs != null && styleMsgs.isNotEmpty()) {
            for (p in styleMsgs.takeLast(3)) {
                val b = p as? android.os.Bundle ?: continue
                val text = b.getCharSequence("text")?.toString().orEmpty()
                val sender = (if (Build.VERSION.SDK_INT >= 28) {
                    (b.getParcelable("sender_person") as? android.app.Person)?.name?.toString()
                } else null) ?: b.getCharSequence("sender")?.toString() ?: title
                NotificationContext.add(sbn.packageName, sender, text)
            }
        } else {
            val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
            NotificationContext.add(sbn.packageName, title, text)
        }
        // Never log message text (counts only).
        if (isDebug) android.util.Log.d("TemkarKeys", "NOTIF pkg=${sbn.packageName} chars=" + NotificationContext.forApp(sbn.packageName).length)
    }

    override fun onListenerDisconnected() {
        NotificationContext.clear()
        super.onListenerDisconnected()
    }
}

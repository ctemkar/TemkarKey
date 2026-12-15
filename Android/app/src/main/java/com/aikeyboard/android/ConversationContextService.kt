package com.aikeyboard.android

import android.accessibilityservice.AccessibilityService
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Optional, off by default: the user turns it on in Settings > Accessibility > TemkarKey context.
 * While TemkarKey is typing in an app, it reads the visible messages on screen (the other person's
 * text) so phrase suggestions can answer them. Nothing is stored on disk or sent anywhere: the text
 * lives in memory for two minutes, only for the app in front. Password fields, the field being
 * typed in, and TemkarKey's own windows are skipped.
 */
class ConversationContextService : AccessibilityService() {
    private var lastScan = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val now = SystemClock.uptimeMillis()
        if (now - lastScan < 600) return
        lastScan = now
        val root = try { rootInActiveWindow } catch (_: Exception) { null } ?: return
        val pkg = root.packageName?.toString().orEmpty()
        if (pkg.isEmpty() || pkg == packageName || pkg == "com.android.systemui") return
        val lines = ArrayList<String>()
        collect(root, 0, lines)
        if (lines.isEmpty()) return
        ScreenContext.update(pkg, lines.takeLast(8).joinToString("\n").takeLast(1200))
    }

    private fun collect(node: AccessibilityNodeInfo?, depth: Int, out: MutableList<String>) {
        if (node == null || depth > 25 || out.size >= 80) return
        if (!node.isPassword && !(node.isEditable && node.isFocused) && node.isVisibleToUser) {
            val t = node.text?.toString()?.replace('\n', ' ')?.trim().orEmpty()
            if (t.length in 2..400 && t.any { it.isLetter() } && out.lastOrNull() != t) out.add(t)
        }
        for (i in 0 until node.childCount) {
            val child = try { node.getChild(i) } catch (_: Exception) { null }
            collect(child, depth + 1, out)
        }
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        ScreenContext.clear()
        super.onDestroy()
    }
}

/** Latest on-screen conversation text, in memory only. */
object ScreenContext {
    @Volatile private var pkg = ""
    @Volatile private var text = ""
    @Volatile private var at = 0L

    fun update(packageName: String, value: String) { pkg = packageName; text = value; at = SystemClock.uptimeMillis() }
    fun clear() { pkg = ""; text = ""; at = 0L }

    /** Text for this app if it was read in the last two minutes, else "". */
    fun forApp(packageName: String?): String {
        if (packageName.isNullOrEmpty() || packageName != pkg) return ""
        return if (SystemClock.uptimeMillis() - at < 120_000L) text else ""
    }
}

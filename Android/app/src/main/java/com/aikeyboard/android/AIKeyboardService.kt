package com.aikeyboard.android

import android.content.ClipboardManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.inputmethodservice.InputMethodService
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.BaseAdapter
import android.widget.ListView
import android.widget.PopupMenu
import android.widget.TextView
import java.io.File

class AIKeyboardService : InputMethodService() {
    private var rollingBuffer = ""
    private var suppressNextAutoCapital = false

    private enum class KeyboardSize(
        val prefValue: String,
        val label: String,
        val keyRowHeightDp: Int,
        val candidateHeightDp: Int,
        val letterSp: Float,
        val specialSp: Float
    ) {
        STANDARD("standard", "S", 42, 34, 18f, 13f),
        LARGE("large", "L", 54, 40, 22f, 15f),
        EXTRA_LARGE("extraLarge", "XL", 66, 46, 26f, 17f);

        companion object {
            fun fromPref(value: String?): KeyboardSize =
                entries.firstOrNull { it.prefValue == value } ?: STANDARD
        }
    }

    private lateinit var store: PersonalHistoryStore
    private val mainHandler = Handler(Looper.getMainLooper()); private val cloudReplyClient = CloudReplyClient()
    private var debounceRunnable: Runnable? = null
    private var backspaceRepeatRunnable: Runnable? = null
    private var isBackspaceHeld = false

    private var rootLayout: LinearLayout? = null
    private var candidateScrollView: HorizontalScrollView? = null
    private var candidateRow: LinearLayout? = null
    private var phraseScrollView: HorizontalScrollView? = null
    private var phraseRow: LinearLayout? = null
    private var phraseBar: LinearLayout? = null
    private var phraseList: ListView? = null
    private var phraseListButton: TextView? = null
    private var expandedPhraseList = false
    private var keyboardRowsContainer: LinearLayout? = null
    private var sizeButton: TextView? = null
    private var pasteButton: TextView? = null

    private var currentCandidates: List<String> = emptyList()
    private var allWordCandidates: List<String> = emptyList()
    private var expandedWordMore = false
    private var currentPhrases: List<String> = emptyList()
    private var currentPhraseRowIsReply = false
    private var currentPhraseEntries: List<PhraseRow.Entry> = emptyList()
    private var currentPhraseInput: List<String> = emptyList()
    private var lastSentenceContext: String = ""
    private var lastWordPrefix: String = ""
    private var activePinContext: String = ""
    private var cloudQueryGeneration = 0
    private var lastCommittedWord: String? = null
    private var isShifted = false
    private var isNumbersMode = false
    private var keyboardSize = KeyboardSize.STANDARD
    private var consumedTabDown = false

    override fun onCreate() {
        super.onCreate()
        store = PersonalHistoryStore.getInstance(this)
        keyboardSize = loadKeyboardSize()
        Thread { runCatching { store.warmUp() } }.start()
    }

    override fun onCreateInputView(): View {
        keyboardSize = loadKeyboardSize()
        val isDark = isDarkMode()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(if (isDark) Color.parseColor("#242426") else Color.parseColor("#D1D5DC"))
            setPadding(dp(4), dp(6), dp(4), dp(6))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            setOnApplyWindowInsetsListener { v, insets ->
                val bottomInset = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.R) {
                    insets.getInsets(android.view.WindowInsets.Type.systemBars()).bottom
                } else {
                    @Suppress("DEPRECATION")
                    insets.systemWindowInsetBottom
                }
                v.setPadding(dp(4), dp(6), dp(4), dp(6) + bottomInset)
                insets
            }
        }
        rootLayout = root

        // Top bar: 3 equal word slots + Paste Context + Size toggle
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(keyboardSize.candidateHeightDp)
            ).apply {
                bottomMargin = dp(4)
            }
        }

        val cScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f).apply {
                marginEnd = dp(6)
            }
        }
        val cRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }
        cScroll.addView(cRow)
        candidateScrollView = cScroll
        candidateRow = cRow

        val pBtn = makeUtilityButton("📋", isDark).apply {
            layoutParams = LinearLayout.LayoutParams(dp(34), LinearLayout.LayoutParams.MATCH_PARENT).apply {
                marginEnd = dp(4)
            }
            setOnClickListener { pasteContextFromClipboard() }
        }
        pasteButton = pBtn

        val sBtn = makeUtilityButton(keyboardSize.label, isDark).apply {
            layoutParams = LinearLayout.LayoutParams(dp(36), LinearLayout.LayoutParams.MATCH_PARENT)
            setOnClickListener { cycleKeyboardSize() }
        }
        sizeButton = sBtn

        topBar.addView(cScroll)
        topBar.addView(pBtn)
        val shotBtn = makeUtilityButton("📸", isDark).apply {
            layoutParams = LinearLayout.LayoutParams(dp(34), LinearLayout.LayoutParams.MATCH_PARENT).apply { marginEnd = dp(4) }
            setOnClickListener {
                val service = ConversationContextService.instance
                if (service == null) {
                    android.widget.Toast.makeText(this@AIKeyboardService, "Enable TemkarKeys context in Accessibility settings first", android.widget.Toast.LENGTH_LONG).show()
                } else {
                    service.captureScreenshotContext { ok -> mainHandler.post { android.widget.Toast.makeText(this@AIKeyboardService, if (ok) "Screenshot saved on-device (OCR coming; screen text context is active)" else "Screenshot failed", android.widget.Toast.LENGTH_LONG).show() } }
                }
            }
        }
        topBar.addView(shotBtn)
        topBar.addView(sBtn)
        root.addView(topBar)

        // Separate horizontally scrollable sentence/phrase pill strip
        val pBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(34)
            ).apply { bottomMargin = dp(4) }
        }
        val pScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            layoutParams = LinearLayout.LayoutParams(
                0, LinearLayout.LayoutParams.MATCH_PARENT, 1f
            )
        }
        val pRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }
        pScroll.addView(pRow)
        phraseScrollView = pScroll
        phraseRow = pRow
        pBar.addView(pScroll)
        val listButton = makeUtilityButton("⌄", isDark).apply {
            contentDescription = "Expand phrase list"
            layoutParams = LinearLayout.LayoutParams(dp(40), LinearLayout.LayoutParams.MATCH_PARENT)
            setOnClickListener {
                expandedPhraseList = !expandedPhraseList
                updateCandidateBar(allWordCandidates, currentPhraseInput, currentPhraseRowIsReply)
            }
        }
        phraseListButton = listButton
        val menuBtn = makeUtilityButton("\u2630", isDark).apply {
            contentDescription = "Candidate menu"
            setOnClickListener {
                val popup = PopupMenu(this@AIKeyboardService, this)
                popup.menu.add("Phrase list")
                popup.menu.add("Copied context")
                popup.menu.add("Screenshot / cloud context")
                popup.menu.add("Keyboard size")
                popup.setOnMenuItemClickListener { item ->
                    when (item.title) {
                        "Phrase list" -> listButton.performClick()
                        "Copied context" -> pBtn.performClick()
                        "Screenshot / cloud context" -> shotBtn.performClick()
                        "Keyboard size" -> sBtn.performClick()
                    }
                    true
                }
                popup.show()
            }
        }
        topBar.addView(menuBtn)
        phraseBar = pBar
        root.addView(pBar)

        val list = ListView(this).apply {
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(150)
            ).apply { bottomMargin = dp(4) }
        }
        phraseList = list
        root.addView(list)

        // Keyboard key rows
        val keysContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            )
        }
        keyboardRowsContainer = keysContainer
        root.addView(keysContainer)

        isShifted = shouldAutoCapitalize()
        rebuildKeyRows()
        schedulePredictions()
        return root
    }

    override fun onEvaluateInputViewShown(): Boolean {
        super.onEvaluateInputViewShown()
        return true
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        expandedPhraseList = false
        phraseList?.adapter = null
        phraseList?.visibility = View.GONE
        autoSpaceBefore = null
        AppSuggester.refresh(applicationContext)
        val latest = loadKeyboardSize()
        if (latest != keyboardSize) {
            applyKeyboardSize(latest)
        }
        updateAutoShift()
        schedulePredictions()
    }

    override fun onUpdateSelection(
        oldSelStart: Int, oldSelEnd: Int,
        newSelStart: Int, newSelEnd: Int,
        candidatesStart: Int, candidatesEnd: Int
    ) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        updateAutoShift()
        schedulePredictions()
    }

    private var consumedHwKey: Int? = null

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        // Hardware / injected key events (physical keyboard, adb input): autocorrect on space and
        // punctuation and undo with backspace, the same as the on-screen keys.
        val plain = !event.isCtrlPressed && !event.isAltPressed && !event.isMetaPressed
        if (plain && currentInputConnection != null) {
            if (keyCode == KeyEvent.KEYCODE_SPACE) {
                handleKeyTap("space")
                consumedHwKey = keyCode
                return true
            }
            // 1.5: a physical / injected Enter works like the on-screen return key (learns the sentence he sent).
            if ((keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) && event.repeatCount == 0 && !event.isShiftPressed) {
                handleKeyTap("return")
                consumedHwKey = keyCode
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_DEL) {
                autoSpaceBefore = null
                if (lastAutocorrection != null) {
                    performBackspace()
                    consumedHwKey = keyCode
                    return true
                }
                // adb / hardware DEL deletes via the framework; still refresh so a blank field never leaves an empty bar
                consumedHwKey = keyCode
                mainHandler.post { schedulePredictions() }
                return false
            }
            val ch = event.unicodeChar.toChar()
            if (event.unicodeChar != 0 && ch in "?.,!;:%)]") {
                handleKeyTap(ch.toString())
                consumedHwKey = keyCode
                return true
            }
            if (event.isPrintingKey) {
                lastAutocorrection = null
                autoSpaceBefore = null
            }
        }
        if (keyCode == KeyEvent.KEYCODE_TAB && event.repeatCount == 0) {
            // Tab takes the top word pill; a phrase only when it is his own recalled sentence or the only pill.
            val firstPhrase = currentPhrases.firstOrNull { !it.startsWith("ⓘ") }
            val choosePhrase = firstPhrase != null && (firstPhrase == currentRecalled || currentCandidates.isEmpty())
            val top = if (choosePhrase) firstPhrase else currentCandidates.firstOrNull()
            if (top != null) {
                consumedTabDown = true
                insertCandidate(top, sentencePhrase = choosePhrase && currentPhraseEntries.firstOrNull { !it.full.startsWith("ⓘ") }?.isReply == false)
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (consumedHwKey == keyCode) {
            consumedHwKey = null
            return true
        }
        if (keyCode == KeyEvent.KEYCODE_TAB && consumedTabDown) {
            consumedTabDown = false
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    override fun onDestroy() {
        stopBackspaceRepeat()
        debounceRunnable?.let { mainHandler.removeCallbacks(it) }
        super.onDestroy()
    }

    private fun loadKeyboardSize(): KeyboardSize {
        val prefs = getSharedPreferences("aikeyboard_prefs", Context.MODE_PRIVATE)
        return KeyboardSize.fromPref(prefs.getString("keyboardSize", "standard"))
    }

    private fun cycleKeyboardSize() {
        val next = when (keyboardSize) {
            KeyboardSize.STANDARD -> KeyboardSize.LARGE
            KeyboardSize.LARGE -> KeyboardSize.EXTRA_LARGE
            KeyboardSize.EXTRA_LARGE -> KeyboardSize.STANDARD
        }
        getSharedPreferences("aikeyboard_prefs", Context.MODE_PRIVATE)
            .edit()
            .putString("keyboardSize", next.prefValue)
            .apply()
        applyKeyboardSize(next)
    }

    private fun applyKeyboardSize(newSize: KeyboardSize) {
        keyboardSize = newSize
        sizeButton?.text = newSize.label
        (candidateScrollView?.parent as? View)?.layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            dp(newSize.candidateHeightDp)
        ).apply { bottomMargin = dp(4) }
        rebuildKeyRows()
        rootLayout?.requestLayout()
    }

    private fun pasteContextFromClipboard() {
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
        val clip = cm?.primaryClip?.getItemAt(0)?.coerceToText(this)?.toString()?.trim().orEmpty()
        if (clip.isEmpty()) return
        File(filesDir, "context.txt").writeText(clip)
        pasteButton?.alpha = 0.4f
        pasteButton?.animate()?.alpha(1f)?.setDuration(250)?.start()
        schedulePredictions()
    }

    private fun contextWords(prefix: String): List<String> {
        // Captured notification/accessibility context, ranked by salience
        // (recent/imperative/question/quoted/name), single-letter prefix ok.
        return try {
            val ctx = File(filesDir, "context.txt").takeIf { it.exists() }?.readText().orEmpty()
            contextWordMatches(prefix, ctx, 3)
        } catch (e: Exception) { emptyList() }
    }

    private fun rebuildKeyRows() {
        stopBackspaceRepeat()
        val container = keyboardRowsContainer ?: return
        container.removeAllViews()
        val isDark = isDarkMode()

        val row0Keys = if (isNumbersMode) {
            listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "0")
        } else {
            listOf("q", "w", "e", "r", "t", "y", "u", "i", "o", "p")
        }
        val row1Keys = if (isNumbersMode) {
            listOf("-", "/", ":", ";", "(", ")", "$", "&", "@", "\"")
        } else {
            listOf("a", "s", "d", "f", "g", "h", "j", "k", "l")
        }
        val row2MidKeys = if (isNumbersMode) {
            listOf(".", ",", "?", "!", "'")
        } else {
            listOf("z", "x", "c", "v", "b", "n", "m")
        }
        val row2Left = if (isNumbersMode) "ABC" else "⇧"
        val row3Left = if (isNumbersMode) "ABC" else "123"

        // Row 0
        container.addView(makeKeyRow(row0Keys, isDark, sidePaddingDp = 0, bottomMarginDp = 6))

        // Row 1
        container.addView(
            makeKeyRow(
                row1Keys,
                isDark,
                sidePaddingDp = if (isNumbersMode) 0 else 16,
                bottomMarginDp = 6
            )
        )

        // Row 2: Shift/ABC + middle keys + Backspace
        val row2 = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(keyboardSize.keyRowHeightDp)
            ).apply { bottomMargin = dp(6) }
        }
        val leftBtn = makeKeyButton(keyTitle(row2Left), row2Left, isDark, weight = 1.35f)
        row2.addView(leftBtn)
        for (k in row2MidKeys) {
            row2.addView(makeKeyButton(keyTitle(k), k, isDark, weight = 1f))
        }
        val delBtn = makeKeyButton("⌫", "⌫", isDark, weight = 1.35f)
        row2.addView(delBtn)
        container.addView(row2)

        // Row 3: 123/ABC, Globe, Space, Return
        val row3 = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(keyboardSize.keyRowHeightDp)
            )
        }
        row3.addView(makeKeyButton(row3Left, row3Left, isDark, weight = 1.3f))
        row3.addView(makeKeyButton("🌐", "🌐", isDark, weight = 1.1f))
        row3.addView(makeKeyButton("space", "space", isDark, weight = 4.6f))
        row3.addView(makeKeyButton("return", "return", isDark, weight = 2.0f))
        container.addView(row3)
    }

    private fun makeKeyRow(
        keys: List<String>,
        isDark: Boolean,
        sidePaddingDp: Int,
        bottomMarginDp: Int
    ): LinearLayout {
        return LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(sidePaddingDp), 0, dp(sidePaddingDp), 0)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(keyboardSize.keyRowHeightDp)
            ).apply { bottomMargin = dp(bottomMarginDp) }
            for (k in keys) {
                addView(makeKeyButton(keyTitle(k), k, isDark, weight = 1f))
            }
        }
    }

    private fun keyTitle(rawKey: String): String =
        if (!isNumbersMode && isShifted && rawKey.length == 1) rawKey.uppercase() else rawKey

    private fun makeKeyButton(
        displayTitle: String,
        rawKey: String,
        isDark: Boolean,
        weight: Float
    ): TextView {
        val isPrimary = rawKey.length == 1 || rawKey == "space"
        val isShiftActive = rawKey == "⇧" && isShifted
        val bgColor = when {
            isShiftActive -> Color.WHITE
            isPrimary -> if (isDark) Color.parseColor("#5C5C5E") else Color.WHITE
            else -> if (isDark) Color.parseColor("#3A3A3C") else Color.parseColor("#AEB3BC")
        }
        val textColor = when {
            isShiftActive -> Color.BLACK
            isDark -> Color.WHITE
            else -> Color.parseColor("#111111")
        }
        val fontSizeSp = if (rawKey in setOf("space", "return", "123", "ABC", "⇧", "⌫", "🌐")) {
            keyboardSize.specialSp
        } else {
            keyboardSize.letterSp
        }

        return TextView(this).apply {
            text = displayTitle
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, fontSizeSp)
            gravity = Gravity.CENTER
            includeFontPadding = false
            background = GradientDrawable().apply {
                setColor(bgColor)
                cornerRadius = dp(6).toFloat()
            }
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, weight).apply {
                marginStart = dp(2)
                marginEnd = dp(2)
            }
            setOnTouchListener { v, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        v.alpha = 0.65f
                        if (rawKey == "⌫") {
                            startBackspaceRepeat()
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        v.alpha = 1f
                        if (rawKey == "⌫") {
                            stopBackspaceRepeat()
                            updateAutoShift()
                        } else {
                            handleKeyTap(rawKey)
                        }
                        true
                    }
                    MotionEvent.ACTION_CANCEL -> {
                        v.alpha = 1f
                        if (rawKey == "⌫") {
                            stopBackspaceRepeat()
                        }
                        true
                    }
                    else -> false
                }
            }
        }
    }

    private fun startBackspaceRepeat() {
        isBackspaceHeld = true
        performBackspace()
        stopBackspaceRepeatOnlyRunnable()
        val runnable = object : Runnable {
            override fun run() {
                if (!isBackspaceHeld) return
                performBackspace()
                mainHandler.postDelayed(this, 75L)
            }
        }
        backspaceRepeatRunnable = runnable
        mainHandler.postDelayed(runnable, 380L)
    }

    private fun stopBackspaceRepeat() {
        isBackspaceHeld = false
        stopBackspaceRepeatOnlyRunnable()
    }

    private fun stopBackspaceRepeatOnlyRunnable() {
        backspaceRepeatRunnable?.let { mainHandler.removeCallbacks(it) }
        backspaceRepeatRunnable = null
    }

    private data class Autocorrection(val original: String, val corrected: String, val separator: String)

    /** Last autocorrect applied on space/punctuation, so an immediate backspace can undo it. */
    private var lastAutocorrection: Autocorrection? = null

    /**
     * Autocorrect on commit: if the word just typed is a misspelling with a high-confidence fix,
     * replace it in the text field. Returns (original, replacement) so backspace can undo it.
     */
    private fun applyAutocorrectIfNeeded(ic: InputConnection): Pair<String, String>? {
        if (isSearchField()) return null   // never autocorrect app names / searches
        ic.finishComposingText()
        val before = ic.getTextBeforeCursor(64, 0)?.toString().orEmpty()
        if (before.isEmpty() || !before.last().isLetter()) return null
        var start = before.length
        while (start > 0 && (before[start - 1].isLetter() || before[start - 1] == '\'' || before[start - 1] == '’')) start--
        val word = before.substring(start)
        if (start > 0) {
            val pc = before[start - 1]
            if (!(pc.isWhitespace() || pc == '"' || pc == '(' || pc == '“')) return null
        }
        // v1.27 (parity with iOS v1.25): standalone "i" and lowercase i-contractions become "I" / "I'm" ...
        val iLower = word.replace('’', '\'')
        if (word.firstOrNull() == 'i' && iLower in setOf("i", "i'm", "i'll", "i've", "i'd")) {
            val replacement = "I" + word.drop(1)
            ic.beginBatchEdit()
            ic.deleteSurroundingText(word.length, 0)
            ic.commitText(replacement, 1)
            ic.endBatchEdit()
            return word to replacement
        }
        if (word.length < 2 || word.contains('\'') || word.contains('’') || !word.all { it.code < 128 }) return null
        if (word.length > 1 && word == word.uppercase()) return null
        val head = before.substring(0, start).trimEnd()
        val atSentenceStart = head.isEmpty() || head.last() in ".!?\n"
        // 1.10: brand first so "Iphone"/"whatsapp" fix before any mid-caps bail.
        val brand = store.brandFix(word)
        if (brand == null && word.drop(1).any { it.isUpperCase() }) return null
        if (brand == null && word.first().isUpperCase() && !atSentenceStart) return null
        val fix = if (brand != null) {
            brand
        } else {
            val typoFix = store.autocorrection(word)
            (typoFix?.let { GrammarNumberAgreement.correctWord(it, head, store::isKnownWord) }
                ?: store.grammarAgreementCorrection(word, head)) ?: return null
        }
        if (brand == null && fix.equals(word, ignoreCase = true)) return null
        val replacement = if (brand == null && word.first().isUpperCase()) fix.replaceFirstChar { it.uppercaseChar() } else fix
        ic.beginBatchEdit()
        ic.deleteSurroundingText(word.length, 0)
        ic.commitText(replacement, 1)
        ic.endBatchEdit()
        return word to replacement
    }

    private fun performBackspace() {
        autoSpaceBefore = null
        val ic = currentInputConnection ?: return
        lastAutocorrection?.let { ac ->
            lastAutocorrection = null
            val tail = ac.corrected + ac.separator
            val before = ic.getTextBeforeCursor(tail.length + 2, 0)?.toString().orEmpty()
            if (before.endsWith(tail)) {
                // Undo the autocorrect: restore exactly what the user typed and stop correcting it.
                ic.beginBatchEdit()
                ic.deleteSurroundingText(tail.length, 0)
                ic.commitText(ac.original, 1)
                ic.endBatchEdit()
                store.rejectAutocorrection(ac.original)
                lastCommittedWord = null
                schedulePredictions()
                return
            }
        }
        lastCommittedWord?.let { committed ->
            val before = ic.getTextBeforeCursor(200, 0)?.toString().orEmpty()
            if (before.endsWith(committed) || before.endsWith("$committed ")) {
                store.removeWord(committed)
                lastCommittedWord = null
            }
        }
        ic.deleteSurroundingText(1, 0)
        schedulePredictions()
    }

    private var autoSpaceBefore: String? = null

    private fun handleKeyTap(rawKey: String) {
        val ic = currentInputConnection ?: return
        when (rawKey) {
            "🌐" -> {
                val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showInputMethodPicker()
            }
            "⇧" -> {
                val now = System.currentTimeMillis()
                if (capsLock) { capsLock = false; isShifted = false }
                else if (now - lastShiftTap < 400) { capsLock = true; isShifted = true }
                else isShifted = !isShifted
                lastShiftTap = now
                rebuildKeyRows()
            }
            "123", "ABC" -> {
                isNumbersMode = !isNumbersMode
                rebuildKeyRows()
                if (!isNumbersMode) updateAutoShift()   // v1.27 (parity with iOS v1.25): re-apply sentence-start shift on ABC
            }
            "space" -> {
                autoSpaceBefore = null
                ic.finishComposingText()
                var corrected = applyAutocorrectIfNeeded(ic)
                // 1.10: if brand casing still wrong after the normal AC pass (adb/composing edge cases), force it.
                if (corrected == null) {
                    val before = ic.getTextBeforeCursor(64, 0)?.toString().orEmpty()
                    if (before.isNotEmpty() && before.last().isLetter()) {
                        var start = before.length
                        while (start > 0 && before[start - 1].isLetter()) start--
                        val word = before.substring(start)
                        store.brandFix(word)?.let { b ->
                            ic.beginBatchEdit(); ic.deleteSurroundingText(word.length, 0); ic.commitText(b, 1); ic.endBatchEdit()
                            corrected = word to b
                        }
                    }
                }
                commitCurrentWord(isReturn = false)
                ic.commitText(" ", 1)
                lastAutocorrection = corrected?.let { Autocorrection(it.first, it.second, " ") }
                updateAutoShift()
                schedulePredictions()
            }
            "return" -> {
                autoSpaceBefore = null
                if (isSearchField() && !isSecureField()) AppSuggester.recordTyped(this, ic.getTextBeforeCursor(60, 0)?.toString().orEmpty() + ic.getTextAfterCursor(60, 0)?.toString().orEmpty())
                applyAutocorrectIfNeeded(ic)
                lastAutocorrection = null
                commitCurrentWord(isReturn = true)
                // Remember what was sent in this conversation (per app, memory only).
                val sentText = (ic.getTextBeforeCursor(1000, 0)?.toString().orEmpty() + ic.getTextAfterCursor(1000, 0)?.toString().orEmpty())
                // v1.32: if Return sends (chat action), remember the text so a host that still reports it for a
                // moment after clearing the field cannot resurrect it as a stale prefix/context.
                run {
                    val imeA = (currentInputEditorInfo?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
                    val multi = (currentInputEditorInfo?.inputType ?: 0) and InputType.TYPE_TEXT_FLAG_MULTI_LINE != 0
                    val beforeSend = ic.getTextBeforeCursor(1000, 0)?.toString().orEmpty()
                    if (!multi && imeA != EditorInfo.IME_ACTION_NONE && imeA != EditorInfo.IME_ACTION_UNSPECIFIED && beforeSend.isNotEmpty()) {
                        pendingSendText = beforeSend
                        pendingSendAt = android.os.SystemClock.uptimeMillis()
                    }
                }
                if (!isSecureField()) ConversationMemory.recordSent(currentInputEditorInfo?.packageName, sentText)
                val info = currentInputEditorInfo
                val imeAction = (info?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
                if (imeAction != EditorInfo.IME_ACTION_NONE &&
                    imeAction != EditorInfo.IME_ACTION_UNSPECIFIED &&
                    (info?.inputType ?: 0) and InputType.TYPE_TEXT_FLAG_MULTI_LINE == 0
                ) {
                    ic.performEditorAction(imeAction)
                } else {
                    ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                    ic.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
                }
                updateAutoShift()
                clearCandidates()
            }
            else -> {
                lastCommittedWord = null
                lastAutocorrection = null
                val out = if (!isNumbersMode && isShifted && rawKey.length == 1) rawKey.uppercase() else rawKey
                val before = ic.getTextBeforeCursor(400, 0)?.toString().orEmpty()
                val replacement = PunctuationSpacing.replacement(
                    out, autoSpaceBefore != null && autoSpaceBefore == before && ic.getSelectedText(0).isNullOrEmpty(),
                    before, ic.getTextAfterCursor(1, 0)?.toString().orEmpty()
                )
                autoSpaceBefore = null
                val punctuationFix = if (replacement == null && out.length == 1 && out[0] in ",.!?;:") applyAutocorrectIfNeeded(ic) else null
                if (replacement != null) ic.deleteSurroundingText(1, 0)
                ic.commitText(replacement ?: out, 1)
                lastAutocorrection = punctuationFix?.let { Autocorrection(it.first, it.second, out) }
                if (isShifted && !capsLock) {
                    isShifted = false
                    rebuildKeyRows()
                }
                if (out in setOf(".", "!", "?")) {
                    val context = ic.getTextBeforeCursor(400, 0)?.toString().orEmpty()
                    val raw = if (replacement != null && context.endsWith(" ")) context.dropLast(1) else context
                    val withoutLast = if (raw.endsWith(out)) raw.dropLast(out.length) else raw
                    val prevBreak = withoutLast.lastIndexOfAny(charArrayOf('.', '!', '?', '\n'))
                    val completed = (if (prevBreak >= 0) withoutLast.substring(prevBreak + 1) else withoutLast).trim() + out
                    if (!isSecureField() && isCleanSentence(completed)) {
                        store.recordSentence(completed)
                    }
                }
                schedulePredictions()
            }
        }
    }

    /** Password / secure fields: nothing typed there is learned, remembered or suggested from. */
    private fun isSecureField(): Boolean {
        val t = currentInputEditorInfo?.inputType ?: return false
        val cls = t and InputType.TYPE_MASK_CLASS
        val v = t and InputType.TYPE_MASK_VARIATION
        return (cls == InputType.TYPE_CLASS_TEXT && (v == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
            v == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD || v == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD)) ||
            (cls == InputType.TYPE_CLASS_NUMBER && v == InputType.TYPE_NUMBER_VARIATION_PASSWORD)
    }

    private var searchApps = false
    private var searchQuery = ""

    /** A launcher, or a field whose IME action is Search: suggestions are apps / past searches, learned apart from normal text. */
    private fun isSearchField(): Boolean {
        val info = currentInputEditorInfo ?: return false
        val action = info.imeOptions and EditorInfo.IME_MASK_ACTION
        return action == EditorInfo.IME_ACTION_SEARCH || AppSuggester.isLauncherPackage(info.packageName)
    }

    private fun schedulePredictions() {
        cloudQueryGeneration += 1
        debounceRunnable?.let { mainHandler.removeCallbacks(it) }
        activePinContext = ""
        if (isSecureField()) {
            updateCandidateBar(emptyList(), emptyList())
            return
        }
        if (isSearchField() && !isSecureField()) {
            val q = currentInputConnection?.getTextBeforeCursor(60, 0)?.toString().orEmpty()
            if (q.length <= 40 && !q.contains("\n")) {
                val hits = AppSuggester.suggest(this, q, 6)
                if (hits.isNotEmpty()) {
                    searchApps = true
                    searchQuery = q
                    lastSentenceContext = q
                    lastWordPrefix = ""
                    updateCandidateBar(hits, emptyList())
                    return
                }
            }
        }
        searchApps = false
        val sentence = readCurrentSentence()
        val words = sentence.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        val hasTrailingSpace = sentence.endsWith(" ")
        val prefix = if (hasTrailingSpace) "" else (words.lastOrNull() ?: "")
        val prevWord = if (hasTrailingSpace) words.lastOrNull() else words.getOrNull(words.size - 2)

        lastSentenceContext = sentence
        lastWordPrefix = prefix

        val runnable = Runnable {
            // Context with finished typos fixed, so the autocorrected word drives next-word picks.
            val ctxSentence = store.correctedContext(sentence)
            val effectivePrevWord = if (prefix.isEmpty() && prevWord != null) {
                store.typoCorrection(prevWord) ?: if (!store.isKnownWord(prevWord)) {
                    store.fuzzyWordMatches(prevWord, limit = 1).firstOrNull() ?: prevWord
                } else {
                    prevWord
                }
            } else {
                prevWord
            }
            val ctxWords = contextWords(prefix)
            val multiWordNext = if (prefix.isEmpty()) PersonalHistoryStore.contextualNextWords(ctxSentence) else emptyList()
            val typoFix = if (prefix.isNotEmpty()) store.typoCorrection(prefix, isPartial = true) else null
            val isKnown = prefix.isNotEmpty() && typoFix == null && store.isKnownWord(prefix)
            val cleanPrefix = store.prefixMatches(prefix, effectivePrevWord, limit = 6, includeUncensoredFallback = false, contextBefore = ctxSentence)
            val englishMatches = store.englishCompletions(prefix, limit = 6)
            val typoPrefixMatches = if (!isKnown && prefix.length >= 4) {
                store.prefixTypoCompletions(prefix, 8).filter { store.isPresentableWord(it) }
            } else emptyList()
            val primaryPool = mutableListOf<String>()
            if (typoFix != null) primaryPool.add(typoFix)
            // Echo the typed letters only when they are a finished real word, not a fragment ("th").
            if (isKnown && !hasTrailingSpace && store.shouldEchoTypedWord(prefix)) primaryPool.add(prefix)
            primaryPool.addAll(multiWordNext)
            primaryPool.addAll(ctxWords)
            primaryPool.addAll(cleanPrefix)
            primaryPool.addAll(englishMatches)
            primaryPool.addAll(typoPrefixMatches)
            val fuzzyMatches = if (!isKnown && prefix.length >= 2 && typoPrefixMatches.isEmpty()) {
                store.fuzzyWordMatches(prefix, limit = 4)
            } else emptyList()
            if (!isKnown && prefix.length in 2..3 && fuzzyMatches.isNotEmpty()) {
                val topFuzzy = fuzzyMatches.first()
                if (primaryPool.none { it.equals(topFuzzy, ignoreCase = true) }) {
                    val ultraHighFreq = setOf("the", "and", "for", "you", "that", "this", "with", "have", "are", "not")
                    val insertIdx = if (ultraHighFreq.contains(topFuzzy.lowercase())) 0 else minOf(2, primaryPool.size)
                    primaryPool.add(insertIdx, topFuzzy)
                }
            }
            primaryPool.addAll(fuzzyMatches)
            val uncensoredExtra = if (!isKnown && primaryPool.distinctBy { it.lowercase() }.size < 3 && prefix.length >= 3) {
                store.uncensoredPrefixMatches(prefix.lowercase(), 3)
            } else emptyList()
            val wordMatches = rankWordsForSentence(
                (primaryPool + uncensoredExtra).distinctBy { it.lowercase() },
                ctxSentence,
                prefix
            )
            // Generic fillers ("you", "quite") only at the start of a sentence; after a word, only
            // words that fit it. Fewer suggestions beat junk.
            val atSentenceStart = ctxSentence.isBlank() || ctxSentence.trimEnd().lastOrNull()?.let { it in ".!?" } == true
            val topWords = if (prefix.isEmpty() && atSentenceStart) store.topWords(limit = 10) else emptyList()
            val pastedFile = File(filesDir, "context.txt")
            val pastedContext = if (pastedFile.exists() && (System.currentTimeMillis() - pastedFile.lastModified() < 600_000L)) {
                runCatching { pastedFile.readText() }.getOrNull().orEmpty()
            } else {
                ""
            }
            val info = currentInputEditorInfo
            val variation = (info?.inputType ?: 0) and InputType.TYPE_MASK_VARIATION
            val imeAction = (info?.imeOptions ?: 0) and EditorInfo.IME_MASK_ACTION
            val fieldHint = when {
                imeAction == EditorInfo.IME_ACTION_SEARCH -> "search lookup query"
                variation == InputType.TYPE_TEXT_VARIATION_URI -> "website link url"
                variation == InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS ||
                    variation == InputType.TYPE_TEXT_VARIATION_EMAIL_SUBJECT -> "email follow up details"
                imeAction == EditorInfo.IME_ACTION_SEND -> "chat message reply"
                else -> "notes writing body"
            }
            val afterCursor = currentInputConnection?.getTextAfterCursor(240, 0)?.toString()?.trim().orEmpty()
            // Other person's messages on screen (optional Accessibility service, in memory only).
            val screenContext = ScreenContext.forApp(info?.packageName)
            if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0 && screenContext.isNotEmpty()) {
                android.util.Log.d("TemkarKeys", "CONTEXT chars=" + screenContext.length)
            }
            // Incoming messages from notifications for this app (optional, in memory only) and what
            // Jordan already sent in this conversation ("Me:" lines, so replies build on it).
            val isDebugBuild = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
            val notifContext = if (NotificationContext.enabled(this)) NotificationContext.forApp(info?.packageName, includeShellTestPosts = isDebugBuild) else ""
            val ownRecent = ConversationMemory.recent(info?.packageName)
            if (isDebugBuild && (notifContext.isNotEmpty() || ownRecent.isNotEmpty())) {
                android.util.Log.d("TemkarKeys", "CONVO notifChars=" + notifContext.length + " meCount=" + ownRecent.size)
            }
            val fullContext = listOf(ownRecent.joinToString("\n") { "Me: " + it }, notifContext, screenContext, afterCursor, pastedContext, fieldHint)
                .filter { it.isNotBlank() }
                .joinToString("\n")
            activePinContext = listOf(ownRecent.joinToString("\n") { "Me: " + it }, notifContext, screenContext, afterCursor, pastedContext)
                .filter { it.isNotBlank() }.joinToString("\n")
            val hasIncomingConversation = screenContext.isNotBlank() || pastedContext.isNotBlank() || afterCursor.isNotBlank() ||
                notifContext.isNotBlank()
            if (ctxSentence.isBlank() && !searchApps) {
                val starters = greetingStarters(java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY),
                    hasIncomingConversation, isSecureField())
                if (starters.isNotEmpty()) {
                    updateCandidateBar(starters, store.sentenceMatches("", conversationContext = fullContext, limit = 5))
                    return@Runnable
                }
            }
            val phrases = store.sentenceMatches(ctxSentence, conversationContext = fullContext, limit = 6)

            val keepCap = prefix.firstOrNull()?.isUpperCase() == true || (prefix.isEmpty() && isShifted)
            fun matchCase(w: String): String {
                val lower = w.lowercase()
                store.casedDisplay(lower)?.let { own ->
                    return if (own == own.lowercase() && keepCap) own.replaceFirstChar { it.uppercaseChar() } else own
                }
                if (lower == "i" || lower.startsWith("i'")) return "I" + lower.drop(1)
                if (keepCap && lower.isNotEmpty()) return lower.replaceFirstChar { it.uppercaseChar() }
                return lower
            }

            val seen = HashSet<String>()
            // After a space, never offer the word just typed again, or a look-alike of it
            // ("quiet " -> "quiet"/"quite").
            val prevTok = if (prefix.isEmpty()) ctxSentence.trim().split(Regex("\\s+")).lastOrNull().orEmpty()
                .lowercase().trim { !it.isLetter() && it != '\'' } else ""
            fun echoesPrev(w: String): Boolean {
                if (prevTok.isEmpty()) return false
                val lw = w.lowercase()
                return lw == prevTok || (lw.length == prevTok.length && lw.toCharArray().sorted() == prevTok.toCharArray().sorted())
            }
            val ownPicks = store.userWordPicks(prefix, prevWord, 3)
            // Round 10: what he usually writes after these words (his sentences, 3/2/1 words of context) goes first.
            val ctxPicks = store.contextNextWordsScored(ctxSentence)
                .filter { if (prefix.isEmpty()) it.strong else (it.word.lowercase().startsWith(prefix.lowercase()) && !it.word.equals(prefix, true)) }
                .take(2).map { it.word }
            val pooled = (ctxPicks + ownPicks + ctxWords + wordMatches + englishMatches + (if (prefix.isNotEmpty()) store.dictionaryCompletions(prefix, 6) else emptyList()) + fuzzyMatches + topWords)
                .map(::matchCase)
                .filter { !echoesPrev(it) }
            // Never empty: pad to 3+ words with a guess (starters, completions, closest matches).
            val guessed = store.guessWords(prefix, prevWord.orEmpty(), atSentenceStart, pooled.distinctBy { it.lowercase() }.take(3), 3).map(::matchCase)
            val fitWords = if (prefix.isEmpty()) pooled else pooled.filter { w ->
                val lw = w.lowercase(); val lp = prefix.lowercase()
                val fix = (store.typoCorrection(lp) ?: store.typoCorrection(lp, isPartial = true))?.lowercase()
                when {
                    fix != null && lw == fix -> true
                    lw == lp -> fix == null || fix == lp
                    typoPrefixMatches.isNotEmpty() && store.matchesTypedPrefix(lw, prefix) -> store.isPresentableWord(lw)
                    else -> lw.startsWith(lp) && store.isPresentableWord(lw)
                }
            }
            val topicPicks = if (isSecureField()) emptyList() else store.recentTopicWords(prefix, 1).map(::matchCase)
            val baseWords = (ctxPicks.map(::matchCase) + ownPicks.map(::matchCase) + guessed + fitWords)
            // v1.2: one word from what he typed recently goes second, after the top pick.
            val withTopic0 = if (topicPicks.isEmpty()) baseWords else baseWords.take(1) + topicPicks + baseWords.drop(1)
            val ing = store.ingPick(withTopic0.filter { prefix.isEmpty() || it.lowercase().startsWith(prefix.lowercase()) }, prefix, prevWord)
            val withTopic = if (ing == null) withTopic0 else withTopic0.take(2) + matchCase(ing) + withTopic0.drop(2)
            val uniqueWords = store.numberAgree(withTopic
                .filter { store.isShowablePill(it, prefix) }
                .filter { typoPrefixMatches.isEmpty() || store.matchesTypedPrefix(it, prefix) }
                .filter { seen.add(it.lowercase().replace('’', '\'')) }
                .take(12), ctxSentence, prefix)
                .ifEmpty { listOf("the", "a", "to") }
            // 1.5: nearby-key slips ("gjr" -> "the").
            val nbWords = if (typoPrefixMatches.isEmpty() && prefix.length >= 2 && (!store.isKnownWord(prefix) || prefix.length == 2)) store.neighborTypoMatches(prefix, prevWord, 1) else emptyList()
            val wordsForNb = store.withLiteralAndPossessives(store.refineWordRow(store.preferCommonPrefixOrder(uniqueWords, prefix), prefix, ctxSentence), prefix)
            val uniqueWordsNb = if (nbWords.isEmpty()) wordsForNb else run {
                val uniqueWords = pinContextPick(wordsForNb, prefix, activePinContext, atSentenceStart)
                val top = matchCase(nbWords[0]); val lpN = prefix.lowercase()
                // 1.5: only common words or his own count as real completions ("oswald" does not);
                // 2 letters that start common words ("bi" -> big, bill) get no correction.
                val hasExact = uniqueWords.any { it.lowercase().startsWith(lpN) && it.lowercase() != lpN && store.isStrongWord(it) }
                if (hasExact && prefix.length == 2) uniqueWords else {
                    val rest = uniqueWords.filter { !it.equals(top, true) }.toMutableList()
                    rest.add(if (hasExact) minOf(3, rest.size) else 0, top)
                    rest.toList()
                }
            }
            val recalled = if (isSecureField()) null else store.recalledSentence(sentence)
            currentRecalled = recalled

            val hasConversation = hasIncomingConversation || ownRecent.isNotEmpty()
            // Never suggest something already sent in this conversation.
            val alreadySent = ownRecent.map { it.lowercase().trim() }.toSet()
            val rawPhrases = phrases.filter { seen.add(it.lowercase()) && (ctxSentence + it).lowercase().trim() !in alreadySent && it.lowercase().trim() !in alreadySent }
            var uniquePhrases = store.relevantPhrases(
                rawPhrases,
                sentence = ctxSentence, hasTrailingSpace = hasTrailingSpace, prefix = prefix,
                previousWord = if (prefix.isEmpty()) prevTok else "", topWords = uniqueWords.take(6),
                hasConversation = hasConversation, contextText = fullContext
            )
            // Round 9: phrases built from the top word pills; his own sentences stay first.
            val extPhrases = store.extendWordsToPhrases(uniqueWords.take(3), prefix, uniquePhrases + listOfNotNull(recalled), 3, context = ctxSentence)
            if (uniquePhrases.isEmpty() && extPhrases.isEmpty()) {
                store.guessPhrase(rawPhrases, ctxSentence, hasTrailingSpace, prefix, if (prefix.isEmpty()) prevTok else "", uniqueWords.take(6))
                    ?.let { uniquePhrases = listOf(it) }
            }
            // Full-sentence recall comes first, verbatim.
            uniquePhrases = uniquePhrases.filter { store.isShowablePill(it, prefix) }
            run {
                val historyOwn = uniquePhrases.filter { store.ownSentenceExists(it) }
                // Round 10: no odd chains ("I live in a lot", "that you") among the non-own phrases.
                val rest = uniquePhrases.filter { p -> historyOwn.none { it.equals(p, true) } && !p.equals(recalled, true) }.mapNotNull { store.naturalPrefix(it) }
                val seenP = HashSet<String>()
                // 1.5 (parity with Swift/iOS): "send the app to " -> his recent topic phrase ("the internal test").
                val topicP = if (prefix.isEmpty() && hasTrailingSpace && !isSecureField()) listOfNotNull(store.recentTopicPhrase(prevTok)) else emptyList()
                val merged = (listOfNotNull(recalled) + topicP + historyOwn + extPhrases + rest).filter { seenP.add(it.lowercase()) }
                uniquePhrases = merged.filter { p -> merged.none { q -> q.length > p.length && q.lowercase().startsWith(p.lowercase() + " ") } }
            // Acceptance boost (capped, stable): previously accepted generated phrases rise.
            uniquePhrases = AcceptanceLearning.stableRank(uniquePhrases) { store.acceptanceBoost(ctxSentence, it) }
            }
            // v1.27 (parity with iOS v1.25): empty field with no incoming conversation never repeats a remembered
            // one-off history sentence; phrase row keeps only the version pill while the word row shows starters.
            if (ctxSentence.isBlank()) {
                uniquePhrases = if (hasIncomingConversation) {
                    uniquePhrases.take(2) + ("ⓘ TemkarKeys v" + BuildConfig.VERSION_NAME)
                } else {
                    listOf("ⓘ TemkarKeys v" + BuildConfig.VERSION_NAME)
                }
            }

            val aligned0 = if (searchApps) Pair(uniqueWordsNb, uniquePhrases) else store.alignPhrases(pinContextPick(uniqueWordsNb, prefix, activePinContext, atSentenceStart), uniquePhrases, prefix, if (prefix.isEmpty()) ctxSentence else ctxSentence.dropLast(prefix.length), listOfNotNull(recalled))
            // 1.7: after align (which keeps phrases that extend word pills), put reply-to-message phrases first.
            var aligned = aligned0
            var showingReplies = false
            if (!isSecureField()) {
                val incoming = ReplyComposer.latestIncomingMessage(
                    listOf(screenContext, afterCursor, pastedContext, notifContext).filter { it.isNotBlank() }.joinToString("\n"),
                    ownRecent = ownRecent, typed = ctxSentence)
                if (incoming != null) {
                    val replies = ReplyComposer.replySuggestions(store, incoming)
                    val replyNow = if (ctxSentence.isBlank()) replies
                        else if (prefix.isEmpty()) replies.mapNotNull { ReplyComposer.replyContinuation(it, ctxSentence) }
                        else emptyList()
                    if (replyNow.isNotEmpty()) {
                        showingReplies = true
                        val seen = HashSet<String>()
                        val ph = (replyNow + aligned.second.filter { !it.startsWith("ⓘ") }).filter { seen.add(it.lowercase()) }.take(3)
                        aligned = Pair(aligned.first, ph)
                    }
                }
            }
            // Literal + 's must survive alignPhrases.
            val finalWords = store.withLiteralAndPossessives(aligned.first, prefix)
            var moreWords = if (prefix.isNotEmpty()) store.moreCompletions(finalWords, prefix) else finalWords
            if (prefix.isNotEmpty()) moreWords = store.preferCommonPrefixOrder(moreWords, prefix)
            if (typoPrefixMatches.isNotEmpty()) moreWords = moreWords.filter { store.matchesTypedPrefix(it, prefix) }
            moreWords = store.numberAgree(moreWords, ctxSentence, prefix)
            // v1.23 (parity with Swift v1.16): drop near-duplicate phrase chips sharing the same opening words.
            val agreementContext = GrammarNumberAgreement.stripTrailingPrefix(ctxSentence, prefix)
            val agreementPhrases = aligned.second.filter {
                it.startsWith("ⓘ") || GrammarNumberAgreement.isValidPhrase(agreementContext, it, store::isKnownWord)
            }
            val dedupPhrases = store.dedupeNearDuplicatePhrases(agreementPhrases, 3)
            updateCandidateBar(moreWords, dedupPhrases.ifEmpty { agreementPhrases }, showingReplies)
            requestCloudReplies(sentence, fullContext, info?.packageName, moreWords)
        }
        debounceRunnable = runnable
        mainHandler.postDelayed(runnable, 90L)
    }

    private fun requestCloudReplies(sentence: String, context: String, app: String?, words: List<String>) {
        if (searchApps || isSecureField() || lastWordPrefix.isNotEmpty()) return
        val hasIncoming = context.split('\n').any { line ->
            val text = line.trim()
            text.isNotEmpty() && text != "notes writing body" && text != "chat message reply"
                && text != "search lookup query" && text != "website link url" && text != "email follow up details"
        }
        if (sentence.isBlank() && (!hasIncoming ||
            ReplyComposer.latestIncomingMessage(activePinContext, ConversationMemory.recent(app), sentence) == null)) return
        val prefs = getSharedPreferences("aikeyboard_prefs", Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(CloudReply.PREF_ENABLED, false)
        val consented = prefs.getBoolean(CloudReply.PREF_CONSENT, false)
        if (!enabled || !consented) return
        val endpoint = prefs.getString(CloudReply.PREF_ENDPOINT, CloudReply.DEFAULT_ENDPOINT).orEmpty()
        val model = prefs.getString(CloudReply.PREF_MODEL, CloudReply.DEFAULT_MODEL).orEmpty()
        val apiKey = try {
            CloudKeyStore.load(applicationContext).orEmpty()
        } catch (_: Exception) {
            android.util.Log.w("TemkarKeys", "Cloud AI key unavailable; re-enter it in settings.")
            return
        }
        if (!CloudReply.isConfigured(enabled, consented, endpoint, model, apiKey)) return

        val turns = context.takeLast(1800).lines().filterNot {
            it in setOf("notes writing body", "chat message reply", "search lookup query",
                "website link url", "email follow up details")
        }.map { false to it }
        val userPrompt = CloudReply.userPrompt(app, turns, sentence.takeLast(300))
        val expectedApp = app
        val expectedGeneration = cloudQueryGeneration
        val expectedContext = activePinContext
        cloudReplyClient.fetch(
            enabled, consented, endpoint, model, apiKey,
            CloudReply.systemPrompt(), userPrompt
        ) { replies ->
            mainHandler.post {
                if (replies.isEmpty() || isSecureField() || searchApps
                    || expectedGeneration != cloudQueryGeneration
                    || lastSentenceContext != sentence
                    || currentInputEditorInfo?.packageName != expectedApp
                    || expectedContext != currentCloudContext(expectedApp)) return@post
                val combined = store.dedupeNearDuplicatePhrases(
                    replies.filter { GrammarNumberAgreement.isValidPhrase("", it, store::isKnownWord) }, 3)
                if (combined.size == 3) updateCandidateBar(words, combined, replyMode = true)
            }
        }
    }

    private fun currentCloudContext(app: String?): String {
        val file = File(filesDir, "context.txt")
        val pasted = if (file.exists() && System.currentTimeMillis() - file.lastModified() < 600_000L)
            runCatching { file.readText() }.getOrNull().orEmpty() else ""
        val debug = (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val notifications = if (NotificationContext.enabled(this)) NotificationContext.forApp(app, includeShellTestPosts = debug) else ""
        val after = currentInputConnection?.getTextAfterCursor(240, 0)?.toString()?.trim().orEmpty()
        return listOf(ConversationMemory.recent(app).joinToString("\n") { "Me: $it" },
            notifications, ScreenContext.forApp(app), after, pasted).filter { it.isNotBlank() }.joinToString("\n")
    }

    private fun updateCandidateBar(words: List<String>, phrases: List<String>, replyMode: Boolean = false) {
        currentPhraseInput = phrases
        var words = if (isSecureField()) emptyList() else words
        var phrases = if (isSecureField()) emptyList() else phrases
        val typedPrefix = getCurrentWordPrefix()
        val textBefore = currentInputConnection?.getTextBeforeCursor(400, 0)?.toString().orEmpty()
        val completionContext = if (typedPrefix.isNotEmpty() && textBefore.endsWith(typedPrefix, ignoreCase = true)) {
            textBefore.dropLast(typedPrefix.length)
        } else {
            textBefore
        }
        phrases = store.dedupeNearDuplicatePhrases(phrases.mapNotNull { phrase ->
            if (phrase.startsWith("ⓘ") || !phrase.contains(' ')) phrase
            else store.completionPhrase(phrase, completionContext)
        }.filter { it.startsWith("ⓘ") || GrammarNumberAgreement.isValidPhrase(completionContext, it, store::isKnownWord) }, 3)
        if (typedPrefix.isNotEmpty() && !isSecureField()) words = store.withLiteralAndPossessives(words, typedPrefix)
        if (typedPrefix.isNotEmpty() && !searchApps && !isSecureField()) {
            val beforePrefix = if (lastSentenceContext.endsWith(typedPrefix, ignoreCase = true))
                lastSentenceContext.dropLast(typedPrefix.length).trimEnd() else lastSentenceContext.trimEnd()
            val atStart = beforePrefix.isEmpty() || beforePrefix.lastOrNull()?.let { it in ".!?" } == true
            words = pinContextPick(words, typedPrefix, activePinContext, atStart)
        }
        if (typedPrefix.isEmpty() && !isSecureField()) {
            val before = currentInputConnection?.getTextBeforeCursor(80, 0)?.toString().orEmpty()
            val sent = before.substringAfterLast('\n').split(Regex("(?<=[.!?])\\s+")).last()
            val conf = confirmationContinuations(sent)
            if (conf.isNotEmpty()) { val sc = HashSet<String>(); phrases = (conf + phrases).filter { sc.add(it.lowercase()) }.take(3) }
        }
        if (words.isEmpty() && phrases.isEmpty() && !isSecureField()) {
            // Never empty bar: show common sentence openers on a blank field.
            words = listOf("I", "The", "You", "It", "We", "Can")
        }
        val entries = if (!searchApps && !isSecureField()) {
            PhraseRow.entries(store.phraseRowSentences(lastSentenceContext, typedPrefix), if (replyMode) phrases else emptyList(), lastSentenceContext)
        } else emptyList()
        phrases = entries.map { it.full }
        if (allWordCandidates != words) expandedWordMore = false
        allWordCandidates = words
        val typedForCollapse = run {
            val before = currentInputConnection?.getTextBeforeCursor(64, 0)?.toString() ?: ""
            if (before.isEmpty() || before.endsWith(" ")) "" else before.split(" ").last()
        }
        val hasLit = typedForCollapse.isNotEmpty() && words.firstOrNull() == typedForCollapse
        val collapseN = if (words.getOrNull(3) == "How are you?") 5 else if (hasLit) 4 else 3
        val shown = if (!expandedWordMore && words.size > collapseN) words.take(collapseN) else words
        currentCandidates = shown
        currentPhrases = phrases
        currentPhraseEntries = entries
        currentPhraseRowIsReply = replyMode
        if ((applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            // Debug builds only: lets tests read the suggestion bar from logcat.
            // Contents are never logged, except while a tester has created the dummy-data flag file
            // files/test_suggest_log (adb run-as ... touch files/test_suggest_log); delete it to stop.
            if (File(filesDir, "test_suggest_log").exists()) {
                android.util.Log.d("TemkarKeys", "SUGGEST words=" + words.take(6) + " phrases=" + phrases.take(4) + (if (searchApps) " apps=1" else ""))
            } else {
                android.util.Log.d("TemkarKeys", "SUGGEST words=" + words.size + " phrases=" + phrases.size)
            }
        }
        val isDark = isDarkMode()

        val cScroll = candidateScrollView
        val cRow = candidateRow ?: return
        cRow.removeAllViews()
        cScroll?.scrollTo(0, 0)
        val typedNow = run {
            val before = currentInputConnection?.getTextBeforeCursor(64, 0)?.toString() ?: ""
            if (before.isEmpty() || before.endsWith(" ")) "" else before.split(" ").last()
        }
        for ((idx, word) in shown.withIndex()) {
            val isLit = typedNow.isNotEmpty() && word == typedNow
            val btn = TextView(this).apply {
                text = word
                contentDescription = if (isLit) "literal-typed" else "word-$idx"
                setTextColor(if (isDark) Color.WHITE else Color.parseColor("#111111"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                gravity = Gravity.CENTER
                maxLines = 1
                minWidth = dp(64)
                setPadding(dp(14), 0, dp(14), 0)
                background = GradientDrawable().apply {
                    setColor(when {
                        isLit -> Color.parseColor(if (isDark) "#2A5AA8" else "#B7D4FF")
                        isDark -> Color.parseColor("#3A3A3C")
                        else -> Color.WHITE
                    })
                    cornerRadius = dp(6).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.MATCH_PARENT
                ).apply {
                    if (idx < shown.lastIndex || words.size > collapseN) marginEnd = dp(6)
                }
                setOnClickListener { insertCandidate(word) }
            }
            cRow.addView(btn)
        }
        if (words.size > collapseN) {
            val chev = TextView(this).apply {
                text = if (expandedWordMore) "⌃" else "⌄"
                contentDescription = "word-chevron"
                setTextColor(if (isDark) Color.WHITE else Color.parseColor("#111111"))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                gravity = Gravity.CENTER
                minWidth = dp(40)
                setPadding(dp(10), 0, dp(10), 0)
                background = GradientDrawable().apply {
                    setColor(if (isDark) Color.parseColor("#3A3A3C") else Color.WHITE)
                    cornerRadius = dp(6).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.MATCH_PARENT)
                setOnClickListener {
                    expandedWordMore = !expandedWordMore
                    updateCandidateBar(allWordCandidates, currentPhraseInput, currentPhraseRowIsReply)
                }
            }
            cRow.addView(chev)
        }

        val pScroll = phraseScrollView ?: return
        val pRow = phraseRow ?: return
        pRow.removeAllViews()
        pScroll.scrollTo(0, 0)

        if (phrases.isEmpty()) {
            phraseBar?.visibility = View.GONE
            expandedPhraseList = false
        } else {
            phraseBar?.visibility = View.VISIBLE
            for (entry in entries) {
                val pill = TextView(this).apply {
                    text = entry.display
                    setTextColor(if (isDark) Color.WHITE else Color.parseColor("#111111"))
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 10.5f)
                    typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                    gravity = Gravity.CENTER
                    maxLines = 1
                    setPadding(dp(12), dp(4), dp(12), dp(4))
                    background = GradientDrawable().apply {
                        setColor(if (isDark) Color.parseColor("#2A4B7C") else Color.parseColor("#DCEBFF"))
                        cornerRadius = dp(8).toFloat()
                    }
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                        LinearLayout.LayoutParams.MATCH_PARENT
                    ).apply {
                        marginEnd = dp(6)
                    }
                    setOnClickListener { insertCandidate(entry.full, sentencePhrase = !entry.isReply) }
                }
                pRow.addView(pill)
            }
        }
        phraseListButton?.apply {
            text = if (expandedPhraseList) "⌃" else "⌄"
            contentDescription = if (expandedPhraseList) "Close phrase list" else "Expand phrase list"
        }
        phraseList?.visibility = if (expandedPhraseList) View.VISIBLE else View.GONE
        if (expandedPhraseList) {
            val allSentences = store.phraseRowSentences(lastSentenceContext, typedPrefix, limit = Int.MAX_VALUE)
            val listEntries = PhraseRow.expandedEntries(entries, allSentences, lastSentenceContext)
            phraseList?.apply {
                adapter = object : BaseAdapter() {
                    override fun getCount() = listEntries.size
                    override fun getItem(position: Int) = listEntries[position]
                    override fun getItemId(position: Int) = position.toLong()
                    override fun getView(position: Int, convertView: View?, parent: ViewGroup): View {
                        val item = (convertView as? TextView) ?: TextView(this@AIKeyboardService).apply {
                            setTextColor(if (isDark) Color.WHITE else Color.parseColor("#111111"))
                            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                            gravity = Gravity.CENTER_VERTICAL
                            minHeight = dp(44)
                            setPadding(dp(12), dp(4), dp(12), dp(4))
                        }
                        item.text = listEntries[position].display
                        return item
                    }
                }
                setOnItemClickListener { _, _, position, _ ->
                    val entry = listEntries[position]
                    expandedPhraseList = false
                    visibility = View.GONE
                    phraseListButton?.apply {
                        text = "⌄"
                        contentDescription = "Expand phrase list"
                    }
                    insertCandidate(entry.full, sentencePhrase = !entry.isReply)
                }
            }
        } else {
            phraseList?.adapter = null
        }
        rootLayout?.requestLayout()
    }

    private fun clearCandidates() {
        currentCandidates = emptyList()
        currentPhrases = emptyList()
        currentPhraseEntries = emptyList()
        currentPhraseInput = emptyList()
        expandedPhraseList = false
        candidateRow?.removeAllViews()
        phraseRow?.removeAllViews()
        phraseBar?.visibility = View.GONE
        phraseList?.adapter = null
        phraseList?.visibility = View.GONE
    }

    /** His own remembered sentence currently shown first (Tab may take it); null otherwise. */
    private var currentRecalled: String? = null

    private fun getCurrentWordPrefix(): String {
        val icp = currentInputConnection ?: return ""
        val before = textBeforeCursorForContext(icp, 64)
        if (before.isEmpty() || before.endsWith(" ")) return ""
        return before.split(" ").last()
    }

    private fun insertCandidate(selected: String, sentencePhrase: Boolean = false) {
        autoSpaceBefore = null
        if (selected.startsWith("ⓘ")) return  // info pill (build stamp): inserts nothing
        lastAutocorrection = null
        if (searchApps) {
            val icS = currentInputConnection ?: return
            icS.deleteSurroundingText(searchQuery.length, 0)
            icS.commitText(selected, 1)   // no trailing space in a search box
            AppSuggester.recordPick(this, selected)
            lastWordPrefix = ""
            schedulePredictions()
            return
        }
        val ic = currentInputConnection ?: return
        val before = ic.getTextBeforeCursor(400, 0)?.toString().orEmpty()
        if (selected.contains(" ") && (before.endsWith(selected) || before.endsWith("$selected "))) {
            return
        }

        val typedSentence = lastSentenceContext.trim()
        if (sentencePhrase) {
            val insertion = PhraseRow.insertion(selected, lastSentenceContext)
            if (insertion.alreadyPresent) return
            if (insertion.deleteBefore > 0) ic.deleteSurroundingText(insertion.deleteBefore, 0)
            if (insertion.leadingSpace) ic.commitText(" ", 1)
        } else if (selected.contains(" ") && typedSentence.split(Regex("\\s+")).size >= 2 &&
            selected.length > typedSentence.length && selected.lowercase().startsWith(typedSentence.lowercase())) {
            // Full-sentence recall: replace everything typed so far with the remembered sentence.
            val trailing = lastSentenceContext.length - lastSentenceContext.trimEnd().length
            ic.deleteSurroundingText(typedSentence.length + trailing, 0)
        } else if (lastWordPrefix.isNotEmpty()) {
            ic.deleteSurroundingText(lastWordPrefix.length, 0)
        }
        ic.commitText(sentenceCased(selected), 1)

        lastWordPrefix = ""

        val after = ic.getTextAfterCursor(1, 0)?.toString().orEmpty()
        val nextIsWhitespace = after.firstOrNull()?.isWhitespace() == true
        if (!selected.endsWith(" ") && !nextIsWhitespace) {
            ic.commitText(" ", 1)
            autoSpaceBefore = ic.getTextBeforeCursor(400, 0)?.toString()
        }

        if (isSecureField()) {
            // secure field: learn nothing
        } else if (selected.contains(" ")) {
            store.markGenerated(selected)
            store.recordAcceptance(lastSentenceContext, selected)  // not his typed words: never learned as his sentence
        } else {
            val words = lastSentenceContext.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
            val prev = words.getOrNull(words.size - 2).orEmpty()
            // 1.8: accepting the literal typed fragment does not learn it.
            val typedFrag = getCurrentWordPrefix()
            if (selected != typedFrag || store.isPresentableWord(selected)) {
                store.recordWord(selected, prev)
            }
        }
        updateAutoShift()
        schedulePredictions()
    }

    // v1.32: stale text after Send. Only used for suggestion context, never for deletions.
    private var pendingSendText: String? = null
    private var pendingSendAt = 0L
    private fun textBeforeCursorForContext(ic: InputConnection, n: Int): String {
        val raw = ic.getTextBeforeCursor(n, 0)?.toString()
            ?: ic.getExtractedText(ExtractedTextRequest(), 0)?.text?.toString()
            ?: ""
        val sent = pendingSendText ?: return raw
        if (android.os.SystemClock.uptimeMillis() - pendingSendAt > 3000L) { pendingSendText = null; return raw }
        if (raw.isEmpty()) { pendingSendText = null; return raw }
        if (raw == sent) return ""
        if (raw == sent) return ""
        if (raw.startsWith(sent) && raw.length > sent.length) {
            val rest = raw.substring(sent.length)
            if (rest.startsWith("\n")) { pendingSendText = null; return raw }
            return rest
        }
        // The 400-char window may be a suffix of the sent text when the sent text is longer than n.
        if (n < sent.length && sent.endsWith(raw)) return ""
        pendingSendText = null
        return raw
    }

    private fun readCurrentSentence(): String {
        val ic = currentInputConnection ?: return ""
        val raw = textBeforeCursorForContext(ic, 400)
        val lastBreak = raw.lastIndexOfAny(charArrayOf('.', '!', '?', '\n'))
        val curr = if (lastBreak >= 0) raw.substring(lastBreak + 1) else raw
        return curr.trimStart()
    }

    private var capsLock = false
    private var lastShiftTap = 0L

    /** Same rules as the stock keyboard: the field's own cap flags (sentences / words / characters) decide. */
    private fun shouldAutoCapitalize(): Boolean {
        if (isSecureField()) return false
        val ctx = currentInputConnection?.getTextBeforeCursor(64, 0)?.toString()
        return SentenceCapitalization.shouldCapitalize(ctx, fallbackContext = rollingBuffer, userSuppressed = suppressNextAutoCapital)

    }

    private fun updateAutoShift() {
        if (capsLock) { if (!isShifted) { isShifted = true; rebuildKeyRows() }; return }
        val next = shouldAutoCapitalize()
        if (next != isShifted) {
            isShifted = next
            rebuildKeyRows()
        }
    }

    /** A word or phrase inserted at a sentence start gets a capital, unless it keeps a learned casing ("iPhone", "eBay"). */
    private fun sentenceCased(text: String): String {
        if (!shouldAutoCapitalize() || text.isEmpty() || !text[0].isLowerCase()) return text
        val bare = text.substringBefore(' ').trim { !it.isLetterOrDigit() && it != '\'' }
        val own = store.casedDisplay(bare.lowercase())
        if (own != null && own.drop(1).any { it.isUpperCase() } && own[0].isLowerCase()) return text
        if (bare.drop(1).any { it.isUpperCase() }) return text
        return text[0].uppercase() + text.drop(1)
    }

    private fun commitCurrentWord(isReturn: Boolean) {
        if (isSecureField() || isSearchField()) { lastCommittedWord = null; return }
        run {
            // Round 10: a word he went back and corrected (same paragraph) is unlearned.
            val ic = currentInputConnection
            val before = ic?.getTextBeforeCursor(600, 0)?.toString().orEmpty()
            val after = ic?.getTextAfterCursor(600, 0)?.toString().orEmpty()
            store.observeFieldText(before.substringAfterLast('\n') + after.substringBefore('\n'))
        }
        val sentence = readCurrentSentence()
        val words = sentence.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        val lastWord = words.lastOrNull()
        if (lastWord != null) {
            val clean = lastWord.trim { !it.isLetterOrDigit() && it != '\'' && it != '-' }
            if (clean.length >= 2 && store.typoCorrection(clean) == null) {
                val prev = words.getOrNull(words.size - 2).orEmpty()
                store.recordWord(clean, prev)
                lastCommittedWord = clean
            } else {
                lastCommittedWord = null
            }
        }
        if (isReturn && isCleanSentence(sentence)) {
            store.recordSentence(sentence)
        }
    }

    private fun isValidWord(rawWord: String): Boolean {
        val clean = rawWord.trim { !it.isLetterOrDigit() && it != '\'' && it != '-' }
        return clean.length >= 2 && clean.all { it.isLetter() || it == '\'' || it == '-' }
    }

    private fun isCleanSentence(sentence: String): Boolean {
        val words = sentence.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        // Learn once: whole sentences are kept verbatim (digits, +, emails, addresses included).
        return words.size in 2..60 && sentence.trim().length <= 500
    }

    private fun makeUtilityButton(label: String, isDark: Boolean): TextView =
        TextView(this).apply {
            text = label
            setTextColor(if (isDark) Color.WHITE else Color.parseColor("#111111"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                setColor(if (isDark) Color.parseColor("#3A3A3C") else Color.parseColor("#F5F5F5"))
                cornerRadius = dp(6).toFloat()
            }
        }

    private fun isDarkMode(): Boolean =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), resources.displayMetrics).toInt()

    private fun rankWordsForSentence(candidates: List<String>, sentence: String, prefix: String): List<String> {
        if (candidates.size <= 1) return candidates
        val lowerPrefix = prefix.lowercase()
        val trimmed = sentence.trim()
        val beforePrefix = if (lowerPrefix.isNotEmpty() && trimmed.lowercase().endsWith(lowerPrefix)) {
            trimmed.dropLast(lowerPrefix.length).trim()
        } else trimmed
        val prevTokens = beforePrefix.split(Regex("\\s+"))
            .map { it.trim('.', ',', '!', '?', ':', ';', '"').lowercase() }
            .filter { it.isNotEmpty() }
        val prev1 = prevTokens.lastOrNull().orEmpty()
        val prev2 = if (prevTokens.size >= 2) prevTokens[prevTokens.size - 2] else ""
        val whSet = setOf("how", "where", "what", "who", "why", "when")

        val haveSet = setOf("have", "has", "had", "haven't", "hasn't", "hadn't", "i've", "you've", "we've", "they've")
        val beSet = setOf("am", "is", "are", "was", "were", "be", "been", "being", "i'm", "you're", "we're", "they're", "he's", "she's", "it's")
        val modalSet = setOf("to", "will", "would", "can", "could", "shall", "should", "may", "might", "must", "don't", "doesn't", "didn't", "won't", "can't")
        val irregular = setOf("been", "done", "gone", "seen", "taken", "given", "made", "known", "written", "spoken", "forgotten", "gotten", "bought", "brought", "caught", "taught", "thought", "found", "heard", "kept", "left", "lost", "met", "paid", "put", "read", "run", "said", "sent", "set", "shown")

        return candidates.mapIndexed { idx, word ->
            val w = word.lowercase()
            var score = maxOf(0, 30 - idx * 3)
            if (lowerPrefix.isNotEmpty() && w == lowerPrefix) score += 24
            if (haveSet.contains(prev1) && (w.endsWith("ed") || irregular.contains(w))) score += 35
            else if (beSet.contains(prev1) && !whSet.contains(prev2) && (w.endsWith("ing") || w.endsWith("ed") || irregular.contains(w))) score += 22
            else if (modalSet.contains(prev1) && (w.endsWith("ed") || w.endsWith("ing"))) score -= 18
            Triple(word, score, idx)
        }.sortedWith(compareByDescending<Triple<String, Int, Int>> { it.second }.thenBy { it.third })
            .map { it.first }
    }

}

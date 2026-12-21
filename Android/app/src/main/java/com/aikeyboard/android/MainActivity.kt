package com.aikeyboard.android

import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import android.text.InputType; import android.widget.Button; import android.widget.CheckBox
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.ScrollView
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.widget.addTextChangedListener
import java.io.File

class MainActivity : AppCompatActivity() {

    private lateinit var store: PersonalHistoryStore
    private lateinit var recentText: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        store = PersonalHistoryStore.getInstance(this)
        val prefs = getSharedPreferences("aikeyboard_prefs", Context.MODE_PRIVATE)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 64, 48, 64)
        }

        val title = TextView(this).apply {
            text = "TemkarKey"
            textSize = 26f
            setPadding(0, 0, 0, 24)
        }
        root.addView(title)
        root.addView(TextView(this).apply {
            text = "TemkarKey v" + BuildConfig.VERSION_NAME
            textSize = 14f
            contentDescription = "buildStamp"
            setPadding(0, 0, 0, 24)
        })

        // Setup buttons for emulator testing
        val settingsBtn = Button(this).apply {
            text = "1. Enable TemkarKey in Settings"
            setOnClickListener {
                startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
            }
        }
        val pickerBtn = Button(this).apply {
            text = "2. Switch to TemkarKey"
            setOnClickListener {
                val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showInputMethodPicker()
            }
        }
        val contextBtn = Button(this).apply {
            text = "3. Optional: read on-screen messages for better replies"
            setOnClickListener {
                // Opens Accessibility settings; the user turns on "TemkarKey conversation context".
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
        }
        root.addView(settingsBtn)
        root.addView(pickerBtn)
        root.addView(contextBtn)

        // Optional: incoming message notifications as reply context.
        val ctxPrefs = getSharedPreferences("aikeyboard_context", Context.MODE_PRIVATE)
        val notifInfo = TextView(this).apply {
            text = "4. Optional: use incoming message notifications for better replies. TemkarKey keeps the " +
                "last few messages (sender and text) from messaging apps in memory on this phone, only to " +
                "suggest replies in the same app. Nothing is saved or sent anywhere. Needs Notification access."
            setPadding(0, 24, 0, 8)
        }
        val notifSwitch = android.widget.Switch(this).apply {
            text = "Use message notifications as context"
            isChecked = ctxPrefs.getBoolean("use_notifications", true)
            setOnCheckedChangeListener { _, on ->
                ctxPrefs.edit().putBoolean("use_notifications", on).apply()
                if (!on) NotificationContext.clear()
            }
        }
        val notifBtn = Button(this).apply {
            text = "Grant Notification access"
            setOnClickListener { startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }
        }
        root.addView(notifInfo)
        root.addView(notifSwitch)
        root.addView(notifBtn); root.addView(TextView(this).apply { text = "Cloud AI replies (free, optional)"; textSize = 18f; setPadding(0, 32, 0, 8) }); root.addView(TextView(this).apply { text = "Off by default; on-device replies are the default and nothing leaves your phone. When enabled, your recent conversation context and draft are sent to the provider you choose below for reply suggestions. Free tiers may use submitted content to improve their products. Get a free key from Google AI Studio (Gemini), Groq, or OpenRouter and paste it below; no key is built into the app. Never used in password fields." }); val cloudCheck = CheckBox(this).apply { text = "Enable cloud AI replies"; isChecked = prefs.getBoolean(CloudReply.PREF_ENABLED, false) }; root.addView(cloudCheck); val cloudEndpoint = EditText(this).apply { hint = "Endpoint"; setText(prefs.getString(CloudReply.PREF_ENDPOINT, CloudReply.DEFAULT_ENDPOINT)) }; root.addView(cloudEndpoint); val cloudModel = EditText(this).apply { hint = "Model"; setText(prefs.getString(CloudReply.PREF_MODEL, CloudReply.DEFAULT_MODEL)) }; root.addView(cloudModel); root.addView(Button(this).apply { text = "Gemini free preset"; setOnClickListener { cloudEndpoint.setText("https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"); cloudModel.setText("gemini-3.5-flash-lite") } }); root.addView(Button(this).apply { text = "Groq free preset"; setOnClickListener { cloudEndpoint.setText("https://api.groq.com/openai/v1/chat/completions"); cloudModel.setText("openai/gpt-oss-120b") } }); root.addView(Button(this).apply { text = "OpenRouter free preset (pick a :free model)"; setOnClickListener { cloudEndpoint.setText("https://openrouter.ai/api/v1/chat/completions"); cloudModel.setText(""); cloudModel.hint = "Model (pick a :free model)" } }); val cloudKey = EditText(this).apply { hint = "API key"; inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD; setText(prefs.getString(CloudReply.PREF_API_KEY, "")) }; root.addView(cloudKey); val cloudSaved = TextView(this); val cloudSave = Button(this).apply { text = "Save cloud settings"; setOnClickListener { prefs.edit().putBoolean(CloudReply.PREF_ENABLED, cloudCheck.isChecked).putString(CloudReply.PREF_ENDPOINT, cloudEndpoint.text.toString().trim()).putString(CloudReply.PREF_MODEL, cloudModel.text.toString().trim()).putString(CloudReply.PREF_API_KEY, cloudKey.text.toString().trim()).apply(); cloudSaved.text = "Saved" } }; root.addView(cloudSave); root.addView(cloudSaved)

        // Keyboard size selector
        val sizeHeader = TextView(this).apply {
            text = "Keyboard Size"
            textSize = 18f
            setPadding(0, 32, 0, 8)
        }
        root.addView(sizeHeader)

        val sizeGroup = RadioGroup(this).apply {
            orientation = RadioGroup.HORIZONTAL
        }
        val rbStd = RadioButton(this).apply { text = "Standard"; tag = "standard" }
        val rbLarge = RadioButton(this).apply { text = "Large"; tag = "large" }
        val rbXL = RadioButton(this).apply { text = "Extra Large"; tag = "extraLarge" }
        sizeGroup.addView(rbStd)
        sizeGroup.addView(rbLarge)
        sizeGroup.addView(rbXL)

        when (prefs.getString("keyboardSize", "standard")) {
            "large" -> rbLarge.isChecked = true
            "extraLarge" -> rbXL.isChecked = true
            else -> rbStd.isChecked = true
        }
        sizeGroup.setOnCheckedChangeListener { group, checkedId ->
            val selected = group.findViewById<RadioButton>(checkedId)?.tag as? String ?: "standard"
            prefs.edit().putString("keyboardSize", selected).apply()
        }
        root.addView(sizeGroup)

        // Screen / Reply Context
        val ctxHeader = TextView(this).apply {
            text = "Screen / Reply Context"
            textSize = 18f
            setPadding(0, 32, 0, 8)
        }
        root.addView(ctxHeader)

        val ctxFile = File(filesDir, "context.txt")
        val ctxEdit = EditText(this).apply {
            hint = "Paste conversation or context notes..."
            minLines = 3
            setText(if (ctxFile.exists()) ctxFile.readText() else "")
            addTextChangedListener { editable ->
                ctxFile.writeText(editable?.toString().orEmpty())
            }
        }
        root.addView(ctxEdit)

        val ctxButtons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
        }
        val pasteBtn = Button(this).apply {
            text = "Paste Clipboard"
            setOnClickListener {
                val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                val clip = cm?.primaryClip?.getItemAt(0)?.coerceToText(this@MainActivity)?.toString().orEmpty()
                if (clip.isNotEmpty()) {
                    ctxEdit.setText(clip)
                    ctxFile.writeText(clip)
                }
            }
        }
        val clearBtn = Button(this).apply {
            text = "Clear"
            setOnClickListener {
                ctxEdit.setText("")
                ctxFile.writeText("")
            }
        }
        ctxButtons.addView(pasteBtn)
        ctxButtons.addView(clearBtn)
        root.addView(ctxButtons)

        // Live test input
        val testHeader = TextView(this).apply {
            text = "Test Keyboard Here"
            textSize = 18f
            setPadding(0, 32, 0, 8)
        }
        root.addView(testHeader)

        val testInput = EditText(this).apply {
            hint = "Tap here and type to test TemkarKey..."
            minLines = 3
            // Like a normal message box: capital letters at the start of each sentence.
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE or android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            contentDescription = "temkarkey-test-field"
        }
        root.addView(testInput)

        // Recent learned sentences
        val recentHeader = TextView(this).apply {
            text = "Recent Learned Sentences"
            textSize = 18f
            setPadding(0, 32, 0, 8)
        }
        root.addView(recentHeader)

        recentText = TextView(this)
        root.addView(recentText)

        setContentView(ScrollView(this).apply { addView(root) })
    }

    override fun onResume() {
        super.onResume()
        val snippets = store.recentStyleSnippets(limit = 8)
        recentText.text = if (snippets.isEmpty()) {
            "No sentences recorded yet."
        } else {
            snippets.joinToString("\n• ", prefix = "• ")
        }
    }
}

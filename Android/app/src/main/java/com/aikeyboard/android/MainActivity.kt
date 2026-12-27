package com.aikeyboard.android

import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Bundle
import android.net.Uri
import android.provider.Settings
import android.view.View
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
    private val cloudReplyClient = CloudReplyClient()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        store = PersonalHistoryStore.getInstance(this)
        val prefs = getSharedPreferences("aikeyboard_prefs", Context.MODE_PRIVATE)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 64, 48, 64)
        }
        var rootScroll: ScrollView? = null

        val title = TextView(this).apply {
            text = "TemkarKeys"
            textSize = 26f
            setPadding(0, 0, 0, 24)
        }
        root.addView(title)
        root.addView(TextView(this).apply {
            text = "TemkarKeys v" + BuildConfig.VERSION_NAME
            textSize = 14f
            contentDescription = "buildStamp"
            setPadding(0, 0, 0, 24)
        })

        // Setup buttons for emulator testing
        val settingsBtn = Button(this).apply {
            text = "1. Enable TemkarKeys in Settings"
            setOnClickListener {
                startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS))
            }
        }
        val pickerBtn = Button(this).apply {
            text = "2. Switch to TemkarKeys"
            setOnClickListener {
                val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
                imm?.showInputMethodPicker()
            }
        }
        val contextBtn = Button(this).apply {
            text = "3. Optional: read on-screen messages for better replies"
            setOnClickListener {
                // Opens Accessibility settings; the user turns on "TemkarKeys conversation context".
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
        }
        root.addView(settingsBtn)
        root.addView(pickerBtn)
        root.addView(contextBtn)

        // Optional: incoming message notifications as reply context.
        val ctxPrefs = getSharedPreferences("aikeyboard_context", Context.MODE_PRIVATE)
        val notifInfo = TextView(this).apply {
            text = "4. Optional: use incoming message notifications for better replies. TemkarKeys keeps the " +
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
        root.addView(notifBtn)
        addCloudSetup(root, prefs) { target ->
            target.post { rootScroll?.smoothScrollTo(0, target.top) }
        }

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
            hint = "Tap here and type to test TemkarKeys..."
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

        val scroll = ScrollView(this).apply { addView(root) }
        rootScroll = scroll
        setContentView(scroll)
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

    private fun addCloudSetup(root: LinearLayout, prefs: SharedPreferences, scrollToSetup: (View) -> Unit) {
        val header = TextView(this).apply {
            text = "Cloud AI replies (free, optional)"
            textSize = 18f
            setPadding(0, 32, 0, 8)
        }
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(24, 20, 24, 20)
        }
        val dismissed = prefs.getBoolean("cloud_onboarding_dismissed", false)
        if (!dismissed) {
            card.addView(TextView(this).apply {
                text = "Optional bring-your-own-key cloud replies. On-device prediction remains the default. You can skip setup and keep TemkarKeys offline."
            })
            card.addView(TextView(this).apply {
                text = "1. Get a free API key from your provider.\n2. Paste the key and test the connection below.\n3. Enable cloud replies, give consent, and save your settings."
            })
            card.addView(Button(this).apply {
                text = "Set up Cloud AI"
                setOnClickListener {
                    prefs.edit().putBoolean("cloud_onboarding_dismissed", true).apply()
                    card.visibility = View.GONE
                    scrollToSetup(header)
                }
            })
            card.addView(Button(this).apply {
                text = "Skip for now"
                setOnClickListener {
                    prefs.edit().putBoolean("cloud_onboarding_dismissed", true).apply()
                    card.visibility = View.GONE
                }
            })
        } else {
            card.visibility = View.GONE
        }
        root.addView(card)

        root.addView(header)
        root.addView(TextView(this).apply {
            text = "On-device replies are the default. When enabled with your explicit consent, recent conversation context and your draft are sent to the provider you choose. Free tiers may use submitted content to improve their products. Never used in password or secure fields. Your key is encrypted with Android Keystore. Re-enter keys saved by older versions to protect them."
        })
        val enabled = CheckBox(this).apply {
            text = "Enable cloud AI replies"
            isChecked = prefs.getBoolean(CloudReply.PREF_ENABLED, false)
        }
        root.addView(enabled)
        val consent = CheckBox(this).apply {
            text = "I consent to sending conversation context and drafts to this provider"
            isChecked = prefs.getBoolean(CloudReply.PREF_CONSENT, false)
        }
        root.addView(consent)
        val endpoint = EditText(this).apply {
            hint = "Endpoint"
            setText(prefs.getString(CloudReply.PREF_ENDPOINT, CloudReply.DEFAULT_ENDPOINT))
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        }
        root.addView(endpoint)
        val model = EditText(this).apply {
            hint = "Model"
            setText(prefs.getString(CloudReply.PREF_MODEL, CloudReply.DEFAULT_MODEL))
        }
        root.addView(model)
        root.addView(Button(this).apply {
            text = "Gemini free preset"
            setOnClickListener {
                endpoint.setText(CloudReply.DEFAULT_ENDPOINT)
                model.setText(CloudReply.DEFAULT_MODEL)
            }
        })
        root.addView(Button(this).apply {
            text = "Groq free preset"
            setOnClickListener {
                endpoint.setText("https://api.groq.com/openai/v1/chat/completions")
                model.setText("openai/gpt-oss-120b")
            }
        })
        root.addView(Button(this).apply {
            text = "OpenRouter free preset (choose a :free model)"
            setOnClickListener {
                endpoint.setText("https://openrouter.ai/api/v1/chat/completions")
                model.setText("")
            }
        })
        val key = EditText(this).apply {
            hint = "API key (saved key is protected; leave blank to keep it)"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO
        }
        root.addView(key)
        val status = TextView(this)
        fun updateStatus() {
            status.text = try {
                val savedKey = CloudKeyStore.load(this).orEmpty()
                if (CloudReply.isConfigured(
                        prefs.getBoolean(CloudReply.PREF_ENABLED, false),
                        prefs.getBoolean(CloudReply.PREF_CONSENT, false),
                        prefs.getString(CloudReply.PREF_ENDPOINT, CloudReply.DEFAULT_ENDPOINT).orEmpty(),
                        prefs.getString(CloudReply.PREF_MODEL, CloudReply.DEFAULT_MODEL).orEmpty(),
                        savedKey
                    )) "Cloud AI: on" else "Cloud AI: off"
            } catch (error: Exception) {
                "Could not read the protected key (${error.javaClass.simpleName}). Save it again."
            }
        }
        updateStatus()
        root.addView(status)

        root.addView(Button(this).apply {
            text = "Get free key"
            setOnClickListener {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://aistudio.google.com/apikey")))
            }
        })
        root.addView(Button(this).apply {
            text = "Paste key"
            setOnClickListener {
                val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                val pasted = clipboard?.primaryClip?.getItemAt(0)?.coerceToText(this@MainActivity)?.toString()
                if (!pasted.isNullOrEmpty()) key.setText(pasted)
                else status.text = "Clipboard has no text to paste."
            }
        })
        root.addView(Button(this).apply {
            text = "Test connection"
            setOnClickListener {
                val enteredKey = key.text.toString().trim()
                val storedKey = if (enteredKey.isEmpty()) {
                    try {
                        CloudKeyStore.load(this@MainActivity).orEmpty()
                    } catch (error: Exception) {
                        status.text = "Could not read the protected key (${error.javaClass.simpleName}). Save it again."
                        return@setOnClickListener
                    }
                } else enteredKey
                cloudReplyClient.testConnection(
                    enabled.isChecked, consent.isChecked,
                    endpoint.text.toString().trim(), model.text.toString().trim(), storedKey
                ) { message -> runOnUiThread { status.text = message } }
            }
        })
        root.addView(Button(this).apply {
            text = "Save cloud settings"
            setOnClickListener {
                try {
                    val enteredKey = key.text.toString().trim()
                    if (enteredKey.isNotEmpty()) CloudKeyStore.save(this@MainActivity, enteredKey)
                    val editor = prefs.edit()
                        .putBoolean(CloudReply.PREF_ENABLED, enabled.isChecked)
                        .putBoolean(CloudReply.PREF_CONSENT, consent.isChecked)
                        .putString(CloudReply.PREF_ENDPOINT, endpoint.text.toString().trim())
                        .putString(CloudReply.PREF_MODEL, model.text.toString().trim())
                        .putBoolean("cloud_onboarding_dismissed", true)
                    if (enteredKey.isNotEmpty()) editor.remove(CloudReply.PREF_API_KEY)
                    editor.apply()
                    key.setText("")
                    card.visibility = View.GONE
                    updateStatus()
                } catch (error: Exception) {
                    status.text = "Could not save the protected key (${error.javaClass.simpleName}); cloud AI remains off."
                    prefs.edit().putBoolean(CloudReply.PREF_ENABLED, false).apply()
                }
            }
        })
        header.setOnClickListener { scrollToSetup(header) }
    }
}

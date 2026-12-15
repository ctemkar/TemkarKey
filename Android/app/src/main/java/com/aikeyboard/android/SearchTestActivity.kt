package com.aikeyboard.android

import android.os.Bundle
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import androidx.appcompat.app.AppCompatActivity

/** A plain search box (IME action Search), used to test app suggestions on the emulator. */
class SearchTestActivity : AppCompatActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(48, 200, 48, 64) }
        root.addView(EditText(this).apply {
            hint = "Search apps"
            contentDescription = "searchField"
            setSingleLine()
            imeOptions = EditorInfo.IME_ACTION_SEARCH
        })
        setContentView(root)
    }
}

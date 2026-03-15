package com.lockin.app.overlay

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.TextView
import com.lockin.app.MainActivity
import com.lockin.app.R

class LockOverlayActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_lock_overlay)

        val packageName = intent.getStringExtra("locked_package") ?: "Unknown App"

        findViewById<TextView>(R.id.lockMessage).text =
            "$packageName is locked. Answer study questions to continue."

        findViewById<Button>(R.id.openQuizButton).setOnClickListener {
            val intent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("open_quiz", true)
                putExtra("locked_package", packageName)
            }
            startActivity(intent)
            finish()
        }

        findViewById<Button>(R.id.backButton).setOnClickListener {
            finish()
        }
    }
}

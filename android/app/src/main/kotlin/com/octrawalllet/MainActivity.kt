package com.octrawalllet

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity

// FragmentActivity is required by local_auth for the biometric prompt.
class MainActivity: FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep wallet content out of screenshots, screen recordings and the
        // recent-apps preview.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }
}

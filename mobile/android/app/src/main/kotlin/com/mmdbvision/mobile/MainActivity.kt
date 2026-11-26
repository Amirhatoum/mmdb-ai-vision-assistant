package com.mmdbvision.mobile

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // SOS opens the dialer or SMS composer only; the user presses Call or
        // Send. The app has no CALL_PHONE or SEND_SMS permission.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.mmdbvision.mobile/emergency",
        ).setMethodCallHandler { call, result ->
            val number = call.argument<String>("number")
            if (number == null || !Regex("^[+]?[0-9]{3,15}$").matches(number)) {
                result.error("invalid_number", "Invalid phone number.", null)
                return@setMethodCallHandler
            }
            val intent = when (call.method) {
                "dial" -> Intent(Intent.ACTION_DIAL, Uri.parse("tel:" + Uri.encode(number)))
                "composeSms" -> Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:" + Uri.encode(number)))
                    .putExtra("sms_body", call.argument<String>("message") ?: "")
                else -> null
            }
            if (intent == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                result.success(true)
            } catch (_: Exception) {
                result.success(false)
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.mmdbvision.mobile/development_config",
        ).setMethodCallHandler { call, result ->
            if (call.method != "readDevelopmentConfig") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val isDebuggable =
                (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
            if (!isDebuggable) {
                result.error(
                    "not_debug",
                    "Development configuration is disabled in release builds.",
                    null,
                )
                return@setMethodCallHandler
            }

            val configuration = File(filesDir, "mmdb_development_config.json")
            if (!configuration.isFile || configuration.length() !in 1..16384) {
                result.error(
                    "not_provisioned",
                    "Run tools/start_mmdb_dev.ps1 to provision this debug session.",
                    null,
                )
                return@setMethodCallHandler
            }

            try {
                result.success(configuration.readText(Charsets.UTF_8))
            } catch (_: Exception) {
                result.error(
                    "read_failed",
                    "Development configuration could not be read.",
                    null,
                )
            }
        }
    }
}

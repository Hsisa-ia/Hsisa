package com.hsisa.hsisa

import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "hsisa/home"
    private var flashOn = false
    private var lockedPackages = mutableSetOf<String>()
    private var allowedOnce = mutableSetOf<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val prefs = getSharedPreferences("hsisa_prefs", Context.MODE_PRIVATE)
        lockedPackages = prefs.getStringSet("locked", mutableSetOf())?.toMutableSet() ?: mutableSetOf()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeLock" -> {
                    val pkg = prefs.getString("lock_request", null)
                    if (pkg != null) {
                        prefs.edit().remove("lock_request").apply()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                "requestHome" -> {
                    try {
                        val intent = Intent(Settings.ACTION_HOME_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "openHomeSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_HOME_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "openAccessibility" -> {
                    try {
                        val intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "allowOnce" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    allowedOnce.add(pkg)
                    result.success(true)
                }
                "launch" -> {
                    val pkg = call.argument<String>("package") ?: ""
                    try {
                        val intent = packageManager.getLaunchIntentForPackage(pkg)
                        if (intent != null) {
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "getLocked" -> {
                    result.success(lockedPackages.toList())
                }
                "setLocked" -> {
                    val list = call.argument<List<String>>("packages") ?: emptyList()
                    lockedPackages = list.toMutableSet()
                    prefs.edit().putStringSet("locked", lockedPackages).apply()
                    result.success(true)
                }
                "flash" -> {
                    try {
                        val cm = getSystemService(Context.CAMERA_SERVICE) as CameraManager
                        val camId = cm.cameraIdList[0]
                        flashOn = !flashOn
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            cm.setTorchMode(camId, flashOn)
                        }
                        result.success(flashOn)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "sakat" -> {
                    try {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        val isSilent = am.ringerMode != AudioManager.RINGER_MODE_NORMAL
                        if (isSilent) {
                            am.ringerMode = AudioManager.RINGER_MODE_NORMAL
                        } else {
                            am.ringerMode = AudioManager.RINGER_MODE_SILENT
                        }
                        result.success(!isSilent)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "noteAdd" -> {
                    val note = call.argument<String>("note") ?: ""
                    try {
                        val f = File(filesDir, "hsisa_notes.txt")
                        val old = if (f.exists()) f.readText() else ""
                        f.writeText(old + "\n" + note)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "notesGet" -> {
                    try {
                        val f = File(filesDir, "hsisa_notes.txt")
                        if (f.exists()) {
                            result.success(f.readText())
                        } else {
                            result.success("")
                        }
                    } catch (e: Exception) {
                        result.success("")
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }
}

package com.gotnull.socialmesh

import android.content.Intent
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import androidx.activity.enableEdgeToEdge
import dev.bessems.usbserial.vendored.driver.UsbSerialProber
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val SETTINGS_CHANNEL = "com.socialmesh/settings"

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Register age signal plugin (scaffold — returns unknown until SDK wired)
        flutterEngine.plugins.add(AgeSignalPlugin())
        
        // Register settings method channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SETTINGS_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getUsbSerialDeviceIds" -> {
                    val manager = getSystemService(UsbManager::class.java)
                    val drivers = UsbSerialProber.getDefaultProber().findAllDrivers(manager)
                    result.success(drivers.map { it.device.deviceId })
                }
                "openBluetoothSettings" -> {
                    try {
                        val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("UNAVAILABLE", "Could not open Bluetooth settings", e.message)
                    }
                }
                "openBatterySettings" -> {
                    try {
                        // Try the battery optimization whitelist first
                        val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        try {
                            // Fallback: app-specific battery usage screen
                            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.parse("package:${packageName}")
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e2: Exception) {
                            result.error("UNAVAILABLE", "Could not open battery settings", e2.message)
                        }
                    }
                }
                "getRemovableStorageDirs" -> {
                    try {
                        // App-specific dirs on mounted, genuinely removable volumes
                        // (portable SD cards). Adoptable storage is merged into the
                        // emulated volume and is intentionally excluded.
                        val dirs = getExternalFilesDirs(null)
                            .filterNotNull()
                            .filter {
                                Environment.getExternalStorageState(it) == Environment.MEDIA_MOUNTED &&
                                    Environment.isExternalStorageRemovable(it)
                            }
                            .map { it.absolutePath }
                        result.success(dirs)
                    } catch (e: Exception) {
                        result.error("UNAVAILABLE", "Could not enumerate removable storage", e.message)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}

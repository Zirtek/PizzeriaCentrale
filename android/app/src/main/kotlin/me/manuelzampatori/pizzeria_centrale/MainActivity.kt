package me.manuelzampatori.pizzeria_centrale

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val channelName = "me.manuelzampatori.pizzeria_centrale/bluetooth_printer"
    private val sppUuid: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPairedDevices" -> {
                        try {
                            val adapter = getBluetoothAdapter()
                            if (adapter == null) {
                                result.error("NO_BT", "Bluetooth non disponibile su questo dispositivo.", null)
                                return@setMethodCallHandler
                            }
                            if (!adapter.isEnabled) {
                                result.error("BT_OFF", "Il Bluetooth e' spento. Attivalo nelle impostazioni.", null)
                                return@setMethodCallHandler
                            }

                            val devices = adapter.bondedDevices?.map { device ->
                                mapOf(
                                    "name" to (device.name ?: "Stampante Bluetooth"),
                                    "macAddress" to (device.address ?: "")
                                )
                            }?.filter { (it["macAddress"] as String).isNotEmpty() } ?: emptyList()

                            result.success(devices)
                        } catch (e: SecurityException) {
                            result.error("PERMISSION", "Permesso Bluetooth negato dal sistema.", null)
                        } catch (e: Exception) {
                            result.error("BT_ERROR", e.message ?: "Errore lettura dispositivi Bluetooth", null)
                        }
                    }

                    "printBytes" -> {
                        val macAddress = call.argument<String>("macAddress")
                        val bytes = call.argument<ByteArray>("bytes")

                        if (macAddress.isNullOrBlank() || bytes == null) {
                            result.error("INVALID_ARGS", "Indirizzo stampante o dati mancanti.", null)
                            return@setMethodCallHandler
                        }

                        Thread {
                            val mainHandler = Handler(Looper.getMainLooper())
                            var socket: BluetoothSocket? = null
                            try {
                                val adapter = getBluetoothAdapter()
                                    ?: throw IllegalStateException("Bluetooth non disponibile.")
                                if (!adapter.isEnabled) {
                                    throw IllegalStateException("Il Bluetooth e' spento. Attivalo per stampare.")
                                }

                                try {
                                    adapter.cancelDiscovery()
                                } catch (_: Exception) {
                                }

                                val device = adapter.getRemoteDevice(macAddress.trim())
                                socket = try {
                                    val standardSocket = device.createRfcommSocketToServiceRecord(sppUuid)
                                    standardSocket.connect()
                                    standardSocket
                                } catch (_: Exception) {
                                    // Fallback compatibilita' per stampanti termiche su Android 5.1
                                    val fallbackSocket = device.javaClass
                                        .getMethod("createRfcommSocket", Int::class.javaPrimitiveType)
                                        .invoke(device, 1) as BluetoothSocket
                                    fallbackSocket.connect()
                                    fallbackSocket
                                }

                                val out = socket.outputStream
                                out.write(bytes)
                                out.flush()
                                Thread.sleep(300)

                                mainHandler.post { result.success(true) }
                            } catch (e: SecurityException) {
                                mainHandler.post {
                                    result.error("PERMISSION", "Permesso Bluetooth negato.", null)
                                }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "PRINT_FAILED",
                                        "Connessione stampante fallita. Controlla che sia accesa e associata.",
                                        null
                                    )
                                }
                            } finally {
                                try {
                                    socket?.close()
                                } catch (_: Exception) {
                                }
                            }
                        }.start()
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun getBluetoothAdapter(): BluetoothAdapter? {
        val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return manager?.adapter ?: BluetoothAdapter.getDefaultAdapter()
    }
}
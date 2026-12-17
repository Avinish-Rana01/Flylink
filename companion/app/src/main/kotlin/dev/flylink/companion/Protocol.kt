package dev.flylink.companion

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import org.json.JSONObject
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetSocketAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder

data class DiscoveredPc(val host: String, val ip: String, val port: Int, val seenAt: Long) {
    val endpoint: String get() = "$ip:$port"
}

data class StudioState(
    val connected: Boolean = false,
    val pcName: String = "",
    val status: String = "Disconnected",
    val streaming: Boolean = false,
    val live: Boolean = false,
    val recording: Boolean = false,
    val timer: String = "00:00:00",
    val replayMb: Int = 0,
    val filterIndex: Int = 0,
    val level: Int = -1,
    val tempC: Double = Double.NaN,
    val charging: Boolean = false,
    val thermalStatus: Int = -1,
    val lastMessage: String = ""
)

object Protocol {
    const val DISCOVERY_PORT = 27191
    const val DEFAULT_TCP_PORT = 27190

    fun writeSessionHeader(out: OutputStream, width: Int, height: Int) {
        val buf = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
        buf.putInt(0x80000000.toInt())
        buf.putInt(width)
        buf.putInt(height)
        out.write(buf.array())
    }

    fun writePacket(out: OutputStream, flags: Int, ptsUs: Long, data: ByteArray, length: Int = data.size) {
        val header = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
        val maskedPts = ptsUs and 0x1FFFFFFFFFFFFFFFL
        val ptsAndFlags = (flags.toLong() shl 56) or maskedPts
        header.putLong(ptsAndFlags)
        header.putInt(length)
        out.write(header.array())
        out.write(data, 0, length)
    }

    fun readHealth(context: Context): JSONObject {
        val bat = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = bat?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = bat?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val pct = if (level >= 0 && scale > 0) (level * 100) / scale else -1
        val rawTemp = bat?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE) ?: Int.MIN_VALUE
        val tempC = if (rawTemp != Int.MIN_VALUE) rawTemp / 10.0 else Double.NaN
        val status = bat?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
        val pm = context.getSystemService(PowerManager::class.java)
        val thermal = pm?.currentThermalStatus ?: -1
        val headroom = if (Build.VERSION.SDK_INT >= 30 && pm != null) {
            runCatching { pm.getThermalHeadroom(10).toDouble() }.getOrDefault(Double.NaN)
        } else Double.NaN

        return JSONObject().apply {
            put("type", "health")
            if (pct >= 0) put("level", pct)
            if (!tempC.isNaN()) put("temp", tempC)
            put("charging", charging)
            if (thermal >= 0) put("thermal", thermal)
            if (!headroom.isNaN()) put("headroom", headroom)
        }
    }

    fun startDiscovery(onFound: (DiscoveredPc) -> Unit): Thread {
        return Thread {
            var sock: DatagramSocket? = null
            try {
                sock = DatagramSocket(null).apply {
                    reuseAddress = true
                    soTimeout = 1000
                    bind(InetSocketAddress(DISCOVERY_PORT))
                }
                val buf = ByteArray(1024)
                while (!Thread.currentThread().isInterrupted) {
                    try {
                        val pkt = DatagramPacket(buf, buf.size)
                        sock.receive(pkt)
                        val text = String(pkt.data, 0, pkt.length, Charsets.UTF_8)
                        val json = JSONObject(text)
                        if (json.optString("app") == "flylink-studio") {
                            val ip = json.optString("ip").ifBlank { pkt.address.hostAddress ?: "" }
                            val port = json.optInt("port", DEFAULT_TCP_PORT)
                            val host = json.optString("host", ip)
                            if (ip.isNotBlank() && port in 1..65535) {
                                onFound(DiscoveredPc(host, ip, port, System.currentTimeMillis()))
                            }
                        }
                    } catch (_: Exception) {
                        // timeout or malformed packet; continue listening
                    }
                }
            } catch (_: Exception) {
            } finally {
                runCatching { sock?.close() }
            }
        }.apply {
            isDaemon = true
            start()
        }
    }
}

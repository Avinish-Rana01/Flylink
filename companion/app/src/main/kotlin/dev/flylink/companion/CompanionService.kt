package dev.flylink.companion

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import android.view.Surface
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min

class CompanionService : Service() {
    companion object {
        const val ACTION_CONNECT = "dev.flylink.companion.CONNECT"
        const val ACTION_DISCONNECT = "dev.flylink.companion.DISCONNECT"
        const val ACTION_START_STREAM = "dev.flylink.companion.START_STREAM"
        const val ACTION_STOP_STREAM = "dev.flylink.companion.STOP_STREAM"
        const val ACTION_REMOTE = "dev.flylink.companion.REMOTE"

        private const val CHANNEL_ID = "flylink_studio_companion"
        private const val NOTIF_ID = 201

        @Volatile
        var state = StudioState()
            private set

        private val listeners = CopyOnWriteArrayList<(StudioState) -> Unit>()
        @Volatile
        private var instance: CompanionService? = null

        fun addListener(fn: (StudioState) -> Unit) {
            listeners.add(fn)
            fn(state)
        }

        fun removeListener(fn: (StudioState) -> Unit) {
            listeners.remove(fn)
        }

        fun sendRemoteAction(cmd: String, value: Int = 0) {
            instance?.enqueueControl(JSONObject().apply {
                put("type", "action")
                put("cmd", cmd)
                put("value", value)
            })
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val running = AtomicBoolean(false)
    private val streaming = AtomicBoolean(false)

    private var pcHost = ""
    private var pcPort = Protocol.DEFAULT_TCP_PORT
    private var pairToken = ""
    private var deviceId = ""

    private var controlSocket: Socket? = null
    private var controlOut: OutputStream? = null
    private val controlWriteLock = Any()
    private var controlThread: Thread? = null

    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null

    private var projection: MediaProjection? = null
    private var videoSocket: Socket? = null
    private var audioSocket: Socket? = null
    private var videoCodec: MediaCodec? = null
    private var audioRecord: AudioRecord? = null
    private var inputSurface: Surface? = null
    private var virtualDisplay: VirtualDisplay? = null
    private val streamThreads = mutableListOf<Thread>()
    private var activeMaxSize = 1280
    private var activeFps = 60
    private var activeBitrate = 8_000_000
    private var activeVideo = true
    private var activeAudio = true

    override fun onBind(intent: Intent?) = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        deviceId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
            ?.take(12)?.ifBlank { "android" } ?: "android"
        ensureChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_CONNECT -> {
                pcHost = intent.getStringExtra("host").orEmpty().trim()
                pcPort = intent.getIntExtra("port", Protocol.DEFAULT_TCP_PORT)
                pairToken = intent.getStringExtra("token").orEmpty().trim()
                if (pcHost.isBlank() || pairToken.length != 6) {
                    updateState { it.copy(status = "Enter PC IP and 6-digit code") }
                    return START_NOT_STICKY
                }
                startForegroundWithType(false)
                acquireLocks()
                startControlLoop()
            }
            ACTION_DISCONNECT -> {
                stopStream("Disconnected")
                stopControlLoop()
                releaseLocks()
                stopSelf()
            }
            ACTION_START_STREAM -> {
                val grant = if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra("grant", Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra("grant")
                }
                val video = intent.getBooleanExtra("video", true)
                val audio = intent.getBooleanExtra("audio", true)
                val maxSize = intent.getIntExtra("maxSize", 1280)
                val fps = intent.getIntExtra("fps", 60)
                val bitrate = intent.getIntExtra("bitrate", 8_000_000)
                if (grant == null) {
                    updateState { it.copy(lastMessage = "Capture permission canceled.") }
                    return START_NOT_STICKY
                }
                startForegroundWithType(true)
                startStream(grant, video, audio, maxSize, fps, bitrate)
            }
            ACTION_STOP_STREAM -> {
                stopStream("Stopped")
                if (running.get()) {
                    startForegroundWithType(false)
                } else {
                    stopSelf()
                }
            }
            ACTION_REMOTE -> {
                val cmd = intent.getStringExtra("cmd").orEmpty()
                val value = intent.getIntExtra("value", 0)
                if (cmd.isNotBlank()) sendRemoteAction(cmd, value)
            }
        }
        return START_NOT_STICKY
    }

    private fun ensureChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, "Flylink Studio Companion", NotificationManager.IMPORTANCE_LOW)
        )
    }

    private fun buildNotification(isStreaming: Boolean): Notification {
        val openIntent = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE
        )
        val recordIntent = PendingIntent.getService(
            this, 1,
            Intent(this, CompanionService::class.java).setAction(ACTION_REMOTE).putExtra("cmd", "record"),
            PendingIntent.FLAG_IMMUTABLE
        )
        val clipIntent = PendingIntent.getService(
            this, 2,
            Intent(this, CompanionService::class.java).setAction(ACTION_REMOTE).putExtra("cmd", "replay"),
            PendingIntent.FLAG_IMMUTABLE
        )
        val stopIntent = PendingIntent.getService(
            this, 3,
            Intent(this, CompanionService::class.java).setAction(
                if (isStreaming) ACTION_STOP_STREAM else ACTION_DISCONNECT
            ),
            PendingIntent.FLAG_IMMUTABLE
        )
        val title = if (isStreaming) "Flylink Companion · Live Wi-Fi capture"
        else if (state.connected) "Flylink Companion · Connected to ${state.pcName}"
        else "Flylink Companion · Connecting"

        val text = if (state.recording) "Recording ${state.timer} · Tap actions below"
        else "Deck & health link active"

        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.flylink)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Record", recordIntent).build())
            .addAction(Notification.Action.Builder(null, "Save Clip", clipIntent).build())
            .addAction(Notification.Action.Builder(null, if (isStreaming) "Stop Stream" else "Disconnect", stopIntent).build())
            .build()
    }

    private fun startForegroundWithType(mediaProjection: Boolean) {
        val notif = buildNotification(mediaProjection)
        val type = if (mediaProjection) {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION or ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        } else {
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        }
        startForeground(NOTIF_ID, notif, type)
    }

    private fun refreshNotification() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIF_ID, buildNotification(streaming.get()))
    }

    @SuppressLint("WakelockTimeout")
    private fun acquireLocks() {
        try {
            val wm = applicationContext.getSystemService(WifiManager::class.java)
            val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            else @Suppress("DEPRECATION") WifiManager.WIFI_MODE_FULL_HIGH_PERF
            wifiLock = wm?.createWifiLock(mode, "flylink:wifi")?.apply {
                setReferenceCounted(false)
                acquire()
            }
            val pm = getSystemService(PowerManager::class.java)
            wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "flylink:keepalive")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseLocks() {
        runCatching { wifiLock?.takeIf { it.isHeld }?.release() }
        runCatching { wakeLock?.takeIf { it.isHeld }?.release() }
        wifiLock = null
        wakeLock = null
    }

    private fun updateState(transform: (StudioState) -> StudioState) {
        val next = transform(state)
        state = next
        main.post {
            for (fn in listeners) fn(next)
        }
    }

    private fun enqueueControl(json: JSONObject) {
        Thread {
            synchronized(controlWriteLock) {
                try {
                    val out = controlOut ?: return@synchronized
                    out.write((json.toString() + "\n").toByteArray(Charsets.UTF_8))
                    out.flush()
                } catch (_: Exception) {
                }
            }
        }.start()
    }

    private fun startControlLoop() {
        stopControlLoop()
        running.set(true)
        controlThread = Thread {
            while (running.get()) {
                var sock: Socket? = null
                var healthThread: Thread? = null
                try {
                    updateState { it.copy(connected = false, status = "Connecting to $pcHost:$pcPort…") }
                    sock = Socket()
                    sock.tcpNoDelay = true
                    sock.keepAlive = true
                    sock.connect(InetSocketAddress(pcHost, pcPort), 5000)
                    sock.soTimeout = 10000
                    val out = sock.getOutputStream()
                    val reader = BufferedReader(InputStreamReader(sock.getInputStream(), Charsets.UTF_8))

                    val hello = JSONObject().apply {
                        put("role", "control")
                        put("token", pairToken)
                        put("model", Build.MODEL ?: "Android")
                        put("sdk", Build.VERSION.SDK_INT)
                        put("build", Build.FINGERPRINT ?: "")
                        put("serial", "companion:$deviceId")
                    }
                    out.write((hello.toString() + "\n").toByteArray(Charsets.UTF_8))
                    out.flush()

                    val replyLine = reader.readLine() ?: throw Exception("Connection closed")
                    val reply = JSONObject(replyLine)
                    if (reply.optString("type") != "ok") {
                        val err = reply.optString("error", "Invalid pairing code")
                        updateState { it.copy(connected = false, status = err, lastMessage = err) }
                        running.set(false)
                        break
                    }

                    val pcName = reply.optString("pc", pcHost)
                    synchronized(controlWriteLock) {
                        controlSocket = sock
                        controlOut = out
                    }
                    updateState { it.copy(connected = true, pcName = pcName, status = "Connected · $pcName") }
                    refreshNotification()

                    healthThread = Thread {
                        while (running.get() && !Thread.currentThread().isInterrupted && controlSocket === sock) {
                            try {
                                val h = Protocol.readHealth(this@CompanionService)
                                updateState {
                                    it.copy(
                                        level = h.optInt("level", it.level),
                                        tempC = h.optDouble("temp", it.tempC),
                                        charging = h.optBoolean("charging", it.charging),
                                        thermalStatus = h.optInt("thermal", it.thermalStatus)
                                    )
                                }
                                synchronized(controlWriteLock) {
                                    out.write((h.toString() + "\n").toByteArray(Charsets.UTF_8))
                                    out.flush()
                                }
                            } catch (_: Exception) {
                                break
                            }
                            try { Thread.sleep(2000) } catch (_: InterruptedException) { break }
                        }
                    }.apply {
                        isDaemon = true
                        start()
                    }

                    while (running.get()) {
                        val line = try {
                            reader.readLine()
                        } catch (_: java.net.SocketTimeoutException) {
                            synchronized(controlWriteLock) {
                                out.write("{\"type\":\"ping\"}\n".toByteArray(Charsets.UTF_8))
                                out.flush()
                            }
                            continue
                        } ?: break

                        val msg = JSONObject(line)
                        when (msg.optString("type")) {
                            "ping" -> synchronized(controlWriteLock) {
                                out.write("{\"type\":\"pong\"}\n".toByteArray(Charsets.UTF_8))
                                out.flush()
                            }
                            "state" -> {
                                updateState {
                                    it.copy(
                                        live = msg.optBoolean("live", it.live),
                                        recording = msg.optBoolean("recording", it.recording),
                                        timer = msg.optString("timer", it.timer),
                                        replayMb = msg.optInt("replayMb", it.replayMb),
                                        filterIndex = msg.optInt("filter", it.filterIndex),
                                        lastMessage = msg.optString("notice", it.lastMessage)
                                    )
                                }
                                refreshNotification()
                            }
                            "stop_stream" -> {
                                main.post { stopStream("Stopped from PC") }
                            }
                        }
                    }
                } catch (e: Exception) {
                    if (running.get()) {
                        updateState { it.copy(connected = false, status = "Reconnecting…") }
                    }
                } finally {
                    healthThread?.interrupt()
                    synchronized(controlWriteLock) {
                        if (controlSocket === sock) {
                            controlSocket = null
                            controlOut = null
                        }
                    }
                    runCatching { sock?.close() }
                }
                if (running.get()) {
                    try { Thread.sleep(1500) } catch (_: InterruptedException) { break }
                }
            }
            updateState { it.copy(connected = false, status = "Disconnected") }
        }.apply {
            isDaemon = true
            start()
        }
    }

    private fun stopControlLoop() {
        running.set(false)
        synchronized(controlWriteLock) {
            runCatching { controlSocket?.close() }
            controlSocket = null
            controlOut = null
        }
        controlThread?.interrupt()
        controlThread = null
    }

    private fun startStream(
        grant: Intent,
        video: Boolean,
        audio: Boolean,
        maxSize: Int,
        fps: Int,
        bitrate: Int
    ) {
        stopStream("")
        if (!state.connected || pcHost.isBlank()) {
            updateState { it.copy(lastMessage = "Connect to Flylink Studio on your PC first.") }
            return
        }
        activeVideo = video
        activeAudio = audio
        activeMaxSize = maxSize
        activeFps = fps
        activeBitrate = bitrate

        try {
            val mp = getSystemService(MediaProjectionManager::class.java)
                .getMediaProjection(Activity.RESULT_OK, grant)
                ?: throw IllegalStateException("MediaProjection denied")
            projection = mp
            mp.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    stopStream("Screen capture ended.")
                }
            }, main)

            streaming.set(true)
            updateState { it.copy(streaming = true, lastMessage = "Starting Wi-Fi stream…") }
            refreshNotification()

            val sessionId = UUID.randomUUID().toString().take(8)
            enqueueControl(JSONObject().apply {
                put("type", "stream_begin")
                put("session", sessionId)
                put("video", video)
                put("audio", audio)
                put("model", Build.MODEL ?: "Android")
            })

            if (video) {
                startVideoWorker(mp, sessionId)
            }
            if (audio) {
                startAudioWorker(mp, sessionId)
            }
        } catch (e: Exception) {
            stopStream("Stream failed: ${e.message ?: "check permissions"}")
        }
    }

    private fun openMediaSocket(role: String, sessionId: String): Socket {
        val sock = Socket()
        sock.tcpNoDelay = true
        sock.sendBufferSize = 262144
        sock.connect(InetSocketAddress(pcHost, pcPort), 5000)
        val header = JSONObject().apply {
            put("role", role)
            put("token", pairToken)
            put("session", sessionId)
        }
        val out = sock.getOutputStream()
        out.write((header.toString() + "\n").toByteArray(Charsets.UTF_8))
        out.flush()
        return sock
    }

    private fun computeDimensions(): Pair<Int, Int> {
        val m = resources.displayMetrics
        val longEdge = max(m.widthPixels, m.heightPixels).coerceAtLeast(16)
        val scale = min(1.0, activeMaxSize.toDouble() / longEdge.toDouble())
        val w = max(16, ((m.widthPixels * scale).toInt() / 16) * 16)
        val h = max(16, ((m.heightPixels * scale).toInt() / 16) * 16)
        return Pair(w, h)
    }

    private fun startVideoWorker(mp: MediaProjection, sessionId: String) {
        val t = Thread {
            Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY)
            try {
                val sock = openMediaSocket("video", sessionId)
                videoSocket = sock
                val out = sock.getOutputStream()
                out.write("h264".toByteArray(Charsets.US_ASCII))
                out.flush()

                val originNs = System.nanoTime()
                while (streaming.get()) {
                    val (w, h) = computeDimensions()
                    Protocol.writeSessionHeader(out, w, h)
                    out.flush()

                    val fmt = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                        setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                        setInteger(MediaFormat.KEY_BIT_RATE, activeBitrate)
                        setInteger(MediaFormat.KEY_FRAME_RATE, activeFps)
                        setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                        setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
                        setInteger(MediaFormat.KEY_PRIORITY, 0)
                        setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 500_000L)
                    }

                    val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    videoCodec = codec
                    codec.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                    val surf = codec.createInputSurface()
                    inputSurface = surf
                    codec.start()

                    val vd = mp.createVirtualDisplay(
                        "FlylinkCompanion",
                        w, h,
                        resources.displayMetrics.densityDpi,
                        DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                        surf, null, main
                    )
                    virtualDisplay = vd

                    val info = MediaCodec.BufferInfo()
                    try {
                        while (streaming.get()) {
                            val (cw, ch) = computeDimensions()
                            if (cw != w || ch != h) {
                                // Phone rotated — reconfigure encoder cleanly and emit fresh session header
                                break
                            }
                            val idx = codec.dequeueOutputBuffer(info, 25_000)
                            if (idx < 0) continue
                            try {
                                val buf = codec.getOutputBuffer(idx) ?: continue
                                if (info.size > 0) {
                                    buf.position(info.offset)
                                    buf.limit(info.offset + info.size)
                                    val bytes = ByteArray(info.size)
                                    buf.get(bytes)
                                    val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                                    val isKey = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                    val flags = if (isConfig) 64 else if (isKey) 32 else 0
                                    val ptsUs = if (isConfig) 0L else max(0L, (System.nanoTime() - originNs) / 1000L)
                                    Protocol.writePacket(out, flags, ptsUs, bytes)
                                    out.flush()
                                }
                            } finally {
                                codec.releaseOutputBuffer(idx, false)
                            }
                        }
                    } finally {
                        runCatching { vd?.release() }
                        virtualDisplay = null
                        runCatching { surf.release() }
                        inputSurface = null
                        runCatching { codec.stop() }
                        runCatching { codec.release() }
                        videoCodec = null
                    }
                }
            } catch (e: Exception) {
                if (streaming.get()) {
                    main.post { stopStream("Video stream ended: ${e.message ?: "disconnected"}") }
                }
            }
        }.apply {
            isDaemon = true
            start()
        }
        streamThreads.add(t)
    }

    @SuppressLint("MissingPermission")
    private fun startAudioWorker(mp: MediaProjection, sessionId: String) {
        val t = Thread {
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            try {
                val sock = openMediaSocket("audio", sessionId)
                audioSocket = sock
                val out = sock.getOutputStream()
                // 4-byte raw PCM FourCC matching engine/src/common.h (0x00726177 -> AV_CODEC_ID_PCM_S16LE)
                out.write(byteArrayOf(0, 'r'.code.toByte(), 'a'.code.toByte(), 'w'.code.toByte()))
                out.flush()

                val cfg = AudioPlaybackCaptureConfiguration.Builder(mp)
                    .addMatchingUsage(AudioAttributes.USAGE_GAME)
                    .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                    .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                    .build()
                val fmt = AudioFormat.Builder()
                    .setSampleRate(48000)
                    .setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .build()
                val minBuf = AudioRecord.getMinBufferSize(48000, AudioFormat.CHANNEL_IN_STEREO, AudioFormat.ENCODING_PCM_16BIT)
                val record = AudioRecord.Builder()
                    .setAudioPlaybackCaptureConfig(cfg)
                    .setAudioFormat(fmt)
                    .setBufferSizeInBytes(max(7680, minBuf))
                    .build()
                audioRecord = record
                record.startRecording()

                val chunk = ByteArray(3840) // 20 ms @ 48 kHz stereo 16-bit PCM
                val originNs = System.nanoTime()
                while (streaming.get()) {
                    val n = record.read(chunk, 0, chunk.size, AudioRecord.READ_BLOCKING)
                    if (n < 0) break
                    if (n > 0) {
                        val ptsUs = max(0L, (System.nanoTime() - originNs) / 1000L)
                        Protocol.writePacket(out, 0, ptsUs, chunk, n)
                        out.flush()
                    }
                }
            } catch (e: Exception) {
                if (streaming.get() && !activeVideo) {
                    main.post { stopStream("Audio stream ended: ${e.message ?: "disconnected"}") }
                }
            } finally {
                runCatching { audioRecord?.stop() }
                runCatching { audioRecord?.release() }
                audioRecord = null
            }
        }.apply {
            isDaemon = true
            start()
        }
        streamThreads.add(t)
    }

    private fun stopStream(reason: String) {
        val wasStreaming = streaming.getAndSet(false)
        runCatching { audioRecord?.stop() }
        runCatching { videoSocket?.close() }
        runCatching { audioSocket?.close() }
        videoSocket = null
        audioSocket = null
        streamThreads.forEach { runCatching { it.join(250) } }
        streamThreads.clear()
        runCatching { virtualDisplay?.release() }
        runCatching { inputSurface?.release() }
        runCatching { videoCodec?.stop() }
        runCatching { videoCodec?.release() }
        runCatching { audioRecord?.release() }
        runCatching { projection?.stop() }
        virtualDisplay = null
        inputSurface = null
        videoCodec = null
        audioRecord = null
        projection = null

        if (wasStreaming) {
            enqueueControl(JSONObject().apply {
                put("type", "stream_stopped")
                put("reason", reason)
            })
        }
        updateState {
            it.copy(
                streaming = false,
                lastMessage = if (reason.isNotBlank()) reason else it.lastMessage
            )
        }
        if (running.get()) refreshNotification()
    }

    override fun onDestroy() {
        stopStream("")
        stopControlLoop()
        releaseLocks()
        if (instance === this) instance = null
        super.onDestroy()
    }
}

package dev.flylink.companion

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.text.InputFilter
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.util.concurrent.ConcurrentHashMap

class MainActivity : Activity() {
    companion object {
        private const val REQ_PERMS = 501
        private const val REQ_CAPTURE = 502
        private const val PREFS = "flylink_companion"
    }

    private val colShell = Color.parseColor("#181818")
    private val colCard = Color.parseColor("#242426")
    private val colWell = Color.parseColor("#1B1B1D")
    private val colEdge = Color.parseColor("#2C2C2E")
    private val colInk = Color.parseColor("#F4F4F5")
    private val colMeta = Color.parseColor("#9CA3AF")
    private val colAccent = Color.parseColor("#3B82F6")
    private val colSuccess = Color.parseColor("#10B981")
    private val colDanger = Color.parseColor("#EF5350")
    private val colBtn = Color.parseColor("#2E2E32")

    private lateinit var statusDot: View
    private lateinit var statusLabel: TextView
    private lateinit var discoveredWrap: LinearLayout
    private lateinit var addressInput: EditText
    private lateinit var tokenInput: EditText
    private lateinit var connectBtn: Button
    private lateinit var streamBtn: Button
    private lateinit var modeButtons: List<Button>
    private lateinit var qualityButtons: List<Button>
    private lateinit var filterButtons: List<Button>
    private lateinit var deckStatus: TextView
    private lateinit var recordBtn: Button
    private lateinit var clipBtn: Button
    private lateinit var shotBtn: Button
    private lateinit var obsBtn: Button
    private lateinit var healthLabel: TextView
    private lateinit var batteryBtn: Button
    private lateinit var noticeLabel: TextView

    private var selectedMode = 0 // 0=Screen+Audio, 1=Audio Only, 2=Screen Only
    private var selectedQuality = 1 // 0=720p30, 1=720p60, 2=1080p60
    private val discovered = ConcurrentHashMap<String, DiscoveredPc>()
    private var discoveryThread: Thread? = null

    private val stateListener: (StudioState) -> Unit = { s -> renderState(s) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(buildUi())
        loadSaved()
        CompanionService.addListener(stateListener)
        startDiscovery()
    }

    override fun onDestroy() {
        CompanionService.removeListener(stateListener)
        discoveryThread?.interrupt()
        super.onDestroy()
    }

    private fun dp(v: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    private fun rounded(bg: Int, radiusDp: Int = 12, strokeColor: Int = 0): GradientDrawable =
        GradientDrawable().apply {
            setColor(bg)
            cornerRadius = dp(radiusDp).toFloat()
            if (strokeColor != 0) setStroke(dp(1), strokeColor)
        }

    private fun label(text: String, sizeSp: Float = 13f, color: Int = colInk, bold: Boolean = false): TextView =
        TextView(this).apply {
            this.text = text
            setTextSize(TypedValue.COMPLEX_UNIT_SP, sizeSp)
            setTextColor(color)
            if (bold) setTypeface(typeface, Typeface.BOLD)
        }

    private fun card(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = rounded(colCard, 14, colEdge)
        setPadding(dp(16), dp(14), dp(16), dp(14))
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = dp(12) }
    }

    private fun button(text: String, bg: Int = colBtn, textColor: Int = colInk, onClick: () -> Unit): Button =
        Button(this).apply {
            this.text = text
            isAllCaps = false
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
            background = rounded(bg, 10)
            setPadding(dp(12), dp(10), dp(12), dp(10))
            minimumHeight = dp(42)
            setOnClickListener { onClick() }
        }

    private fun input(hint: String, maxLen: Int, numeric: Boolean = false): EditText = EditText(this).apply {
        this.hint = hint
        setHintTextColor(colMeta)
        setTextColor(colInk)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
        background = rounded(colWell, 9, colEdge)
        setPadding(dp(12), dp(10), dp(12), dp(10))
        filters = arrayOf(InputFilter.LengthFilter(maxLen))
        inputType = if (numeric) InputType.TYPE_CLASS_NUMBER else InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
        isSingleLine = true
    }

    private fun row(vararg views: View, gapDp: Int = 8): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        views.forEachIndexed { idx, v ->
            val lp = (v.layoutParams as? LinearLayout.LayoutParams)
                ?: LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            if (idx > 0) lp.marginStart = dp(gapDp)
            addView(v, lp)
        }
    }

    private fun spacer(heightDp: Int): View = View(this).apply {
        layoutParams = LinearLayout.LayoutParams(1, dp(heightDp))
    }

    private fun buildUi(): View {
        val scroll = ScrollView(this).apply {
            setBackgroundColor(colShell)
            isFillViewport = true
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(20), dp(16), dp(28))
        }

        // Header
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(14) }
        }
        val icon = ImageView(this).apply {
            setImageResource(R.drawable.flylink)
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34)).apply { marginEnd = dp(10) }
        }
        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            addView(label("Flylink Companion", 19f, colInk, true))
            val statusRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                statusDot = View(this@MainActivity).apply {
                    background = rounded(colMeta, 4)
                    layoutParams = LinearLayout.LayoutParams(dp(8), dp(8)).apply { marginEnd = dp(6) }
                }
                statusLabel = label("Disconnected", 12.5f, colMeta)
                addView(statusDot)
                addView(statusLabel)
            }
            addView(statusRow)
        }
        header.addView(icon)
        header.addView(titleCol)
        root.addView(header)

        // Card 1: Connect to Flylink Studio PC
        val connectCard = card().apply {
            addView(label("Connect to Flylink Studio PC", 15f, colInk, true))
            addView(spacer(4))
            addView(label("Open Setup → Companion app on your PC for the 6-digit code, or tap a discovered PC below.", 12f, colMeta))
            addView(spacer(8))
            discoveredWrap = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.VERTICAL }
            addView(discoveredWrap)
            addView(spacer(8))
            addressInput = input("PC IP:Port (e.g. 192.168.1.5:27190)", 25)
            tokenInput = input("6-digit code", 6, numeric = true)
            val inputs = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                addView(addressInput, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.55f))
                addView(tokenInput, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = dp(8) })
            }
            addView(inputs)
            addView(spacer(10))
            connectBtn = button("Connect to PC", colAccent, Color.WHITE) { onConnectToggle() }
            addView(connectBtn)
        }
        root.addView(connectCard)

        // Card 2: Easy Wi-Fi Streaming (Zero ADB)
        val streamCard = card().apply {
            addView(label("Easy Wi-Fi Capture (No USB Debugging)", 15f, colInk, true))
            addView(spacer(4))
            addView(label("Streams directly into Flylink Studio's OBS window, GPU color filters, MKV recorder & Instant Replay.", 12f, colMeta))
            addView(spacer(10))
            modeButtons = listOf("Screen + Audio", "Audio Only", "Screen Only").mapIndexed { i, title ->
                button(title) {
                    selectedMode = i
                    refreshSelections()
                }
            }
            addView(row(*modeButtons.toTypedArray(), gapDp = 6))
            addView(spacer(8))
            qualityButtons = listOf("720p · 30", "720p · 60", "1080p · 60").mapIndexed { i, title ->
                button(title) {
                    selectedQuality = i
                    refreshSelections()
                }
            }
            addView(row(*qualityButtons.toTypedArray(), gapDp = 6))
            addView(spacer(10))
            streamBtn = button("Start Wi-Fi Stream", colAccent, Color.WHITE) { onStreamToggle() }
            addView(streamBtn)
        }
        root.addView(streamCard)

        // Card 3: Remote Stream Deck
        val deckCard = card().apply {
            addView(label("Remote Stream Deck", 15f, colInk, true))
            addView(spacer(4))
            deckStatus = label("Connect to control PC recording, replays & GPU color filters.", 12f, colMeta)
            addView(deckStatus)
            addView(spacer(10))
            recordBtn = button("Record", colBtn) { CompanionService.sendRemoteAction("record") }
            clipBtn = button("Save Clip", colBtn) { CompanionService.sendRemoteAction("replay") }
            addView(row(recordBtn, clipBtn, gapDp = 8))
            addView(spacer(8))
            shotBtn = button("Screenshot", colBtn) { CompanionService.sendRemoteAction("screenshot") }
            obsBtn = button("OBS Window", colBtn) { CompanionService.sendRemoteAction("obs") }
            addView(row(shotBtn, obsBtn, gapDp = 8))
            addView(spacer(10))
            addView(label("GPU Color Filter Preset", 12f, colMeta))
            addView(spacer(6))
            val names = listOf("Orig", "Vivid", "HDR", "Night", "Warm")
            filterButtons = names.mapIndexed { idx, name ->
                button(name) { CompanionService.sendRemoteAction("filter", idx) }
            }
            addView(row(*filterButtons.toTypedArray(), gapDp = 5))
        }
        root.addView(deckCard)

        // Card 4: Pro Mode & Phone Health
        val healthCard = card().apply {
            addView(label("Phone Health & Pro ADB Helper", 15f, colInk, true))
            addView(spacer(6))
            healthLabel = label("Battery — · Temp — · Thermal —", 13f, colInk)
            addView(healthLabel)
            addView(spacer(10))
            batteryBtn = button("Unrestricted Battery", colBtn) { requestBatteryExemption() }
            val devBtn = button("Wireless Debugging", colBtn) { openDeveloperSettings() }
            addView(row(batteryBtn, devBtn, gapDp = 8))
        }
        root.addView(healthCard)

        noticeLabel = label("", 12f, colMeta)
        root.addView(noticeLabel)

        refreshSelections()
        scroll.addView(root)
        return scroll
    }

    private fun refreshSelections() {
        modeButtons.forEachIndexed { i, b ->
            b.background = rounded(if (i == selectedMode) colAccent else colWell, 9, colEdge)
        }
        qualityButtons.forEachIndexed { i, b ->
            b.background = rounded(if (i == selectedQuality) colAccent else colWell, 9, colEdge)
        }
    }

    private fun loadSaved() {
        val p = getSharedPreferences(PREFS, MODE_PRIVATE)
        addressInput.setText(p.getString("endpoint", ""))
        tokenInput.setText(p.getString("token", ""))
    }

    private fun saveInputs(endpoint: String, token: String) {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit()
            .putString("endpoint", endpoint)
            .putString("token", token)
            .apply()
    }

    private fun startDiscovery() {
        discoveryThread = Protocol.startDiscovery { pc ->
            discovered[pc.endpoint] = pc
            runOnUiThread { renderDiscovered() }
        }
    }

    private fun renderDiscovered() {
        discoveredWrap.removeAllViews()
        val now = System.currentTimeMillis()
        val active = discovered.values.filter { now - it.seenAt < 15_000 }.sortedBy { it.host }
        for (pc in active) {
            val b = button("Found PC: ${pc.host}  (${pc.endpoint})", colWell, colInk) {
                addressInput.setText(pc.endpoint)
            }
            b.layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = dp(6) }
            discoveredWrap.addView(b)
        }
    }

    private fun onConnectToggle() {
        val s = CompanionService.state
        if (s.connected || s.status.startsWith("Connecting") || s.status.startsWith("Reconnecting")) {
            startService(Intent(this, CompanionService::class.java).setAction(CompanionService.ACTION_DISCONNECT))
            return
        }
        val raw = addressInput.text.toString().trim()
        val parts = raw.split(":")
        val host = parts.firstOrNull().orEmpty().trim()
        val port = parts.getOrNull(1)?.toIntOrNull() ?: Protocol.DEFAULT_TCP_PORT
        val token = tokenInput.text.toString().trim()
        if (host.isBlank() || token.length != 6) {
            noticeLabel.text = "Enter the PC IP:Port and 6-digit code shown in Flylink Studio Setup."
            return
        }
        saveInputs("$host:$port", token)
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_PERMS)
        }
        startForegroundService(
            Intent(this, CompanionService::class.java)
                .setAction(CompanionService.ACTION_CONNECT)
                .putExtra("host", host)
                .putExtra("port", port)
                .putExtra("token", token)
        )
    }

    private fun onStreamToggle() {
        if (CompanionService.state.streaming) {
            startService(Intent(this, CompanionService::class.java).setAction(CompanionService.ACTION_STOP_STREAM))
            return
        }
        if (!CompanionService.state.connected) {
            noticeLabel.text = "Connect to Flylink Studio on your PC first."
            return
        }
        val needAudio = selectedMode != 2
        val needed = mutableListOf<String>()
        if (needAudio && checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.RECORD_AUDIO)
        }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (needed.isNotEmpty()) {
            requestPermissions(needed.toTypedArray(), REQ_PERMS)
            return
        }
        requestProjection()
    }

    private fun requestProjection() {
        val mpm = getSystemService(MediaProjectionManager::class.java)
        @Suppress("DEPRECATION")
        startActivityForResult(mpm.createScreenCaptureIntent(), REQ_CAPTURE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMS && CompanionService.state.connected) {
            val needAudio = selectedMode != 2
            if (!needAudio || checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                if (!CompanionService.state.streaming && permissions.contains(Manifest.permission.RECORD_AUDIO)) {
                    requestProjection()
                }
            } else {
                noticeLabel.text = "Audio permission is required for game sound capture."
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_CAPTURE) return
        if (resultCode != RESULT_OK || data == null) {
            noticeLabel.text = "Screen capture permission was canceled."
            return
        }
        val video = selectedMode != 1
        val audio = selectedMode != 2
        val (maxSize, fps, bitrate) = when (selectedQuality) {
            0 -> Triple(1280, 30, 4_000_000)
            1 -> Triple(1280, 60, 8_000_000)
            else -> Triple(1920, 60, 14_000_000)
        }
        startForegroundService(
            Intent(this, CompanionService::class.java)
                .setAction(CompanionService.ACTION_START_STREAM)
                .putExtra("grant", data)
                .putExtra("video", video)
                .putExtra("audio", audio)
                .putExtra("maxSize", maxSize)
                .putExtra("fps", fps)
                .putExtra("bitrate", bitrate)
        )
    }

    @SuppressLint("BatteryLife")
    private fun requestBatteryExemption() {
        val pm = getSystemService(PowerManager::class.java)
        if (pm != null && pm.isIgnoringBatteryOptimizations(packageName)) {
            noticeLabel.text = "Battery optimization is already Unrestricted for Flylink Companion."
            return
        }
        runCatching {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:$packageName"))
            )
        }.onFailure {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }

    private fun openDeveloperSettings() {
        runCatching { startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)) }
            .onFailure { startActivity(Intent(Settings.ACTION_SETTINGS)) }
    }

    private fun renderState(s: StudioState) {
        statusLabel.text = s.status
        statusDot.background = rounded(
            when {
                s.streaming -> colSuccess
                s.connected -> colAccent
                else -> colMeta
            }, 4
        )
        val activeConn = s.connected || s.status.startsWith("Connecting") || s.status.startsWith("Reconnecting")
        connectBtn.text = if (activeConn) "Disconnect" else "Connect to PC"
        connectBtn.background = rounded(if (activeConn) colDanger else colAccent, 10)

        streamBtn.text = if (s.streaming) "Stop Wi-Fi Stream" else "Start Wi-Fi Stream"
        streamBtn.background = rounded(if (s.streaming) colDanger else colAccent, 10)
        streamBtn.isEnabled = s.connected || s.streaming

        deckStatus.text = if (s.connected) {
            val rec = if (s.recording) "Recording ${s.timer}" else "Standby"
            "$rec  ·  Replay ${s.replayMb} MB  ·  ${if (s.live) "PC Live" else "PC Idle"}"
        } else {
            "Connect to control PC recording, replays & GPU color filters."
        }
        recordBtn.text = if (s.recording) "Stop Rec" else "Record"
        recordBtn.background = rounded(if (s.recording) colDanger else colBtn, 10)
        listOf(recordBtn, clipBtn, shotBtn, obsBtn).forEach { it.isEnabled = s.connected }
        filterButtons.forEachIndexed { idx, b ->
            b.isEnabled = s.connected
            b.background = rounded(if (s.connected && idx == s.filterIndex) colAccent else colWell, 9, colEdge)
        }

        val batStr = if (s.level >= 0) "${s.level}%${if (s.charging) "+" else ""}" else "—"
        val tempStr = if (!s.tempC.isNaN()) String.format("%.1f °C", s.tempC) else "—"
        val thStr = when (s.thermalStatus) {
            0 -> "Normal"
            1 -> "Light"
            2 -> "Moderate"
            3 -> "Severe"
            4 -> "Critical"
            else -> "—"
        }
        healthLabel.text = "Battery $batStr  ·  Temp $tempStr  ·  Thermal $thStr"

        val pm = getSystemService(PowerManager::class.java)
        val unrestricted = pm?.isIgnoringBatteryOptimizations(packageName) == true
        batteryBtn.text = if (unrestricted) "Battery: Unrestricted ✓" else "Fix Battery Kill"
        batteryBtn.background = rounded(if (unrestricted) colSuccess else colBtn, 10)

        if (s.lastMessage.isNotBlank()) noticeLabel.text = s.lastMessage
    }
}

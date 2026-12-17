package dev.flylink.flylink

import android.annotation.SuppressLint
import android.app.*
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.*
import android.media.projection.*
import android.os.*
import android.view.Surface
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.max
import kotlin.math.min

class Capture : Service() {
    companion object {
        var events: ((String, Any?) -> Unit)? = null
        @Volatile var active=false
    }
    private var projection:MediaProjection?=null
    private var video:MediaCodec?=null
    private var audio:AudioRecord?=null
    private var surface:Surface?=null
    private var display:VirtualDisplay?=null
    private val main=Handler(Looper.getMainLooper())
    private val pending=AtomicInteger()
    private val workers=mutableListOf<Thread>()
    private var reason=""
    override fun onBind(intent:Intent?)=null
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int {
        if(intent==null || intent.action=="stop"){stopSelf();return START_NOT_STICKY}
        try{
            val nm=getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(NotificationChannel("sharing","Live sharing",NotificationManager.IMPORTANCE_LOW))
            val stop=PendingIntent.getService(this,0,Intent(this,Capture::class.java).setAction("stop"),PendingIntent.FLAG_IMMUTABLE)
            val notification=Notification.Builder(this,"sharing").setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle("Flylink is sharing with your PC").setOngoing(true)
                .addAction(Notification.Action.Builder(null as android.graphics.drawable.Icon?,"Stop",stop).build()).build()
            startForeground(101,notification,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            val grant=intent.getParcelableExtra<Intent>("grant")!!
            val mp=getSystemService(MediaProjectionManager::class.java).getMediaProjection(Activity.RESULT_OK,grant)!!
            projection=mp
            mp.registerCallback(object:MediaProjection.Callback(){
                override fun onStop(){stopSelf()}
            },main)
            active=true
            val mode=intent.getStringExtra("mode")
            if(mode!="video") startAudio(mp)
            if(mode!="audio") startVideo(mp,intent.getIntExtra("resolution",720),intent.getIntExtra("fps",30))
            events?.invoke("started",mode)
        }catch(_:Exception){reason="Capture failed. Check permissions or choose a lower resolution.";stopSelf()}
        return START_NOT_STICKY
    }
    private fun deliver(key:String,bytes:ByteArray){
        if(pending.incrementAndGet()>30){
            pending.decrementAndGet()
            return
        }
        main.post {
            pending.decrementAndGet()
            if(active && projection!=null) events?.invoke(key,bytes)
        }
    }
    private fun worker(task:()->Unit){
        workers+=Thread {
            Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
            try{task()}catch(_:Exception){if(active)main.post{reason="Media capture stopped.";stopSelf()}}
        }.apply{start()}
    }
    @SuppressLint("MissingPermission")
    private fun startAudio(mp:MediaProjection){
        val cfg=AudioPlaybackCaptureConfiguration.Builder(mp)
            .addMatchingUsage(AudioAttributes.USAGE_GAME).addMatchingUsage(AudioAttributes.USAGE_MEDIA)
            .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN).build()
        val format=AudioFormat.Builder().setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_IN_STEREO)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build()
        val record=AudioRecord.Builder().setAudioPlaybackCaptureConfig(cfg).setAudioFormat(format)
            .setBufferSizeInBytes(max(7680,AudioRecord.getMinBufferSize(48000,AudioFormat.CHANNEL_IN_STEREO,AudioFormat.ENCODING_PCM_16BIT))).build()
        audio=record
        record.startRecording()
        worker {
            while(active){
                val b=ByteArray(1920)
                val n=record.read(b,0,b.size,AudioRecord.READ_BLOCKING)
                if(n<0)error("audio read")
                if(n>0)deliver("pcm",if(n==b.size)b else b.copyOf(n))
            }
        }
    }
    private fun startVideo(mp:MediaProjection,limit:Int,rate:Int){
        val metrics=resources.displayMetrics
        val scale=min(1.0,limit.toDouble()/min(metrics.widthPixels,metrics.heightPixels))
        val w = max(16, (metrics.widthPixels * scale).toInt() / 16 * 16)
        val h = max(16, (metrics.heightPixels * scale).toInt() / 16 * 16)
        val f=MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC,w,h).apply{
            setInteger(MediaFormat.KEY_COLOR_FORMAT,MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_FRAME_RATE,rate)
            setInteger(MediaFormat.KEY_BIT_RATE,if(limit>=1080)8000000 else 4000000)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL,1)
            setInteger(MediaFormat.KEY_MAX_B_FRAMES,0)
            setInteger(MediaFormat.KEY_PRIORITY,0)
        }
        val codec=MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        video=codec
        codec.configure(f,null,null,MediaCodec.CONFIGURE_FLAG_ENCODE)
        surface=codec.createInputSurface()
        codec.start()
        display=mp.createVirtualDisplay("Flylink",w,h,metrics.densityDpi,DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,surface,null,main)
        worker{
            val info=MediaCodec.BufferInfo()
            var config=ByteArray(0)
            while(active){
                val i=codec.dequeueOutputBuffer(info,10000)
                if(i<0)continue
                try{
                    val output=codec.getOutputBuffer(i)?:continue
                    output.position(info.offset)
                    output.limit(info.offset+info.size)
                    val bytes=ByteArray(info.size)
                    output.get(bytes)
                    if(info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG!=0) config=bytes
                    else if(info.size>0) deliver("avc",if(info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME!=0) config+bytes else bytes)
                }finally{codec.releaseOutputBuffer(i,false)}
            }
        }
    }
    override fun onDestroy(){
        active=false
        runCatching{audio?.stop()}
        workers.forEach{it.join(250)}
        audio?.release()
        display?.release()
        surface?.release()
        runCatching{video?.stop()}
        video?.release()
        projection?.stop()
        projection=null
        events?.invoke("ended",reason)
        super.onDestroy()
    }
}

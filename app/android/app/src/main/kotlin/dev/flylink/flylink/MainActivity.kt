package dev.flylink.flylink

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var mode: String? = null
    private var resolution=720
    private var fps=30
    private lateinit var channel: MethodChannel
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        channel = MethodChannel(engine.dartExecutor.binaryMessenger,"flylink/media")
        Capture.events = { method, value -> channel.invokeMethod(method,value) }
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "start" -> {
                    if (mode!=null || Capture.active) {
                        reply.error("busy","Capture in progress",null)
                        return@setMethodCallHandler
                    }
                    mode=call.argument<String>("mode")
                    resolution=call.argument<Int>("resolution")?:720
                    fps=call.argument<Int>("fps")?:30
                    val permissions=mutableListOf<String>()
                    if(mode!="video") permissions.add(Manifest.permission.RECORD_AUDIO)
                    if(Build.VERSION.SDK_INT>=33) permissions.add(Manifest.permission.POST_NOTIFICATIONS)
                    val needed=permissions.filter { checkSelfPermission(it)!=PackageManager.PERMISSION_GRANTED }
                    if(needed.isEmpty()) project() else requestPermissions(needed.toTypedArray(),410)
                    reply.success(null)
                }
                "stop" -> { mode=null; stopService(Intent(this,Capture::class.java));reply.success(null) }
                "shared" -> { takeShare(intent);reply.success(Build.MODEL) }
                else -> reply.notImplemented()
            }
        }
    }
    private fun project() {
        if(mode==null)return
        if(mode!="video" && checkSelfPermission(Manifest.permission.RECORD_AUDIO)!=PackageManager.PERMISSION_GRANTED){
            mode=null;channel.invokeMethod("ended","Audio permission was denied.");return
        }
        startActivityForResult(getSystemService(MediaProjectionManager::class.java).createScreenCaptureIntent(),411)
    }
    override fun onRequestPermissionsResult(requestCode:Int,permissions:Array<out String>,grantResults:IntArray){
        super.onRequestPermissionsResult(requestCode,permissions,grantResults)
        if(requestCode==410) project()
    }
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:Intent?){
        super.onActivityResult(requestCode,resultCode,data)
        if(requestCode!=411||mode==null)return
        if(resultCode==RESULT_OK && data!=null){
            startForegroundService(Intent(this,Capture::class.java).putExtra("grant",data)
                .putExtra("mode",mode).putExtra("resolution",resolution).putExtra("fps",fps))
        } else channel.invokeMethod("ended","Sharing was canceled.")
        mode=null
    }
    override fun onNewIntent(intent:Intent){super.onNewIntent(intent);takeShare(intent)}
    private fun takeShare(input:Intent){
        if(input.action!=Intent.ACTION_SEND && input.action!=Intent.ACTION_SEND_MULTIPLE)return
        val text=input.getStringExtra(Intent.EXTRA_TEXT)
        val uris=if(input.action==Intent.ACTION_SEND_MULTIPLE) input.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else listOfNotNull(input.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
        setIntent(Intent())
        if(!text.isNullOrBlank()) channel.invokeMethod("text",text)
        if(uris.isEmpty())return
        // Only accept caller-granted content URIs. Never read arbitrary file paths.
        Thread {
            try {
                val files=uris.take(64).map { uri ->
                    require(uri.scheme=="content" && uri.authority?.startsWith(packageName)!=true)
                    require(checkUriPermission(uri,android.os.Process.myPid(),android.os.Process.myUid(),Intent.FLAG_GRANT_READ_URI_PERMISSION)==PackageManager.PERMISSION_GRANTED)
                    val title=contentResolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use{
                        if(it.moveToFirst()) it.getString(0) else null
                    } ?: "Shared file"
                    val folder=File(cacheDir,UUID.randomUUID().toString()).apply{mkdirs()}
                    val file=File(folder,File(title).name.take(100).takeUnless{it=="." || it==".."}?:"Shared file")
                    contentResolver.openInputStream(uri)!!.use { src->file.outputStream().use{src.copyTo(it)} }
                    file.path
                }
                runOnUiThread{channel.invokeMethod("files",files)}
            }catch(_:Exception){runOnUiThread{channel.invokeMethod("error","Unable to read shared files.")}}
        }.start()
    }
    override fun onDestroy(){
        stopService(Intent(this,Capture::class.java))
        Capture.events=null
        super.onDestroy()
    }
}

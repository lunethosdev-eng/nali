package com.pokke.app

import android.content.Context
import android.content.Intent
import android.content.ContentValues
import android.provider.MediaStore
import android.os.Environment
import android.os.Bundle
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.net.Uri
import android.media.MediaRecorder
import android.speech.SpeechRecognizer
import android.speech.RecognizerIntent
import android.speech.RecognitionListener
import android.os.Handler
import android.os.Looper
import java.io.File
import androidx.core.content.ContextCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.pokke.music.data.preferences.UserPreferences
import com.pokke.music.data.repository.AuthRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import com.pokke.music.player.PlayerController
import com.pokke.music.player.PokkeAndroidPlayerHost
import com.pokke.music.player.PokkeCanvasPlayerHost
import com.pokke.music.data.youtube.AndroidInnerTubeBootstrap

class MainActivity : AudioServiceActivity() {
    private val bridgeScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        storeNaliCallIntent(intent)
        // BitChord's shared resolver requires its Android clock, persistent
        // config and PoToken WebView minter before the player is initialized.
        AndroidInnerTubeBootstrap.install(applicationContext)
        PlayerController.init(this)
        PokkeAndroidPlayerHost.install(applicationContext)
        PokkeCanvasPlayerHost.install(applicationContext)
        val lyraPrefs = getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE)
        if (lyraPrefs.getBoolean("enabled", false) && (Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this))) {
            ContextCompat.startForegroundService(this, Intent(this, com.pokke.music.player.LyraDynamicService::class.java))
        }
        if (intent.getBooleanExtra("nali_open_lyra_assistant", false)) {
            pendingLyraAssistantRequest = true
            intent.removeExtra("nali_open_lyra_assistant")
        }
    }


    private fun storeNaliCallIntent(incoming: Intent?) {
        if (incoming == null) return
        val id = incoming.getStringExtra("nali_call_id") ?: return
        val action = incoming.getStringExtra("nali_call_action") ?: "open"
        getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).edit()
            .putString("flutter.nali_native_call_id", id).putString("flutter.nali_native_call_action", action).apply()
    }
    private fun setLyraAppVisibility(foreground: Boolean) {
        val prefs = getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE)
        if (!prefs.getBoolean("enabled", false)) return
        val action = if (foreground) com.pokke.music.player.LyraDynamicService.ACTION_APP_FOREGROUND
            else com.pokke.music.player.LyraDynamicService.ACTION_APP_BACKGROUND
        runCatching {
            startService(Intent(this, com.pokke.music.player.LyraDynamicService::class.java).setAction(action))
        }
    }

    override fun onResume() {
        super.onResume()
        setLyraAppVisibility(true)
    }

    private val audioChannel = "com.pokke.app/audio_output"
    private var lyraChannel: MethodChannel? = null
    private var pendingLyraAssistantRequest = false
    private var nativeCallChannel: MethodChannel? = null
    private var lyraRecorder: MediaRecorder? = null
    private var lyraRecordingInterrupted = false
    private var lyraRecordingFile: File? = null
    private var lyraSpeechRecognizer: SpeechRecognizer? = null
    private var lyraSpeechResult: MethodChannel.Result? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        storeNaliCallIntent(intent)
        intent.getStringExtra("nali_call_id")?.let { id -> nativeCallChannel?.invokeMethod("incomingCallAction", mapOf("call_id" to id, "action" to (intent.getStringExtra("nali_call_action") ?: "open"))) }
        if (intent.getBooleanExtra("nali_open_lyra_assistant", false)) {
            if (lyraChannel != null) lyraChannel?.invokeMethod("openAssistant", null)
            else pendingLyraAssistantRequest = true
            intent.removeExtra("nali_open_lyra_assistant")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        nativeCallChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/native_call_intent")
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/call_audio_devices")
            .setMethodCallHandler { call, result ->
                if (call.method != "connectedBluetooth") { result.notImplemented(); return@setMethodCallHandler }
                try {
                    val manager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val names = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        manager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { device ->
                            device.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                            device.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                            (Build.VERSION.SDK_INT >= 31 && device.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
                        }.map { it.productName.toString() }.filter { it.isNotBlank() }.distinct()
                    } else emptyList<String>()
                    result.success(names)
                } catch (e: Exception) { result.error("audio_devices", e.message, null) }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/private_call")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "startForeground" -> {
                            val video = call.argument<Boolean>("video") ?: false
                            val intent = Intent(this, PrivateCallForegroundService::class.java)
                                .setAction(PrivateCallForegroundService.ACTION_START)
                                .putExtra(PrivateCallForegroundService.EXTRA_VIDEO, video)
                            ContextCompat.startForegroundService(this, intent)
                            result.success(true)
                        }
                        "stopForeground" -> {
                            startService(Intent(this, PrivateCallForegroundService::class.java)
                                .setAction(PrivateCallForegroundService.ACTION_STOP))
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Throwable) {
                    result.error("private_call_service", error.localizedMessage ?: "Unable to update call service", null)
                }
            }
        FlutterPlayerBridge(this, flutterEngine)
        val nativeAuthRepository = AuthRepository(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/auth_bridge")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "syncSession" -> {
                            val accessToken = call.argument<String>("accessToken") ?: error("Missing access token")
                            val userId = call.argument<String>("userId") ?: error("Missing user id")
                            nativeAuthRepository.importFlutterSession(
                                accessToken = accessToken,
                                refreshToken = call.argument<String>("refreshToken"),
                                userId = userId,
                                email = call.argument<String>("email"),
                                expiresAt = call.argument<Number>("expiresAt")?.toLong() ?: 0L
                            )
                            result.success(true)
                        }
                        "clearSession" -> {
                            nativeAuthRepository.clearImportedSession()
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Throwable) {
                    result.error("auth_bridge_error", error.localizedMessage ?: "Could not sync auth session", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/storage")
            .setMethodCallHandler { call, result ->
                if (call.method != "publishMusicFile") { result.notImplemented(); return@setMethodCallHandler }
                try {
                    val sourcePath = call.argument<String>("path") ?: error("Falta el archivo temporal")
                    val source = File(sourcePath)
                    if (!source.isFile || source.length() <= 0L) error("El archivo descargado está vacío o no existe")
                    val title = call.argument<String>("title").orEmpty().ifBlank { "Nali track" }
                    val artist = call.argument<String>("artist").orEmpty()
                    val safeName = ("${artist}_$title").replace(Regex("[^A-Za-z0-9 _.-]"), "_").trim().ifBlank { "Nali track" }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        val values = ContentValues().apply {
                            put(MediaStore.Audio.Media.DISPLAY_NAME, "$safeName.mp3")
                            put(MediaStore.Audio.Media.TITLE, title)
                            put(MediaStore.Audio.Media.ARTIST, artist)
                            put(MediaStore.Audio.Media.MIME_TYPE, "audio/mpeg")
                            put(MediaStore.Audio.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MUSIC}/Nali")
                            put(MediaStore.Audio.Media.IS_PENDING, 1)
                        }
                        val uri = contentResolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
                            ?: error("Android no pudo crear el archivo en Music/Nali")
                        try {
                            contentResolver.openOutputStream(uri, "w")?.use { output -> source.inputStream().use { it.copyTo(output) } }
                                ?: error("No se pudo escribir el archivo en el almacenamiento público")
                            val ready = ContentValues().apply { put(MediaStore.Audio.Media.IS_PENDING, 0) }
                            contentResolver.update(uri, ready, null, null)
                            result.success(uri.toString())
                        } catch (error: Throwable) {
                            contentResolver.delete(uri, null, null)
                            throw error
                        }
                    } else {
                        @Suppress("DEPRECATION")
                        val directory = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC), "Nali")
                        if (!directory.exists() && !directory.mkdirs()) error("No se pudo crear Music/Nali")
                        val destination = File(directory, "$safeName.mp3")
                        source.copyTo(destination, overwrite = true)
                        result.success(destination.absolutePath)
                    }
                } catch (error: Throwable) {
                    result.error("publish_music_failed", error.localizedMessage ?: "No se pudo guardar en Music/Nali", null)
                }
            }
        val nativePreferences = UserPreferences(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/native_preferences")
            .setMethodCallHandler { call, result ->
                bridgeScope.launch {
                    try {
                        when (call.method) {
                            "getCanvasSettings" -> result.success(mapOf(
                                "appleMusic" to nativePreferences.appleCanvasEnabled.first(),
                                "spotify" to nativePreferences.spotifyCanvasEnabled.first(),
                                "external" to nativePreferences.externalCanvasEnabled.first(),
                                "repeat" to nativePreferences.canvasRepeatEnabled.first(),
                                "animatedCovers" to nativePreferences.pokkeAnimatedCoversEnabled.first(),
                            ))
                            "setCanvasSetting" -> {
                                val key = call.argument<String>("key") ?: error("Missing setting key")
                                val enabled = call.argument<Boolean>("enabled") ?: false
                                when (key) {
                                    "appleMusic" -> nativePreferences.setAppleCanvasEnabled(enabled)
                                    "spotify" -> nativePreferences.setSpotifyCanvasEnabled(enabled)
                                    "external" -> nativePreferences.setExternalCanvasEnabled(enabled)
                                    "repeat" -> nativePreferences.setCanvasRepeatEnabled(enabled)
                                    "animatedCovers" -> nativePreferences.setPokkeAnimatedCoversEnabled(enabled)
                                    else -> error("Unknown canvas setting: $key")
                                }
                                result.success(true)
                            }
                            else -> result.notImplemented()
                        }
                    } catch (error: Throwable) {
                        result.error("native_preferences_error", error.localizedMessage ?: "Preference update failed", null)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioChannel)
            .setMethodCallHandler { call, result ->
                if (call.method == "getAudioOutput") {
                    result.success(currentOutput())
                } else {
                    result.notImplemented()
                }
            }
        lyraChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nali/lyra_dynamic")
        lyraChannel?.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "setCustomLyraAnimation" -> {
                            val path = call.argument<String>("path").orEmpty()
                            val preset = runCatching { org.json.JSONObject(java.io.File(path).readText()) }.getOrElse { error("El archivo de animación no es un preset Lyra JSON válido") }
                            val style = preset.optString("style", "spectrum")
                            if (style !in setOf("spectrum", "wave", "pulse", "dots", "mirror", "ribbon", "orbit", "aurora", "spark")) error("Estilo de animación no compatible")
                            val color = preset.optString("color", "#DCD2FF")
                            val intensity = preset.optDouble("intensity", 1.0).toFloat().coerceIn(0.4f, 1.8f)
                            val parsedColor = android.graphics.Color.parseColor(color)
                            getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE).edit()
                                .putString("animation_preset_path", path)
                                .putString("animation_style", style)
                                .putString("animation_color", String.format("#%06X", 0xFFFFFF and parsedColor))
                                .putFloat("animation_intensity", intensity)
                                .apply()
                            startService(Intent(this, com.pokke.music.player.LyraDynamicService::class.java).setAction(com.pokke.music.player.LyraDynamicService.ACTION_REFRESH))
                            result.success(true)
                        }
                        "setCustomLyraBackground" -> {
                            val path = call.argument<String>("path").orEmpty()
                            getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE).edit()
                                .putString("custom_background_path", path).apply()
                            startService(Intent(this, com.pokke.music.player.LyraDynamicService::class.java).setAction(com.pokke.music.player.LyraDynamicService.ACTION_REFRESH))
                            result.success(true)
                        }
                        "openNotificationAccessSettings" -> {
                            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                            result.success(true)
                        }
                        "cacheAssistantSession" -> {
                            val token = call.argument<String>("accessToken").orEmpty()
                            getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE)
                                .edit().putString("assistant_access_token", token).apply()
                            result.success(true)
                        }
                        "consumePendingAssistantRequest" -> {
                            val pending = pendingLyraAssistantRequest
                            pendingLyraAssistantRequest = false
                            result.success(pending)
                        }
                        "showFloatingPlayer" -> {
                            if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) {
                                result.error("overlay_permission", "Concede a Nali el permiso de mostrar sobre otras aplicaciones", null)
                            } else {
                                com.pokke.music.player.NaliFloatingPlayerService.show(this)
                                result.success(true)
                            }
                        }
                        "hideFloatingPlayer" -> {
                            com.pokke.music.player.NaliFloatingPlayerService.hide(this)
                            result.success(true)
                        }
                        "hasOverlayPermission" -> result.success(Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this))
                        "hasAssistantRole" -> result.success(hasAssistantRole())
                        "requestAssistantRole" -> {
                            requestAssistantRole()
                            result.success(true)
                        }
                        "isAccessibilityEnabled" ->
                            result.success(com.pokke.music.player.lyra.LyraAccessibilityService.isConnected(this))
                        "openAccessibilitySettings" -> {
                            startActivity(
                                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            )
                            result.success(true)
                        }
                        "openAssistant" -> {
                            val intent = Intent(this, com.pokke.music.player.LyraDynamicService::class.java)
                                .setAction(com.pokke.music.player.LyraDynamicService.ACTION_OPEN_ASSISTANT)
                            if (Build.VERSION.SDK_INT >= 26) ContextCompat.startForegroundService(this, intent)
                            else startService(intent)
                            result.success(true)
                        }
                        "closeAssistant" -> {
                            val intent = Intent(this, com.pokke.music.player.LyraDynamicService::class.java)
                                .setAction(com.pokke.music.player.LyraDynamicService.ACTION_CLOSE_ASSISTANT)
                            if (Build.VERSION.SDK_INT >= 26) ContextCompat.startForegroundService(this, intent)
                            else startService(intent)
                            result.success(true)
                        }
                        "requestOverlayPermission" -> {
                            if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) {
                                startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
                            }
                            result.success(true)
                        }
                        "startOverlay" -> {
                            if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) {
                                result.error("overlay_permission", "Android no ha concedido el permiso de superposición", null)
                            } else {
                                val prefs = getSharedPreferences(com.pokke.music.player.LyraDynamicService.PREFS, MODE_PRIVATE)
                                prefs.edit()
                                    .putBoolean("always_visible", call.argument<Boolean>("alwaysVisible") ?: false)
                                    .putBoolean("show_remaining", call.argument<Boolean>("showRemaining") ?: false)
                                    .putBoolean("show_live_lyrics", call.argument<Boolean>("showLiveLyrics") ?: false)
                                    .putBoolean("visualizer_enabled", call.argument<Boolean>("visualizerEnabled") ?: false)
                                    .putBoolean("haptics_enabled", call.argument<Boolean>("hapticsEnabled") ?: true)
                                    .putBoolean("glass_enabled", call.argument<Boolean>("glassEnabled") ?: true)
                                    .putBoolean("chromatic_enabled", call.argument<Boolean>("chromaticEnabled") ?: true)
                                    .putBoolean("hide_in_landscape", call.argument<Boolean>("hideInLandscape") ?: false)
                                    .putInt("height_dp", call.argument<Int>("heightDp") ?: 64)
                                    .putString("corner_style", call.argument<String>("cornerStyle") ?: "pill")
                                    .putString("spring_profile", call.argument<String>("springProfile") ?: "expressive")
                                    .putInt("width_dp", call.argument<Int>("widthDp") ?: 260)
                                    .putInt("offset_x_dp", call.argument<Int>("offsetXDp") ?: 0)
                                    .putInt("offset_y_dp", call.argument<Int>("offsetYDp") ?: 0)
                                    .putString("gesture_single", call.argument<String>("gestureSingle") ?: "expand")
                                    .putString("gesture_double", call.argument<String>("gestureDouble") ?: "assistant")
                                    .putString("gesture_hold", call.argument<String>("gestureHold") ?: "collapse")
                                    .putString("personality", call.argument<String>("personality") ?: "default")
                                    .putString("personality_custom", call.argument<String>("customPersonality") ?: "")
                                    .putString("background_preset", call.argument<String>("backgroundPreset") ?: "midnight")
                                    .putString("animation_style", call.argument<String>("animationStyle") ?: "spectrum")
                                    .putString("voice_id", call.argument<String>("voiceId") ?: com.pokke.music.player.LyraDynamicService.VOICE_SIRI)
                                    .putBoolean("voice_output_enabled", call.argument<Boolean>("voiceOutputEnabled") ?: true)
                                    .putBoolean("assistant_power_button", call.argument<Boolean>("assistantPowerButton") ?: false)
                                    .putBoolean("assistant_nav_gesture", call.argument<Boolean>("assistantNavGesture") ?: false)
                                    .putBoolean("reduce_motion", call.argument<Boolean>("reduceMotion") ?: false)
                                    .putString("accent_color", call.argument<String>("accentColor") ?: "")
                                    .putFloat("glass_intensity", (call.argument<Double>("glassIntensity") ?: 1.0).toFloat())
                                    .putBoolean("enabled", true)
                                    .apply()
                                val service = Intent(this, com.pokke.music.player.LyraDynamicService::class.java)
                                    .setAction(com.pokke.music.player.LyraDynamicService.ACTION_REFRESH)
                                ContextCompat.startForegroundService(this, service)
                                result.success(true)
                            }
                        }
                        "refreshOverlay" -> {
                            val service = Intent(this, com.pokke.music.player.LyraDynamicService::class.java).setAction(com.pokke.music.player.LyraDynamicService.ACTION_REFRESH)
                            if (Build.VERSION.SDK_INT >= 26) ContextCompat.startForegroundService(this, service) else startService(service)
                            result.success(true)
                        }
                        "stopOverlay" -> {
                            startService(Intent(this, com.pokke.music.player.LyraDynamicService::class.java).setAction(com.pokke.music.player.LyraDynamicService.ACTION_STOP))
                            result.success(true)
                        }
                        "recognizeSpeech" -> {
                            if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                                result.error("speech_unavailable", "El reconocimiento de voz no está disponible en este dispositivo.", null)
                            } else {
                                lyraSpeechResult?.error("speech_replaced", "Se inició otra solicitud de voz.", null)
                                lyraSpeechResult = result
                                val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
                                lyraSpeechRecognizer?.destroy()
                                lyraSpeechRecognizer = recognizer
                                recognizer.setRecognitionListener(object : RecognitionListener {
                                    override fun onReadyForSpeech(params: Bundle?) {}
                                    override fun onBeginningOfSpeech() {}
                                    override fun onRmsChanged(rmsdB: Float) {}
                                    override fun onBufferReceived(buffer: ByteArray?) {}
                                    override fun onEndOfSpeech() {}
                                    override fun onError(error: Int) {
                                        lyraSpeechResult?.error("speech_error", "No pude entenderte. Intenta hablar otra vez. (código $error)", null)
                                        lyraSpeechResult = null
                                        lyraSpeechRecognizer?.destroy()
                                        lyraSpeechRecognizer = null
                                    }
                                    override fun onResults(results: Bundle?) {
                                        val transcript = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                                        lyraSpeechResult?.success(transcript)
                                        lyraSpeechResult = null
                                        lyraSpeechRecognizer?.destroy()
                                        lyraSpeechRecognizer = null
                                    }
                                    override fun onPartialResults(partialResults: Bundle?) {}
                                    override fun onEvent(eventType: Int, params: Bundle?) {}
                                })
                                val speechIntent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, call.argument<String>("locale")?.takeIf { it.isNotBlank() } ?: java.util.Locale.getDefault().toLanguageTag())
                                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, call.argument<String>("locale")?.takeIf { it.isNotBlank() } ?: java.util.Locale.getDefault().toLanguageTag())
                                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                                }
                                recognizer.startListening(speechIntent)
                            }
                        }
                        "cancelSpeechRecognition" -> {
                            lyraSpeechRecognizer?.cancel()
                            lyraSpeechRecognizer?.destroy()
                            lyraSpeechRecognizer = null
                            lyraSpeechResult?.error("speech_cancelled", "Reconocimiento cancelado.", null)
                            lyraSpeechResult = null
                            result.success(true)
                        }
                        "startLyraRecording" -> {
                            if (lyraRecorder != null) error("La grabación ya está activa")
                            lyraRecordingInterrupted = false
                            val opusOggSupported = Build.VERSION.SDK_INT >= 29
                            val file = File(cacheDir, "lyra-humming-${System.currentTimeMillis()}.${if (opusOggSupported) "ogg" else "3gp"}")
                            @Suppress("DEPRECATION") val recorder = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(this) else MediaRecorder()
                            recorder.setAudioSource(MediaRecorder.AudioSource.MIC)
                            recorder.setOutputFormat(if (opusOggSupported) MediaRecorder.OutputFormat.OGG else MediaRecorder.OutputFormat.THREE_GPP)
                            recorder.setAudioEncoder(if (opusOggSupported) MediaRecorder.AudioEncoder.OPUS else MediaRecorder.AudioEncoder.AMR_NB)
                            recorder.setAudioSamplingRate(if (opusOggSupported) 48000 else 8000)
                            recorder.setAudioEncodingBitRate(if (opusOggSupported) 96000 else 12200)
                            recorder.setOutputFile(file.absolutePath)
                            try {
                                recorder.prepare()
                                recorder.start()
                                lyraRecorder = recorder
                                lyraRecordingFile = file
                                result.success(true)
                            } catch (recordError: Throwable) {
                                runCatching { recorder.reset() }
                                recorder.release()
                                file.delete()
                                throw recordError
                            }
                        }
                        "stopLyraRecording" -> {
                            if (lyraRecordingInterrupted) {
                                lyraRecordingInterrupted = false
                                error("La grabación se canceló porque Nali dejó de estar visible.")
                            }
                            val recorder = lyraRecorder ?: error("No hay una grabación activa")
                            val file = lyraRecordingFile
                            try {
                                recorder.stop()
                            } catch (recordError: Throwable) {
                                file?.delete()
                                throw recordError
                            } finally {
                                runCatching { recorder.reset() }
                                recorder.release()
                                lyraRecorder = null
                                lyraRecordingFile = null
                            }
                            if (file == null || !file.isFile) error("No se encontró el archivo de audio")
                            result.success(mapOf("path" to file.absolutePath, "mimeType" to if (Build.VERSION.SDK_INT >= 29) "audio/ogg" else "audio/3gpp"))
                        }
                        "cancelLyraRecording" -> {
                            runCatching { lyraRecorder?.stop() }
                            lyraRecorder?.release()
                            lyraRecorder = null
                            lyraRecordingFile?.delete()
                            lyraRecordingFile = null
                            lyraRecordingInterrupted = false
                            result.success(true)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Throwable) {
                    result.error("lyra_error", error.localizedMessage ?: "Lyra operation failed", null)
                }
            }
    }

    override fun onStop() {
        setLyraAppVisibility(false)
        if (lyraRecorder != null) {
            runCatching { lyraRecorder?.stop() }
            runCatching { lyraRecorder?.reset() }
            lyraRecorder?.release()
            lyraRecorder = null
            lyraRecordingFile?.delete()
            lyraRecordingFile = null
            lyraRecordingInterrupted = true
        }
        super.onStop()
    }

    override fun onDestroy() {
        runCatching { lyraRecorder?.stop() }
        lyraRecorder?.release()
        lyraRecorder = null
        lyraSpeechRecognizer?.destroy()
        lyraSpeechRecognizer = null
        lyraSpeechResult?.error("activity_destroyed", "Se cerró el reconocimiento.", null)
        lyraSpeechResult = null
        lyraRecordingFile?.delete()
        bridgeScope.cancel()
        super.onDestroy()
    }

    private fun currentOutput(): Map<String, String> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val devices = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            // Prefer Bluetooth, then wired, then built-in speaker
            val bt = devices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET) ||
                    (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER)
            }
            val wired = devices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                    it.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_USB_DEVICE
            }
            val chosen = bt ?: wired
            if (chosen != null) {
                val name = chosen.productName?.toString()?.trim().orEmpty()
                val type = when (chosen.type) {
                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                    AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "bluetooth"
                    AudioDeviceInfo.TYPE_WIRED_HEADSET,
                    AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "wired"
                    else -> "other"
                }
                return mapOf(
                    "name" to if (name.isNotEmpty()) name else if (type == "bluetooth") "Bluetooth" else "Auriculares",
                    "type" to type
                )
            }
        }
        // Fallback pre-M / speaker
        @Suppress("DEPRECATION")
        if (am.isBluetoothA2dpOn) {
            return mapOf("name" to "Bluetooth", "type" to "bluetooth")
        }
        @Suppress("DEPRECATION")
        if (am.isWiredHeadsetOn) {
            return mapOf("name" to "Auriculares", "type" to "wired")
        }
        return mapOf("name" to "Este teléfono", "type" to "speaker")
    }

    // ------------------------------------------------------------ assistant role

    /**
     * True when Nali already holds the system assistant role. Holding it is what lets
     * the OS route its assistant gestures (long-press power on OEMs that map it, and
     * the long-press-home / corner-swipe navigation gesture) to Lyra.
     */
    private fun hasAssistantRole(): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        return runCatching {
            val rm = getSystemService(android.app.role.RoleManager::class.java) ?: return false
            rm.isRoleAvailable(android.app.role.RoleManager.ROLE_ASSISTANT) &&
                rm.isRoleHeld(android.app.role.RoleManager.ROLE_ASSISTANT)
        }.getOrDefault(false)
    }

    /**
     * Asks the system to make Nali the assistant. The OS shows its own confirmation
     * dialog; we cannot grant this silently, by design.
     */
    private fun requestAssistantRole() {
        if (Build.VERSION.SDK_INT < 29) {
            // Pre-Q there is no role manager: the user picks the assist app in Settings.
            runCatching {
                startActivity(
                    Intent("android.settings.VOICE_INPUT_SETTINGS")
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            }
            return
        }
        runCatching {
            val rm = getSystemService(android.app.role.RoleManager::class.java) ?: return
            if (!rm.isRoleAvailable(android.app.role.RoleManager.ROLE_ASSISTANT)) return
            if (rm.isRoleHeld(android.app.role.RoleManager.ROLE_ASSISTANT)) return
            startActivityForResult(
                rm.createRequestRoleIntent(android.app.role.RoleManager.ROLE_ASSISTANT),
                REQUEST_ASSISTANT_ROLE
            )
        }
    }

    companion object {
        private const val REQUEST_ASSISTANT_ROLE = 7201
    }
}

# Lyra Dynamic — Auditoría (Fase 1) y Estudio de Referencias (Fase 2)

> Repo auditado: `lunethosdev-eng/nali` @ `main` (ZIP `nali-main_(22).zip`)
> Referencias: `agupta07505/SmartIsland`, `Arnav-Dugad/dynamic-island-android`
> Objetivo: rediseñar Lyra Dynamic para que se comporte y se vea como el Dynamic Island de iOS, conservando las funciones propias de Nali.

---

## FASE 1 — Cómo funciona Lyra Dynamic hoy

### 1.1 Mapa de archivos

| Archivo | Líneas | Rol |
|---|---|---|
| `lib/services/lyra_dynamic_service.dart` | 316 | Fachada Flutter. Consentimiento, permisos, reconocimiento, handoff de fuentes. |
| `android/.../LyraDynamicService.kt` | 1000 | Servicio foreground + overlay + asistente + TTS + visualizer. |
| `android/.../LyraNotificationListener.kt` | 20 | Puente de notificaciones con respuesta. |
| `android/.../LyraTimerReceiver.kt` | 77 | AlarmManager + restauración tras boot. |
| `android/.../MainActivity.kt` | ~330 | MethodChannel `nali/lyra_dynamic`, grabadora, SpeechRecognizer. |
| `android/app/src/main/AndroidManifest.xml` | — | Permisos, servicio `specialUse`, listener, receiver. |
| `supabase/functions/nali-ai-router/index.ts` | 200 | Gateway Groq/OpenRouter con cuotas. |
| `supabase/functions/acrcloud-humming/index.ts` | 93 | Proxy HMAC-SHA1 a ACRCloud. |

### 1.2 Contrato Dart ↔ Kotlin

Canal único: `MethodChannel('nali/lyra_dynamic')`.

**Dart → Kotlin**
- `hasOverlayPermission`, `requestOverlayPermission`
- `startOverlay` (18 parámetros: `alwaysVisible`, `showRemaining`, `showLiveLyrics`, `visualizerEnabled`, `hapticsEnabled`, `glassEnabled`, `chromaticEnabled`, `widthDp`, `heightDp`, `cornerStyle`, `springProfile`, `offsetXDp`, `offsetYDp`, `gestureSingle`, `gestureDouble`, `gestureHold`, `personality`, `backgroundPreset`, `animationStyle`, `customPersonality`, `voiceId`, `voiceOutputEnabled`)
- `stopOverlay`, `refreshOverlay`
- `setCustomLyraBackground`, `setCustomLyraAnimation`
- `openNotificationAccessSettings`
- `cacheAssistantSession`
- `consumePendingAssistantRequest`
- `recognizeSpeech`, `cancelSpeechRecognition`
- `startLyraRecording`, `stopLyraRecording`, `cancelLyraRecording`

**Kotlin → Dart**
- `openAssistant` (cuando llega `nali_open_lyra_assistant` por intent)

Todo el estado de configuración vive en `SharedPreferences("nali_lyra_dynamic")`. **Este contrato es el activo más valioso: el rediseño no debe romperlo.**

### 1.3 Cómo se dibuja el overlay hoy

No hay renderer propio. `ensureOverlay()` construye un `LinearLayout` vertical con hijos Android estándar:

```
LinearLayout (GradientDrawable TL_BR + stroke 1dp)
├── deviceBanner      TextView  (auriculares)
├── notificationPreview TextView
├── notificationReply  EditText
├── notificationReplyButton TextView
├── row LinearLayout horizontal
│   ├── artwork  ImageView 38×38dp (Coil + Palette)
│   ├── labels   LinearLayout
│   │   ├── title    TextView 12sp bold
│   │   └── subtitle TextView 10sp
│   └── play     TextView "▶/⏸" 18sp
├── visualizerView LyraVisualizerView (Canvas custom, 18dp alto)
├── progress SeekBar (solo expandido)
├── expandedControls LinearLayout (‹‹ ⏸ ››)
├── lyricScroll ScrollView > lyricPanel TextView (180dp)
└── queuePreview TextView (3 líneas)
```

Ventana:
```kotlin
WindowManager.LayoutParams(
    dp(width), WRAP_CONTENT,
    TYPE_APPLICATION_OVERLAY,
    FLAG_NOT_FOCUSABLE or FLAG_LAYOUT_IN_SCREEN,
    PixelFormat.TRANSLUCENT
).apply {
    gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
    if (SDK >= 31 && glassEnabled) { flags |= FLAG_BLUR_BEHIND; blurBehindRadius = dp(28) }
    x = dp(offsetX)   // -120..120
    y = dp(offsetY)   // 0..96
}
```

### 1.4 Estados reales

No existe máquina de estados. Solo tres banderas mutables:

- `expanded: Boolean`
- `queueVisible: Boolean`
- `hasNotification: Boolean`
- `headsetConnected: Boolean` (fuerza `expanded = true`)

Visibilidad: `if (currentSong == null && !alwaysVisible && !hasNotification) view.visibility = GONE`.

### 1.5 Animación actual

Prácticamente inexistente. Lo único animado:

```kotlin
if (lastRenderedExpanded != expanded) {
    val target = if (expanded || headsetConnected) 1.025f else 1f
    SpringAnimation(view, SCALE_X, target) ... SpringAnimation(view, SCALE_Y, target)
}
```

Un escalado de 1.0 → 1.025. El cambio de tamaño real ocurre por asignación directa:

```kotlin
lp.width = dp(desiredWidth)   // 260dp → 320dp de golpe
wm.updateViewLayout(view, lp) // salto instantáneo
```

Los hijos aparecen/desaparecen con `visibility = VISIBLE/GONE`, sin transición. El corner radius cambia por estilo (`pill`=48dp, `squircle`=32dp, `rounded`=20dp, `soft`=14dp) pero también de golpe.

### 1.6 Gestos

`handleTouch()` sobre `ACTION_DOWN/UP` con umbrales manuales:

| Gesto | Acción por defecto |
|---|---|
| Tap simple | toggle `expanded` |
| Doble tap (<330 ms) | abrir asistente |
| Hold ≥550 ms | colapsar |
| Swipe horizontal >35dp | next / previous |
| Swipe abajo >35dp | expandir / colapsar |
| Swipe arriba >35dp | mostrar cola |

Sin `VelocityTracker`, sin seguimiento del dedo, sin rubber-band.

### 1.7 Subsistemas que sí funcionan bien (conservar)

**Reproducción** — `PlayerController` (StateFlow: `currentSong`, `isPlaying`, `positionMs`, `durationMs`, `queue`). Lyra solo observa y manda comandos. Correcto: una sola fuente de verdad.

**Notificaciones** — `LyraNotificationListener` filtra `CATEGORY_MESSAGE` o con `remoteInputs`, y reenvía el `Notification` original por broadcast `com.pokke.music.lyra.NOTIFICATION`. `sendNotificationReply()` rellena `RemoteInput` y dispara el `PendingIntent` original. Diseño correcto y respetuoso.

**Timers** — `LyraTimerScheduler.schedule()` con `setAndAllowWhileIdle(RTC_WAKEUP)`, `LyraTimerReceiver` escucha `TIMER_COMPLETE` y `BOOT_COMPLETED`, y `restorePersistentTimer()` recupera al arrancar. Sólido.

**Asistente** — `SpeechRecognizer` dentro del overlay, `askNativeAi()` contra `nali-ai-router` con Bearer token cacheado, `speakWithFishAudio()` contra `fish-audio-tts`. Personalidades: `gentle`, `tsundere`, `dandere`, `genz`, `default`.

**Reconocimiento musical** — `recognizeAndPlay()`: 8 s de grabación, `acrcloud-humming`, normalización de score, búsqueda multi-proveedor (Supabase, YouTube Music, SoundCloud, Internet Archive, Audius, Jamendo, Bandcamp, custom), filtro de previews, `_bestMatch` con normalización de título/artista, y `NativePlayerBridge.playSong`.

**Visualizer** — `LyraVisualizerView` con 4 estilos (`spectrum`, `wave`, `pulse`, `dots`), preset JSON (`style`, `color`, `intensity`), atado a `PlaybackService.audioSessionId`.

### 1.8 Diagnóstico: por qué no se parece a iOS

1. **No está anclado al cutout.** Es una píldora flotante de 260dp centrada con `y` configurable. El Dynamic Island nace del agujero de cámara.
2. **No hay morphing.** El tamaño salta. iOS interpola ancho, alto y radio con springs independientes.
3. **Radio no concéntrico.** 48dp fijos frente a "radio del display menos inset".
4. **Blur mal aplicado.** `FLAG_BLUR_BEHIND` difumina el rectángulo de la ventana, no la forma de la isla: se ve un halo cuadrado.
5. **Contenido no transiciona.** `GONE/VISIBLE` produce pop-in.
6. **Layout de contenido equivocado.** iOS compacto = arte a la izquierda + waveform a la derecha. Aquí es arte + dos líneas de texto + botón.
7. **Tipografía.** 12sp/10sp con `Typeface.DEFAULT_BOLD`; iOS usa tracking negativo y jerarquía 15/13/11.
8. **Sin estado idle.** Nunca se ve como un punto negro pegado a la cámara.
9. **Sin interrupción física.** Un tap a mitad de animación no conserva velocidad porque no hay animación que interrumpir.
10. **Sin máquina de estados.** Timer + notificación + música compiten escribiendo las mismas banderas.

---

## FASE 2 — Qué copiar de las referencias

### 2.1 `Arnav-Dugad/dynamic-island-android` — el modelo correcto

Filosofía del README: *"one renderer: a black island that morphs, with closed-form spring physics, between idle, compact, split, toast and expanded states. Any transition can be interrupted mid-flight and keeps its velocity."*

**`animation/Spring.kt`** — spring amortiguado masa=1 resuelto en forma cerrada (sub-amortiguado, crítico y sobre-amortiguado). Claves:
- `step(dt)` es exacto para cualquier `dt` → idéntico a 60/90/120 Hz, un frame perdido no desestabiliza.
- `animateTo(newTarget)` **no resetea `velocity`** → interrupción y reverso físicamente continuos.
- `MAX_STEP = 0.1f` para no explotar tras screen-off.
- `restThreshold` + `VELOCITY_REST_FACTOR = 20` para dormir de verdad.

**`animation/MotionSpec.kt`** — springs descritos como los piensa un motion designer:
```kotlin
data class SpringSpec(val response: Float, val dampingRatio: Float) {
    val stiffness get() = ((2π / response)²)
}
Natural = (0.44, 0.74)   Snappy = (0.32, 0.84)
Soft    = (0.58, 0.92)   Elastic = (0.50, 0.58)
Reduced = (0.22, 1.00)   // reduce-motion
```
Y un `MotionProfile` con springs **por propiedad**:
- `widthExpand` response×0.92 (el ancho lidera)
- `heightExpand` response×1.08 (el alto sigue)
- `widthCollapse` ×1.04 + damping 0.06
- `heightCollapse` ×0.86 + damping 0.08 (al colapsar el alto se retrae primero)
- `contentIn` response×0.62 damping 1 (sin rebote)
- `contentOut` response×0.36 damping 1
- `press` (0.22, 0.62), `release` (0.38, 0.55), `gesture` (0.30, 0.70)

**Esto es exactamente el "feel" que falta.** El desfase ancho/alto es lo que hace que el Dynamic Island parezca líquido y no un div que crece.

**`island/IslandGeometry.kt`** — geometría derivada del cutout:
- `CutoutSpec(centerX, centerY, radius, source)` con fuentes `CUTOUT_PATH`, `CUTOUT_RECT`, `DEVICE_PROFILE`, `MANUAL`, `NONE`.
- `holeRadius = cameraRadius + dp(cameraPaddingDp)` → el disco negro que "se traga" la cámara.
- `baseTop` **compartido por todas las formas no-idle** → el crecimiento siempre ocurre hacia abajo desde la cámara. Este es el truco visual central.
- `compactHeight` se auto-calcula para centrar la cámara verticalmente en la píldora.
- `expandedRadius` concéntrico: `displayCornerRadius - min(edgeMargin, baseTop+edgeMargin) * 0.5`, clampeado 18–52dp. "the detail that makes the island look like hardware rather than a floating dialog".
- `cameraExclusionHalfWidth = holeRadius + dp(7)` → el contenido compacto nunca tapa la cámara.
- `IdleStyle`: `CAMERA` (disco indistinguible del punch-hole), `PILL`, `HIDDEN`.

**`render/SmoothShapes.kt`** — dos funciones que hay que portar tal cual:
- `roundRect(path, l, t, r, b, radius, smoothing=0.6f)`: rounded rect de **esquinas continuas** (squircle tipo Figma). Con `smoothing=0` es rounded rect normal; cuando el radio llega a semicírculo (píldora) el smoothing se desvanece solo → **una píldora morphs a card sin discontinuidad**. Usa `arcTo` + `cubicTo` con `angleAlpha`, `angleBeta`, `a`, `b`, `c`, `d`.
- `metaballBridge(path, x1,y1,r1, x2,y2,r2, maxDistance, spread, handleSize=2.4)`: puente líquido entre dos círculos con `spread` 0..1 que adelgaza el cuello hasta desaparecer. Para burbujas satélite (timer + música).

**`island/render/IslandScene.kt`** — el set de springs que gobierna todo:
```kotlin
cx, top, width, height          // forma principal
visibility  (0.30, 1.00)        // fade
pulse       (0.28, 0.42)        // latido idle
bubbleCx, bubbleTop, bubbleSize // satélite
press, dragX, dragY, grabX, grabY, lift, tiltX, tiltY
alpha por capa de contenido
```
`radius = min(h/2, expandedRadius * (1 + 0.3 * speed * intensity))` → el radio respira con la velocidad del gesto.

**`island/IslandStateMachine.kt`** — estado como función pura de `(visibility, schedule, user intent, options)`. Distingue `userExpandedId` (el usuario abrió) de `userCollapsedId` (el usuario cerró algo que se auto-abrió). Renderers deciden *cómo* animar, nunca *qué* mostrar.

**`render/IslandView.kt`** — `Choreographer.FrameCallback`, `dt` real por frame, `requestFrame()` solo si algo se mueve, `scene.step(dt)` devuelve `moving`. **Isla idle = cero frames.** Incluye `VelocityTracker`, `touchSlop`, detents, long-press runnable.

### 2.2 `agupta07505/SmartIsland` — el modelo de integración Android

Es Compose y mucho más grande (109k líneas), pero aporta las piezas de plataforma:

**Ventana de overlay** (`SmartIslandOverlayService.kt`):
```kotlin
WindowManager.LayoutParams(
    width, height,
    TYPE_ACCESSIBILITY_OVERLAY,   // Nali usa TYPE_APPLICATION_OVERLAY
    flags, PixelFormat.TRANSLUCENT
).apply {
    gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
    if (SDK >= P) layoutInDisplayCutoutMode = LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
}
```
Flags combinados:
```kotlin
FLAG_LAYOUT_NO_LIMITS or FLAG_LAYOUT_IN_SCREEN or
FLAG_NOT_TOUCH_MODAL or FLAG_HARDWARE_ACCELERATED
```
más, según estado:
- `FLAG_WATCH_OUTSIDE_TOUCH` cuando está expandido y no es input → permite colapsar al tocar fuera.
- `FLAG_ALT_FOCUSABLE_IM` → la isla recibe Back pero **el teclado de la app de abajo no se mueve**.
- `FLAG_NOT_FOCUSABLE` salvo en modo input.
- `FLAG_NOT_TOUCHABLE` en modo estático/decorativo.

**Touchable region** (`OverlayTouchableRegion.kt`): en API 33+ usan `setTouchableRegion` para que la ventana full-width no bloquee la pantalla. Crítico si se pasa a `MATCH_PARENT`.

**Módulos reutilizables**: `AutoExpandRules`, `NotificationAdmission`, `NotificationModeRules`, `SuppressedKeys`, `NotificationDndPolicy`, `OverlayFullscreenHide`, `OverlayRotationController`, `SystemServiceRecovery`, `FinishedCardRemover`.

**`ui/CollapsedPulseDriver.kt` + `PulsePeakMotion.kt` + `LedRaster.kt`** — el latido idle y el LED rasterizado.

**`ui/IslandGestureFollow.kt`** — seguimiento del dedo con rubber-band.

**`ui/SwapBlurEffects.kt`** — blur por capa, no por ventana.

**`ui/expanded/MusicExpanded.kt`** (881 líneas) — referencia de layout expandido de música.

### 2.3 Tabla de decisión: qué adoptar

| Patrón | Origen | Decisión |
|---|---|---|
| `Spring` forma cerrada + retarget sin reset | Arnav | **Portar literal** |
| `SpringSpec(response, damping)` + `MotionProfile` | Arnav | **Portar literal** |
| `SmoothShapes.roundRect` con smoothing | Arnav | **Portar literal** |
| `metaballBridge` | Arnav | **Portar** (burbuja timer) |
| `IslandGeometry` anclada al cutout | Arnav | **Portar y adaptar** |
| `baseTop` compartido | Arnav | **Portar** |
| `expandedRadius` concéntrico | Arnav | **Portar** |
| `IslandStateMachine` | Arnav | **Portar simplificado** |
| `IslandView` con Choreographer | Arnav | **Portar y reescribir contenido** |
| `FLAG_LAYOUT_NO_LIMITS` + cutout SHORT_EDGES | SmartIsland | **Adoptar** |
| `setTouchableRegion` API 33+ | SmartIsland | **Adoptar** |
| `FLAG_WATCH_OUTSIDE_TOUCH` | SmartIsland | **Adoptar** |
| `FLAG_ALT_FOCUSABLE_IM` | SmartIsland | **Adoptar** |
| Compose | SmartIsland | **No** — Nali es View/Canvas, evita 3 MB de dependencia |
| `TYPE_ACCESSIBILITY_OVERLAY` | SmartIsland | **No** — exige accessibility service; Nali ya usa `SYSTEM_ALERT_WINDOW` |

---

## FASE 3 — Plan de rediseño (siguiente paso)

### 3.1 Arquitectura propuesta

```
LyraDynamicService (foreground, orquesta)
├── LyraIslandController      ← máquina de estados pura
│     estados: Hidden, Idle, Compact, Expanded, Split, Toast
├── LyraIslandView : View     ← renderer Canvas + Choreographer
│     ├── LyraSpring          (port de Spring.kt)
│     ├── LyraMotion          (port de MotionSpec.kt)
│     ├── LyraShapes          (port de SmoothShapes.kt)
│     └── LyraGeometry        (port de IslandGeometry.kt)
├── LyraContent*              ← pintores por estado (música, timer, notif, asistente)
└── puentes existentes: PlayerController, LyraNotificationListener,
    LyraTimerScheduler, SpeechRecognizer, nali-ai-router, fish-audio-tts
```

### 3.2 Estados y medidas

| Estado | Ancho | Alto | Radio | Contenido |
|---|---|---|---|---|
| `Idle` | `2×holeRadius` | `2×holeRadius` | `holeRadius` | nada (disco negro) |
| `Compact` | 176–232dp | auto (cámara centrada) | `alto/2` | arte 22dp + waveform 5 barras |
| `Expanded` | `maxWidth` | ~168dp | concéntrico 18–52dp | arte 52dp, título, artista, scrubber, transporte |
| `Split` | `maxWidth` | ~92dp | concéntrico | música 60% + timer 40% |
| `Toast` | 200–260dp | 44dp | 22dp | icono app + título + texto 1 línea |

### 3.3 Orden de trabajo

1. Portar `LyraSpring`, `LyraMotion`, `LyraShapes`, `LyraGeometry` (puro Kotlin, sin Android salvo `Path`).
2. Escribir `LyraIslandController` con los 6 estados y transiciones testeables.
3. Reescribir `LyraDynamicService.ensureOverlay()` → `LyraIslandView` full-width, `FLAG_LAYOUT_NO_LIMITS`, cutout `SHORT_EDGES`, `setTouchableRegion`.
4. Pintar los 6 estados en Canvas (arte con Coil→Bitmap, waveform real del `Visualizer`, texto con `StaticLayout`).
5. Cablear gestos con `VelocityTracker`, detents y rubber-band.
6. Reconectar los subsistemas existentes sin cambiar el MethodChannel.
7. Compilar y verificar.

### 3.4 Compatibilidad

- El `MethodChannel` no cambia: `enable()` sigue aceptando los 18 parámetros.
- `cornerStyle` se reinterpreta: `pill` → smoothing 0, `squircle` → smoothing 0.6, `rounded`/`soft` → radios menores. No rompe presets guardados.
- `springProfile` mapea a `SpringSpec`: `soft`→Soft, `bouncy`→Elastic, `expressive`→Natural.
- `backgroundPreset` se conserva como tinte del arte, no como gradiente de fondo (iOS es negro puro).
- `glassEnabled` pasa de `FLAG_BLUR_BEHIND` a blur por capa dentro del Canvas.

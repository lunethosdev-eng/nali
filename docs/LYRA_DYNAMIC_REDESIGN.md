# Lyra Dynamic — rediseño estilo Dynamic Island

Este documento describe la reescritura del overlay **Lyra Dynamic** para que se comporte y se
sienta como el Dynamic Island de iOS, conservando todas las funciones propias de Nali
(reproductor, cola, letras, temporizador, notificaciones con respuesta, asistente de voz y
visualizador).

---

## 1. Qué había antes

El overlay original era un `LinearLayout` vertical con vistas hijas (`artwork`, `title`,
`subtitle`, `visualizerView`, `progress`, `expandedControls`, `lyricScroll`, `queuePreview`)
dentro de una ventana `MATCH_PARENT`/`WRAP_CONTENT` anclada arriba con `gravity = TOP`.

Los motivos concretos por los que no se parecía al Dynamic Island:

| # | Problema | Consecuencia visual |
|---|---|---|
| 1 | Sin anclaje al cutout de la cámara | El overlay flotaba en una posición arbitraria, no nacía del agujero |
| 2 | `lp.width = dp(desiredWidth)` + `updateViewLayout` | Salto instantáneo de tamaño, cero morphing |
| 3 | Radio de esquina fijo (48dp) | Nunca fue concéntrico con las esquinas de la pantalla |
| 4 | `FLAG_BLUR_BEHIND` sobre la ventana | El blur se aplicaba al rectángulo de la ventana → halo cuadrado |
| 5 | Contenido con `GONE`/`VISIBLE` | Pop-in de texto e iconos, sin fundido |
| 6 | Layout compacto de "tarjeta de notificación" | Demasiado alto y ancho, no era una píldora |
| 7 | Tipografía sin jerarquía | Título y subtítulo con tamaños casi iguales |
| 8 | Sin estado idle | El overlay aparecía siempre, incluso sin música |
| 9 | Interrupción de gesto imposible | Cada cambio reiniciaba la animación desde cero |
| 10 | Máquina de estados inexistente | Todo era `expanded: Boolean` |

---

## 2. Arquitectura nueva

El overlay ya no es un árbol de vistas. Es **una sola `View` que se dibuja a sí misma en un
`Canvas`**, animada por un sistema de muelles físicos y gobernada por una máquina de estados
pura.

```
LyraDynamicService.kt          Servicio en primer plano. Puente con Flutter, reproductor,
                               notificaciones, temporizador, asistente, visualizador.
        │
        ├── lyra/LyraGeometry.kt          Dónde está la cámara y cuánto mide cada estado.
        ├── lyra/LyraIslandController.kt  Máquina de estados pura (sin Android).
        ├── lyra/LyraIslandView.kt        Renderer: Canvas + Choreographer + gestos.
        ├── lyra/LyraPainters.kt          Pintores de contenido por estado.
        ├── lyra/LyraShapes.kt            Squircle de esquinas continuas + metaball.
        └── lyra/LyraSpring.kt            Muelles amortiguados en forma cerrada.
```

### 2.1 `LyraSpring` — física real, no interpoladores

Cada propiedad animable es un muelle con solución analítica de la ecuación
`x'' + 2ζω₀x' + ω₀²x = 0` (masa 1), evaluada en forma cerrada para los tres regímenes
(subamortiguado, críticamente amortiguado, sobreamortiguado). `step(dt)` es exacto a cualquier
framerate, así que un frame perdido no rompe la animación.

Lo importante: `animateTo(nuevoTarget)` **no resetea la velocidad**. Si el usuario toca a mitad
de una expansión, el muelle continúa desde su estado actual — eso es lo que hace que el gesto se
sienta físico y no guionizado.

```kotlin
LyraSpringSpec(response = 0.44f, dampingRatio = 0.74f)   // stiffness = (2π/response)²
```

Presets: `Natural`, `Snappy`, `Soft`, `Elastic`, `Reduced` (este último para accesibilidad).

### 2.2 `LyraMotionProfile` — la asimetría que da el efecto "líquido"

El Dynamic Island no crece de forma uniforme: el ancho se adelanta y el alto lo persigue. Por eso
cada propiedad tiene su propio perfil:

| Propiedad | Al expandir | Al colapsar |
|---|---|---|
| Ancho | `response × 0.92` (líder) | `response × 1.04` (rezagado) |
| Alto | `response × 1.08` (rezagado) | `response × 0.86` (líder) |
| Posición | `response × 0.95` | `response × 0.95` |
| Burbuja satélite | `response × 1.10` | `response × 1.10` |
| Contenido (entrada) | `response × 0.62`, ζ = 1.0 | — |
| Contenido (salida) | — | `response × 0.36`, ζ = 1.0 |

Ese desfase de ~15 % entre ancho y alto es exactamente lo que se percibe como "líquido".

### 2.3 `LyraShapes` — squircle de esquinas continuas

`roundRect(path, l, t, r, b, radius, smoothing)` construye el path con la fórmula de esquinas
continuas (8 `cubicTo` + 4 `arcTo`), y el `smoothing` se desvanece automáticamente cuando el radio
llega a la semicircunferencia. Eso permite morphar de píldora a tarjeta sin que la forma "salte"
en el punto donde el radio deja de ser válido.

`metaballBridge(...)` genera el cuello líquido que une la isla con la burbuja satélite del estado
`SPLIT` (música + temporizador).

Ambas funciones son *allocation-free*: reutilizan un `RectF` compartido y no crean objetos por
frame.

### 2.4 `LyraGeometry` — anclaje al cutout

La isla nace del agujero de la cámara:

```
holeRadius   = cameraRadius + cameraPadding
baseTop      = cameraY - holeRadius        // el borde superior nunca se mueve
compactWidth = max(idleWidth, holeDiameter + 2 × pillPadding)
expandedRadius = displayCornerRadius        // concéntrico con la pantalla
```

Como `baseTop` es compartido por todos los estados, **el crecimiento siempre va hacia abajo**
desde la cámara, igual que en iOS. El cutout se lee de `DisplayCutout.boundingRects`, luego
`cutoutPath`, y si no hay nada se sintetiza un perfil de dispositivo.

### 2.5 `LyraIslandController` — máquina de estados pura

Seis estados, resueltos como función pura de `(visibilidad, agenda, intención del usuario,
opciones)`:

```
HIDDEN → IDLE → COMPACT → SPLIT → EXPANDED
                    ↘ TOAST
```

Prioridad de resolución:

1. asistente visible
2. cola visible
3. el usuario pidió expandir (`userExpandedId` > `userCollapsedId`)
4. toast reciente
5. notificación entrante
6. música + temporizador → `SPLIT`
7. música → `COMPACT`
8. solo temporizador → `COMPACT`
9. `alwaysVisible` → `IDLE`
10. `HIDDEN`

La intención del usuario se modela con dos contadores monotónicos (`expandedId`, `collapsedId`)
en vez de un booleano, para que "expandir" y "colapsar" no se pisen cuando llegan en el mismo
frame.

Esa intención **caduca por inactividad**: `LyraIntent.expandedAt` sella el momento del último
"expandir" y `pickState` sólo la respeta mientras
`now - max(expandedAt, lastInteractionAt) < autoCollapseMs`. Al expirar, el intent se colapsa solo
y manda la escalera de prioridad normal — así una pulsación no deja la isla abierta para siempre.
Como sin reproducción no hay ticks que disparen un `render()`, el servicio programa uno explícito
para el instante de la caducidad.

### 2.6 `LyraIslandView` — un solo Canvas, cero vistas hijas

- **Choreographer** con `dt` real por frame (clampeado a 100 ms), no un `ValueAnimator` por
  propiedad.
- **Idle = cero frames programados.** Solo se pide frame si algún muelle está en movimiento o si
  `media.isPlaying` (para el pulso al ritmo).
- **Dibujo sin allocations en régimen estable**: paints, paths y rects reutilizados;
  `Paint.breakText` en lugar de `TextUtils.ellipsize`; un único `LinearGradient` cacheado.
- **Contenido recortado** con `clipPath` a la forma actual, así nada se sale durante el morph.
- **Brillo tipo cristal** (`topSheen` + `rim`) dibujado por capa en el Canvas, no con
  `FLAG_BLUR_BEHIND` — eso elimina el halo cuadrado.

Estados y su contenido:

| Estado | Contenido |
|---|---|
| `IDLE` | Punto de cámara / píldora mínima |
| `COMPACT` | Artwork 24dp + 5 barras que respiran + punto de acento |
| `EXPANDED` | Artwork 52dp, título 14.5dp, artista 11.5dp, onda de 18 barras, scrubber, transporte |
| `SPLIT` | Artwork 38dp + anillo de temporizador (arco + mm:ss) unido por metaball |
| `TOAST` | Icono 22dp + título + texto opcional |
| `QUEUE` | "A CONTINUACIÓN" + 3 filas |

### 2.7 Gestos

`VelocityTracker` real, `touchSlop` del sistema, long-press 460 ms, tap máx. 260 ms, doble tap
300 ms.

| Gesto | Acción |
|---|---|
| Tap | expandir / colapsar |
| Doble tap | asistente (configurable con `gesture_double`) |
| Long press | colapsar (configurable con `gesture_hold`) |
| Arrastre horizontal | siguiente / anterior con rubber-band |
| Arrastre vertical | detents (no umbral fijo): `nextDetent()` decide el estado destino |
| Arrastre sobre el scrubber | seek proporcional |
| Swipe arriba | cola |

El arrastre aplica `lyraRubberBand()` con resistencia 0.32/0.28, así el borde "cede" en vez de
cortar en seco.

---

## 3. Compatibilidad

### 3.1 El MethodChannel no cambia

`nali/lyra_dynamic` conserva sus 18 parámetros y todas las claves de
`SharedPreferences("nali_lyra_dynamic")`. **No hace falta tocar Flutter ni Dart.**

### 3.2 Las opciones existentes se reinterpretan

| Opción legacy | Antes | Ahora |
|---|---|---|
| `cornerStyle` | radio fijo (20/14/32/48dp) | `cornerRoundness`: `squircle`→1.0, `rounded`→0.6, `soft`→0.3, `pill`→0.0 |
| `springProfile` | nombre suelto | `LyraMotionProfile.fromLegacyProfile()` con `speed`/`intensity` |
| `backgroundPreset` | color de fondo | tinte del artwork extraído con Palette |
| `glassEnabled` | `FLAG_BLUR_BEHIND` | sheen + rim por capa en el Canvas |
| `heightDp` | alto de la ventana | `compactHeightDp` (solo si ≠ 64) |
| `offsetXDp` / `offsetYDp` | desplazamiento de ventana | desplazamiento del anclaje |
| `idle_style` (nuevo) | — | `camera` / `pill` / `hidden` |

### 3.3 `setTouchableRegion` no se usa

`WindowManager.LayoutParams.setTouchableRegion` es `@hide`. SmartIsland lo resuelve con reflexión
sobre `ViewTreeObserver.OnComputeInternalInsetsListener`, una API privada que Android está
cerrando. Aquí se evita: **la ventana se dimensiona al footprint de la isla** y se desliza con
ella (`view.originX`). Cuando la isla está oculta se añade `FLAG_NOT_TOUCHABLE`, así que la barra
de estado sigue siendo clicable.

---

## 4. Subsistemas conservados sin cambios de comportamiento

- Reproductor: `PlayerController` (`currentSong`, `isPlaying`, `positionMs`, `durationMs`,
  `queue`), `togglePlayPause`, `playNext`, `playPrevious`, `seekTo`.
- Letras: `PokkeLyricsRepository.load()` + sincronía por línea.
- Temporizador: `LyraTimerScheduler` (`setAndAllowWhileIdle`) + notificación persistente.
- Notificaciones: `LyraNotificationListener` → broadcast → isla, con `RemoteInput` para responder.
  *(Añadido: el paquete de origen viaja como extra `"package"` para poder mostrar el nombre de la
  app; antes se perdía.)*
- Asistente: `SpeechRecognizer`, regex de temporizador, intent de calendario, `nali-ai-router`,
  `fish-audio-tts`.
- Visualizador: `Visualizer` sobre `PlaybackService.audioSessionId` → 24 barras.
- Rutas de audio: `AudioDeviceCallback`, aviso de auriculares.

---

## 5. Verificación

### 5.1 Build real de Gradle (definitivo)

El workflow **Build Android APKs** de GitHub Actions compiló la rama y después `main` con el SDK
de Android real (API 36) y Gradle del proyecto:

| Paso | Resultado |
|---|---|
| Analyze project | ✅ |
| Build universal APK | ✅ |
| Build ABI-specific APKs | ✅ |
| Verify APK outputs | ✅ |

Los tres workflows (`Build Android APKs`, `Build Linux/Flatpak/Windows`, `Deploy Flutter Web`)
terminaron en `success` sobre `main`.

### 5.2 Compilación aislada (durante el desarrollo)

Antes de tocar el repo se verificó con **Kotlin 2.2.20** contra `android.jar` (API 34) más
`androidx.core`, `androidx.palette`, `coil`, `okhttp` y `kotlinx-coroutines`, con stubs que
replican las firmas exactas de `PlayerController`, `Song` y `PokkeLyricsRepository`:

```
classes=69   errores=0   warnings=4 (solo deprecaciones con fallback)
```

Comando usado:

```bash
kotlinc -cp android.jar:core.jar:palette.jar:coil.jar:okhttp.jar:coroutines.jar \
        lyra/*.kt LyraDynamicService.kt LyraTimerReceiver.kt LyraNotificationListener.kt
```

### Pruebas manuales recomendadas en dispositivo

1. **Anclaje**: activar Lyra en un dispositivo con cámara perforada. La píldora debe nacer del
   agujero y crecer solo hacia abajo.
2. **Morphing**: reproducir música y tocar la píldora. El ancho debe adelantarse al alto.
3. **Interrupción**: tocar para expandir y volver a tocar a mitad de la animación. No debe
   reiniciarse desde cero.
3. **Idle**: sin música y con `alwaysVisible = false`, la isla debe desaparecer y no consumir
   frames.
4. **Barra de estado**: con la isla colapsada, los iconos de la barra a izquierda y derecha deben
   seguir respondiendo.
5. **Split**: poner un temporizador con música sonando → burbuja satélite con cuello metaball.
6. **Notificación**: recibir un mensaje; debe aparecer el nombre real de la app.
6. **Accesibilidad**: activar "Eliminar animaciones" en Ajustes de desarrollador
   (`ANIMATOR_DURATION_SCALE = 0`); debe usar el perfil `Reduced`.
7. **Letras / cola / asistente**: verificar que siguen funcionando desde la isla expandida.

---

## 6. Archivos

```
android/app/src/main/kotlin/com/pokke/music/player/
├── LyraDynamicService.kt        (reescrito)
├── LyraNotificationListener.kt  (modificado: propaga el paquete)
├── LyraTimerReceiver.kt         (sin cambios)
└── lyra/
    ├── LyraSpring.kt            (nuevo, 272 líneas)
    ├── LyraShapes.kt            (nuevo, 170 líneas)
    ├── LyraGeometry.kt          (nuevo, 316 líneas)
    ├── LyraIslandController.kt  (nuevo, 293 líneas)
    ├── LyraIslandView.kt        (nuevo, ~700 líneas)
    └── LyraPainters.kt          (nuevo, 568 líneas)
```

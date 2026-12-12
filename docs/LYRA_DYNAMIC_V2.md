# Lyra Dynamic V2 — Isla dinámica real, movimiento Material 3 Expressive y asistente integrado

Este documento describe la segunda iteración del overlay **Lyra Dynamic** de Nali: qué cambió
respecto a la primera versión, por qué cada decisión está tomada así y cómo se verifica que
funciona. Está pensado para que cualquiera que abra el repositorio dentro de seis meses entienda
el sistema sin tener que leer 4 000 líneas de Kotlin.

---

## 1. Qué pedía la iteración

La primera versión ya era una isla flotante funcional, pero el resultado no se parecía a una
Dynamic Island de iOS. Los puntos concretos que había que resolver eran:

1. **Mejor diseño.** La tarjeta expandida no tenía jerarquía visual.
2. **Mejores animaciones.** El movimiento era correcto pero plano; faltaba la sensación física
   que da un sistema de resortes con asimetría.
3. **La fila de botones del estado expandido era fea.** Concretamente: `play / pause / next /
   prev` dibujados como cuatro iconos sueltos sin contenedor, sin jerarquía y sin el tratamiento
   de cristal del resto de la isla.
4. **El asistente no debía ser otra ventana.** Estaba implementado como un `TYPE_APPLICATION_OVERLAY`
   independiente, con su propio `LinearLayout`, su propio `TextView` de estado y su propio
   `TextView` de respuesta. Se veía como una pantalla aparte pegada encima de la isla.
5. **Todo lo de la categoría "Lyra Dynamic" debía afectar a la isla de verdad.** Muchos ajustes
   se guardaban en `SharedPreferences` y nunca se leían.
6. **Animaciones tipo Material 3 Expressive.**
7. **Copiar el lenguaje de animación de Siri / iOS** de los vídeos de referencia.
8. **El efecto líquido de separación** (metaball) cuando hay temporizador o música sonando.
9. **Nuevo disparador: mantener pulsado el botón de encendido** (como Gemini o ChatGPT).
10. **Nuevo disparador: el gesto de asistente del sistema** (elegir Lyra como asistente).

---

## 2. Arquitectura del paquete `lyra`

Todo el overlay vive en `android/app/src/main/kotlin/com/pokke/music/player/lyra/`. La regla es
que **el servicio no dibuja nada**: solo traduce estado de negocio a un `LyraSnapshot` y se lo
entrega a la vista. Eso permite razonar sobre la animación sin pensar en reproducción de música,
notificaciones o reconocimiento de voz.

| Archivo | Responsabilidad |
| --- | --- |
| `LyraSpring.kt` | Resorte amortiguado con solución cerrada + `LyraSpringSpec` + `LyraMotionProfile` |
| `LyraMotion.kt` | Tokens de Material 3 Expressive: springs espaciales/efectos, duraciones, curvas cúbicas, `LyraTransitionSpec` |
| `LyraShapes.kt` | Esquinas continuas (squircle) y puente metaball |
| `LyraGeometry.kt` | Geometría anclada al recorte de cámara; frames de cada estado |
| `LyraIslandController.kt` | Máquina de estados pura + escalera de prioridades de contenido |
| `LyraPainters.kt` | Todo el dibujo con `Canvas` |
| `LyraIslandView.kt` | La `View`: resortes, gestos, `Choreographer`, composición de capas |
| `LyraAccessibilityService.kt` | Disparador opcional por botón de encendido |
| `LyraVoiceInteractionService.kt` | Rol de asistente del sistema (`ROLE_ASSISTANT`) |

`LyraDynamicService.kt` (en `com/pokke/music/player/`) sigue siendo el `Service` de primer plano
que crea la ventana, escucha al reproductor y habla con Flutter por `MethodChannel`.

---

## 3. Sistema de movimiento (Fase A)

### 3.1 Por qué resortes y no `ValueAnimator`

Un `ValueAnimator` con `OvershootInterpolator` se ve bien una vez, pero se rompe en cuanto el
usuario interrumpe: si la isla está colapsando y el usuario vuelve a tocar, el animador arranca
desde cero y el movimiento "salta". Un resorte con velocidad conservada, en cambio, **frena y
da la vuelta**. Esa única propiedad es la que hace que el objeto parezca tener masa.

La implementación usa la solución cerrada del oscilador armónico amortiguado, no integración de
Euler. La consecuencia práctica es que un `step(dt)` es exacto para cualquier `dt`: el movimiento
es idéntico a 60, 90 o 120 Hz, y un frame perdido nunca desestabiliza el sistema. En un overlay
que compite por el presupuesto de frames con un reproductor de música, eso importa.

### 3.2 Asimetría: el truco de "líquido"

`LyraMotionProfile` no usa un único resorte para todo. Cada propiedad tiene su propia variante:

| Propiedad | Al expandir | Al colapsar |
| --- | --- | --- |
| Ancho | `response × 0.92` | `response × 1.04`, más amortiguado |
| Alto | `response × 1.08` | `response × 0.86`, más amortiguado |
| Posición | `response × 0.95` | igual |
| Burbuja | `response × 1.10` | igual |
| Contenido (entrada) | `response × 0.62`, ζ = 1 | — |
| Contenido (salida) | — | `response × 0.36`, ζ = 1 |

Al expandir, **el ancho lidera y el alto lo sigue**. Al colapsar, **el alto se retrae primero y
la píldora se estrecha después**. Ese desfase es exactamente lo que se lee como "líquido" en vez
de "una caja que creció". El contenido entra con un resorte críticamente amortiguado y más lento
que el contenedor, y sale mucho más rápido: nunca se ve texto recortado a medio aparecer.

### 3.3 Tokens de Material 3 Expressive

`LyraMotion.kt` expone los tokens oficiales del esquema de movimiento expresivo:

```kotlin
LyraMotion.FAST_SPATIAL       // (0.6, 800)
LyraMotion.DEFAULT_SPATIAL    // (0.6, 380)
LyraMotion.SLOW_SPATIAL       // (0.6, 200)
LyraMotion.FAST_EFFECTS       // (1.0, 3800)
LyraMotion.DEFAULT_EFFECTS    // (1.0, 1600)
LyraMotion.SLOW_EFFECTS       // (1.0, 800)
```

Los efectos tienen `dampingRatio = 1.0` (sin rebote) y son mucho más rápidos que los espaciales.
Esa separación es la regla central de Expressive: **lo que se mueve en el espacio rebota, lo que
cambia de opacidad o color no**.

También están las duraciones (`DurationMs.SHORT1` … `EXTRA_LONG4`) y las curvas cúbicas
`emphasized`, `emphasizedDecelerate`, `emphasizedAccelerate`, `standard`, `standardDecelerate`,
`standardAccelerate` y `linear`, con un evaluador `LyraCubicBezier` que resuelve `x → t` por
Newton-Raphson (8 iteraciones) y cae a bisección (20 iteraciones) si no converge.

`LyraTransitionSpec` agrupa un spring espacial, un spring de efectos, una duración de efectos y
una curva, con presets `EXPAND`, `COLLAPSE`, `MORPH`, `APPEAR`, `DISAPPEAR` y `DETENT`.

### 3.4 Perfiles de usuario

`LyraMotion.spatialForProfile(profile, reduceMotion)` traduce la preferencia `spring_profile`:

| Preferencia | Resorte |
| --- | --- |
| `calm` / `reduced` / `none` | `STANDARD_SPATIAL` |
| `snappy` / `fast` | `FAST_SPATIAL` |
| `soft` / `slow` | `SLOW_SPATIAL` |
| `elastic` / `bouncy` | rigidez 300, ζ = 0.42 |
| `expressive` (o desconocido) | `DEFAULT_SPATIAL` |

Con `reduceMotion` activo, **todo** cae a `LyraSpringSpec.Reduced` (respuesta 0.22, ζ = 1.0):
movimiento corto y lineal, sin rebote. Es lo que pide la accesibilidad del sistema y también lo
que respeta el interruptor propio de Lyra.

Cambiar el perfil en los ajustes **re-tunea los resortes en sitio** (`applyMotionProfile()`), así
que el usuario nota el cambio en la siguiente interacción sin reiniciar el overlay.

---

## 4. Estado expandido (Fase B)

### 4.1 El problema concreto

La versión anterior dibujaba la fila de transporte como cuatro glifos sueltos, todos del mismo
tamaño, sin fondo, alineados a mano. Sin contenedor, el ojo no sabe qué es un botón y qué es
decoración; y sin jerarquía, `play/pause` —la acción principal— pesa lo mismo que `prev`.

### 4.2 La solución

`drawMusicFull` ahora compone una tarjeta con capas explícitas:

1. **Cristal interior** (`drawInnerGlass`): un arco de luz en el borde superior (200° → 140°,
   blanco al 10 %) y un arco de sombra en el inferior (20° → 140°, negro al 22 %). Es lo que hace
   que la tarjeta parezca hundida en la pantalla en vez de pegada encima.
2. **Artwork de 56 dp** con un *bloom* de acento detrás: un círculo del color de la portada al
   22 % que ilumina la esquina. La tarjeta parece encendida por su propia carátula.
3. **Título 15 dp / artista 12.5 dp**, con elipsis medida y sin cortar palabras a la mitad.
4. **Mini waveform de 4 barras** anclada arriba a la derecha, que colapsa a cuatro guiones planos
   cuando la reproducción está en pausa. Es el comportamiento de iOS.
5. **Scrubber** con pista de 3.5 dp, pulgar de 4.2 dp y **tiempos en monoespaciada a 9 dp**:
   transcurrido a la izquierda y `-restante` a la derecha. Los tiempos en monoespaciada no bailan
   mientras el número cambia.
6. **Fila de transporte de 5 posiciones**: `-15 s`, anterior, **play/pause**, siguiente, `+15 s`.
   `step = 44 dp` y `cy = inset.bottom - 30 dp`.

El play/pause es **el único elemento relleno** de la fila: un disco de cristal de 21 dp de radio
(blanco al 13 %), con núcleo tintado de acento al 16 %, borde hairline al 22 % y el glifo al 52 %
del radio. Los demás son trazos. Esa diferencia de "relleno vs. trazo" es toda la jerarquía que
necesita la fila, y es exactamente lo que hace iOS.

`drawSkip` dibuja un arco circular con un hueco arriba, una punta de flecha y el número `15`
centrado en monoespaciada — se lee como "salta 15 segundos" sin texto adicional.

### 4.3 Cola de reproducción

`drawQueue` recibió el mismo tratamiento: cristal interior, una píldora de acento con el rótulo
`A CONTINUACIÓN`, chips numerados para el índice y la primera fila destacada. El número de filas
se calcula desde la altura disponible, así que nunca se dibuja texto fuera de la tarjeta.

---

## 5. El asistente dentro de la isla (Fase C)

### 5.1 Lo que se borró

Se eliminaron por completo `showAssistantWindow()` y `removeAssistantWindow()`, junto con
`assistantRoot`, `assistantStatus`, `assistantResponse` y `assistantWindowParams`. Ya no existe
una segunda ventana de overlay para el asistente.

### 5.2 Lo que se puso en su lugar

El asistente es ahora **un contenido más de la isla**, `LyraContent.ASSISTANT`, con su propia
fase:

```kotlin
enum class LyraAssistantPhase { IDLE, LISTENING, THINKING, SPEAKING, ANSWER }
```

`LyraAssistantInfo` lleva `phase`, `level` (0..1, nivel de micrófono) y `statusLabel`, más
`resolvedPhase()` y `resolvedLabel()`. Las etiquetas son `Lyra`, `Escuchando…`, `Buscando…`,
`Hablando…`, `Lyra`.

El servicio ya no escribe en `TextView`s: escribe `assistantInfo = LyraAssistantInfo(...)` y llama
a `render()`. Un único camino, un único estado.

### 5.3 El orbe de partículas

`drawAssistant` dibuja el equivalente al orbe de Siri de los vídeos de referencia: **10 puntos**
en un anillo, cada uno con su propio jitter de radio (`i % 3` → 0.78 / 1.0 / 0.88) y su propio
parpadeo, más un halo radial cacheado detrás (`RadialGradient` blanco → azulado → transparente,
reconstruido solo cuando cambia el radio).

La animación depende de la fase:

| Fase | `ringAmount` | Giro |
| --- | --- | --- |
| `IDLE` | 0.18 | lento |
| `LISTENING` | 0.62 + `level × 0.30` | medio |
| `THINKING` | 0.86 | rápido |
| `SPEAKING` | 0.70 + `sin(t) × 0.08` | medio |
| `ANSWER` | 0.30 | lento |

Con `ringAmount < 0.5` se dibuja además un punto semilla en el centro: el orbe **se abre** desde
un punto cuando empiezas a hablar y **se cierra** cuando termina. La respiración es
`1 + sin(t × 1.9) × 0.06`.

### 5.4 El aura perimetral

`LyraIslandView.drawAssistantAura` dibuja **4 trazos hairline concéntricos** alrededor de la
silueta de la isla, con alfa descendente (`0.15 / capa`). La velocidad y el tinte dependen de la
fase: violeta (168, 150, 255) al pensar, azul (196, 214, 255) al escuchar, verde-agua
(160, 236, 224) al hablar, gris-azul (214, 220, 240) en reposo. Se controla con el resorte
`sAura`, que va a 1 cuando el contenido es `ASSISTANT` y a 0 en cualquier otro caso.

### 5.5 Del micrófono a la isla

`startAssistantListening()` registra un `SpeechRecognizer` con `EXTRA_PARTIAL_RESULTS` y mapea
**cada** callback a una fase:

| Callback | Efecto |
| --- | --- |
| `onReadyForSpeech` | `LISTENING` · "Te escucho…" |
| `onBeginningOfSpeech` | `LISTENING` · "Escuchando…" |
| `onRmsChanged` | `level = ((rmsdB + 2) / 12).coerceIn(0, 1)` |
| `onEndOfSpeech` | `THINKING` · "Pensando…" |
| `onError` | `ANSWER` · "No te escuché" |
| `onPartialResults` | actualiza la transcripción |
| `onResults` | `THINKING` → `handleAssistantUtterance(text)` |

`onRmsChanged` se dispara decenas de veces por segundo. Volver a resolver el estado completo en
cada frame de audio sería un desperdicio, así que ese callback **empuja `assistantInfo` directo
a la vista** (`islandView?.assistant = assistantInfo`) y deja el `render()` completo para los
cambios de fase.

---

## 6. Separación líquida / metaball (Fase D)

Cuando hay música **y** temporizador, el controlador pasa a `LyraState.SPLIT` y la isla se parte
en dos: la píldora principal y una burbuja satélite.

La burbuja no aparece: **se despega**. El resorte `sDetach` (respuesta 0.42, ζ = 0.62) va de 0 a
1 y controla tres cosas a la vez:

1. **El cuello se afina.** `neckRadius = h × 0.22 × (1 - detach × 0.72)`; el `spread` del puente
   metaball crece con `0.5 + detach × 0.35`, así que la unión se estira antes de romperse.
2. **Se emiten gotitas.** Tres gotas viajan del borde de la isla a la burbuja con
   `p = ((t × 1.5) + i/3) % 1`, radio decreciente y alfa `sin(p × π) × 0.8 × energía`, donde
   `energía = sin(detach × π)`. Es decir: solo hay gotas **durante** el pinch-off.
3. **Ondas de eco.** Dos anillos concéntricos que se expanden desde la burbuja con
   `p = ((t × 0.55) + i × 0.5) % 1` y alfa `(1 - p) × 0.24 × detach`.

Y la burbuja **lleva contenido**: `LyraPainters.drawSatelliteBubble` dibuja un anillo de progreso
y la cuenta atrás en monoespaciada. Sin eso, despegar la burbuja sería decorativo.

Al colapsar, `sDetach` vuelve a 0 con un resorte más lento y más amortiguado (0.34, 0.8): la
burbuja se reabsorbe en la isla en vez de desaparecer.

---

## 7. Disparadores del asistente (Fase E)

Android **no expone el botón de encendido** a las apps normales. Hay exactamente dos caminos
legítimos, y Lyra implementa los dos.

### 7.1 Rol de asistente del sistema

`LyraVoiceInteractionService` + `LyraVoiceInteractionSessionService` declaran a Nali como
`VoiceInteractionService` con `supportsAssist="true"`. Cuando el sistema entrega una sesión,
`onShow()` **no abre una UI propia**: arranca `LyraDynamicService` con
`ACTION_OPEN_ASSISTANT` y se oculta inmediatamente. La isla hace el resto.

Para que el sistema enrute el gesto (mantener pulsado inicio / deslizar desde la esquina en
navegación por gestos, o el botón de asistente en algunas ROMs), el usuario tiene que conceder el
rol `ROLE_ASSISTANT` (API 29+). Eso se pide con `RoleManager.createRequestRoleIntent`, que muestra
el diálogo del sistema — no se puede conceder en silencio, por diseño.

En API < 29 no existe `RoleManager`, así que se abre `android.settings.VOICE_INPUT_SETTINGS` y el
usuario elige Nali como app de asistencia.

### 7.2 Botón de encendido (mejor esfuerzo)

`LyraAccessibilityService` pide `canRequestFilterKeyEvents="true"` e intercepta `KEYCODE_POWER`
cuando se mantiene ≥ 550 ms. En la mayoría de dispositivos el sistema consume ese evento antes de
que llegue a nadie; en algunos AOSP y ciertas ROMs sí llega. Por eso es **estrictamente opcional**
y la UI lo dice: si no funciona en tu teléfono, el camino correcto es el rol de asistente.

Ambos disparadores se activan desde la tarjeta **"Disparadores del asistente"** en los ajustes de
Lyra Dynamic, que además muestra en vivo si el rol está concedido y si el servicio de
accesibilidad está conectado.

---

## 8. Todos los ajustes conectados (Fase F)

Antes, varios ajustes se guardaban y nunca se leían. Ahora `readOptions()` los lee y
`applyAppearance()` los empuja a la vista y al pintor:

| Ajuste | Efecto real |
| --- | --- |
| `accent_color` | Sustituye el acento de la paleta de la portada; el secundario se deriva aclarando un 45 % |
| `glass_intensity` | Escala el sheen, el cristal interior y el bloom de acento (0.15 – 1.0) |
| `background_preset` | Tiñe el bloom: `midnight` blanco, `aurora` acento, `rose` rosa, `violet` violeta |
| `animation_style` | Estilo del visualizador: `spectrum` barras, `wave` trazo continuo, `pulse` envolvente compartida, `dots` partículas |
| `spring_profile` | Re-tunea todos los resortes en sitio |
| `reduce_motion` | Fuerza `LyraSpringSpec.Reduced` en todo |
| `corner_style` | Redondez de esquina (0 – 1) en la geometría |
| `idle_style` | `camera` / `pill` / `hidden` |
| `height_dp`, `width_dp`, `offset_x_dp`, `offset_y_dp` | Geometría |
| `haptics_enabled`, `glass_enabled`, `chromatic_enabled` | Ya conectados desde V1 |
| `assistant_power_button`, `assistant_nav_gesture` | Leídos por los servicios de disparo |

---

## 9. Verificación

El módulo Android completo es una app de Jetpack Compose con decenas de dependencias, así que
compilarlo entero en CI no es viable para validar solo el overlay. En su lugar, el paquete `lyra`
más `LyraDynamicService.kt`, `LyraNotificationListener.kt`, `LyraTimerReceiver.kt` y `Song.kt` se
compilan **aislados** contra `android.jar` (API 37.1) y un puñado de artefactos reales
(`androidx.core`, `androidx.palette`, `kotlinx-coroutines`, `okhttp`, `coil`), con stubs mínimos
para las clases de negocio pesadas (`PlayerController`, `PlaybackService`, `PokkeLyricsRepository`,
`KokoroConfig`).

Resultado de esta iteración:

```
kotlinc -classpath <android.jar + androidx + coroutines + okhttp + coil> -jvm-target 17
  lyra/*.kt LyraDynamicService.kt LyraNotificationListener.kt LyraTimerReceiver.kt Song.kt stubs/*.kt
→ 0 errores, 86 clases
```

---

## 10. Contrato con Flutter

El `MethodChannel('nali/lyra_dynamic')` **no se rompió**. Se añadieron métodos nuevos sin tocar
los existentes:

| Método | Devuelve | Para qué |
| --- | --- | --- |
| `hasAssistantRole` | `bool` | Saber si Nali ya es el asistente del sistema |
| `requestAssistantRole` | `void` | Pedir el rol (diálogo del sistema) |
| `isAccessibilityEnabled` | `bool` | Saber si el servicio de accesibilidad está conectado |
| `openAccessibilitySettings` | `void` | Abrir los ajustes de accesibilidad |
| `openAssistant` | `void` | Abrir el asistente dentro de la isla |
| `closeAssistant` | `void` | Cerrarlo |

`startOverlay` acepta cinco claves nuevas: `assistantPowerButton`, `assistantNavGesture`,
`reduceMotion`, `accentColor` (hex) y `glassIntensity` (0..1).

---

## 11. Lo que queda abierto

- El botón de encendido depende del OEM. No hay API pública; el rol de asistente es el camino
  fiable y es el que la UI recomienda.
- Los presets de animación importados (`.json`) todavía no se aplican al motor de movimiento;
  se guardan y se usan como metadatos.
- Los fondos personalizados se guardan pero aún no se dibujan detrás de la isla.

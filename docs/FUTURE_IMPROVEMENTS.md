# Futuras Mejoras — Balatro Dual Screen (Retroid Pocket Duo & Handhelds)

Este documento recoge mejoras de arquitectura, interfaz y experiencia de usuario detectadas al adaptar y probar el proyecto en el **Retroid Pocket Duo** (panel superior AMOLED 16:9 + panel inferior táctil AMOLED 4:3).

> **Ya resuelto en este fork:**
> - **Pipeline OpenGL ES Zero-Readback (`SurfaceView` + `EGLWindowSurface`):** `glBlitFramebuffer` directo en GPU desde el FBO de LÖVE a la pantalla secundaria sin `glReadPixels`, sin copias en CPU/JNI y sincronizado 1:1 a 60 / 120 FPS.
> - **Escalado dinámico por relación de aspecto (`DS.panel_w / DS.panel_h`):** encuadre adaptable para paneles 4:3, 1.15:1 y 16:9 en Tienda, Selección de Ciega, Cash Out, Sobres Jumbo/Mega y Menús superpuestos (con ajuste automático de ancho y altura máxima).
> - Selección táctil de **Tarots, Consumibles, Tienda y Sobres (Booster Packs)** en compilaciones base de Mac App Store (`PROD_mobile`) y escritorio.
> - Eliminación de arrastres fantasma en la pantalla inferior y prioridad táctil para botones flotantes (`USE` / `SELECT` / `BUY`).
> - **Navegación determinista con cruceta (D-pad) y stick** entre Mano ↔ Sobres ↔ Consumibles ↔ Jokers (incluyendo traducción de flechas de teclado Android y eliminación del punto muerto de 45°).
> - **Reencuadre automático de cuadros de información (`h_popup` / `d_popup`)** y ajuste de márgenes en sobres para que ningún texto se recorte en pantallas 4:3.
> - **Íconos de alerta (`!`)** sincronizados con la pantalla inferior en Menú Principal y Colección.
> - **Optimizaciones para Retroid Pocket Duo:** vibración háptica nativa, sincronización de refresco **60 Hz / 120 Hz**, ocultación automática de LEDs ausentes, exclusión de gestos laterales en Android 16 e intercambio de glifos **A/B estilo Retro/Switch**.

---

## 1. Interfaz y Usabilidad en Pantalla Inferior (4:3)

### 2.1 Consulta de `Run Info` (Manos de Póker) y `Peek Deck` en la pantalla inferior
- **Estado actual:** Durante una partida (`G.STAGE == G.STAGES.RUN`), todos los `G.OVERLAY_MENU` (*Run Info*, *Blinds*, *View Deck*) se abren en la pantalla superior para no ocultar tu mano abajo.
- **Mejora propuesta:** Añadir una opción en *Settings → Dual Screen* (o un botón táctil rápido en la esquina del panel inferior) para abrir **Vista del Mazo** y **Niveles de Manos de Póker** en la pantalla táctil inferior, permitiendo tocar palos/cartas con los pulgares mientras sigues viendo tus Jokers arriba.

### 2.2 Gestos táctiles rápidos (*Swipe-to-Play* / *Swipe-to-Discard* / Zona de Venta)
- **Estado actual:** Jugar o descartar por pantalla táctil requiere tocar los botones `Play Hand` / `Discard`, y vender un consumible requiere tocarlo y pulsar `SELL`.
- **Mejora propuesta:**
  - Gesto opcional de **deslizar hacia arriba** con dos dedos (o lanzar las cartas seleccionadas hacia el borde superior del panel 2) para jugar la mano visualmente "hacia" la pantalla superior.
  - Mostrar una **zona de venta rápida (`SELL $X`)** al mantener arrastrado un consumible o Joker en pantalla táctil.

### 2.3 Modo zurdo y personalización de la barra superior del panel 2
- **Estado actual:** Cuando activas *Hand score* y *Consumables* en la pantalla 2, el marcador va fijo a la izquierda y los consumibles a la derecha.
- **Mejora propuesta:**
  - Opción para **invertir izquierda/derecha** (modo zurdo).
  - Indicador compacto opcional con **Manos restantes, Descartes restantes y Dinero (`$`)** en el hueco central de la banda superior para no tener que desviar la vista al panel lateral de arriba antes de cada jugada.

---

## 3. Controles, Háptica y Hardware Clamshell

### 3.1 Perfiles hápticos expresivos (`VibrationEffect.createWaveform`)
- **Estado actual:** `haptics.lua` emite pulsos cortos (`createOneShot`) al tocar controles, jugar/descartar y en impulsos de `G.VIBRATION`.
- **Mejora propuesta:** Diseñar patrones hápticos diferenciados (con selector de intensidad *Suave / Media / Fuerte*):
  - Rampa ascendente en cadenas de multiplicadores (*retriggers*).
  - Pulso grave al entrar el marcador en llamas (*score on fire*) o derrotar una *Boss Blind*.

### 3.2 Atajo rápido con gatillos (`L2` / `R2`) para alternar foco entre pantallas
- **Estado actual:** Subir y bajar entre Mano, Consumibles y Jokers funciona mediante cruceta/stick (`UP` / `DOWN`).
- **Mejora propuesta:** Permitir usar un atajo opcional (por ejemplo mantener `L2` para previsualizar el mazo abajo o pulsar `R3` para saltar directo a Jokers y volver a la misma carta de la mano).

### 3.3 Gestión inteligente al cerrar la tapa (*Clamshell Hall Sensor*)
- **Estado actual:** Depende del ciclo estándar `onPause` / `onWindowFocusChanged` de Android al apagar las pantallas.
- **Mejora propuesta:** Silenciar instantáneamente el motor de audio OpenAL y congelar el bucle de renderizado de ambos paneles en cuanto se detecte el cierre de tapa (`Display.STATE_OFF`), evitando cualquier pico de audio o drenaje residual en reposo.

---

## 4. Distribución y Mantenimiento del Fork

### 4.1 Compilación automática en GitHub Actions (`--release`)
- **Estado actual:** El APK se compila localmente con `tools/build.py`.
- **Mejora propuesta:** Añadir un workflow `.github/workflows/release.yml` que ejecute `python3 tools/check_guards.py` en cada commit y publique automáticamente en *GitHub Releases* el APK limpio (`python3 tools/build.py --release`, libre de código o recursos de Balatro) listo para instalar y ensamblar en cualquier consola Android de doble pantalla.

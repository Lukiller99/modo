# Modo

[English](README.md) · **Español**

Cambia tu Mac entre **modos** (trabajo, juegos, estudio…): cierra lo que sobra, abre lo que toca y deja la memoria libre. Vive en la barra de menú, con monitor del sistema, temperaturas, control del ventilador, limpieza de disco y un asistente de IA opcional que te ayuda a crear modos.

Gratis y de código abierto. Si te sirve y quieres darme un café, abajo está el enlace ☕

![Dashboard](docs/screenshots/es/dashboard.png)

> **Idioma:** la app se muestra sola en español o en inglés según el idioma de tu Mac (cualquier idioma que no sea español usa inglés). Se aceptan pull requests con más traducciones.

## Qué hace

- **Modos:** cada modo es una lista de apps que se quedan, apps y páginas que se abren, comandos opcionales al entrar o salir, y si el Mac se queda despierto o silencia el sonido. Antes de aplicar uno, Modo te muestra qué va a cerrar y solo actúa si confirmas.
- **Detener y reabrir:** un botón devuelve el Mac a como estaba y reabre las apps que se cerraron.
- **Widgets en la barra de menú:** CPU, RAM, GPU, disco, red, temperaturas y consumo, cada uno con su panel. Se activan, ordenan o quitan a gusto. Puedes cambiar el diseño, el espacio, el color de los números (uno para todos o uno por widget), la tipografía y el tamaño.
- **Ventilador:** *Automático*, o tu propia *Curva*: arrastra cinco puntos en una gráfica para elegir a qué velocidad gira el ventilador a cada temperatura (con ajustes rápidos; por seguridad, si el punto más caliente del chip llega a 100°, el ventilador va al máximo).
- **Limpiar disco:** cachés, papelera y residuos de apps borradas; lo que no es caché solo se informa. El panel de Disco muestra en qué se va el espacio con las mismas categorías que Ajustes → Almacenamiento (aproximadas: macOS usa su propio índice y Modo suma carpetas).
- **Cerrar procesos pesados:** en el panel de RAM, al tocar un proceso aparecen **Cerrar** y **Forzar**. Cierra la app dueña, no un trozo; no deja cerrar procesos de macOS, de otros usuarios, Finder, Modo ni Claude. La lista de CPU es solo de lectura.
- **Asistente de IA (opcional):** describes un modo y te prepara un borrador, o edita y sugiere mejoras de uno que ya tienes. Mira más abajo.
- **Panel de control:** dashboard con tarjetas en vivo y el detalle del Mac, modos, apariencia y permisos. ⌘1…⌘7 cambian de sección y ⌘N crea un modo.

| | |
|---|---|
| ![Widgets](docs/screenshots/es/widgets.png) | ![Apariencia](docs/screenshots/es/appearance.png) |

La barra de menú con distintos estilos (color, tipografía y tamaño):

![Estilos de la barra de menú](docs/screenshots/es/menubar-styles.png)

## Modos: ¿para qué sirven?

Tu Mac necesita cosas distintas según el momento: en una videollamada quieres casi todo cerrado, para programar quieres tu editor y Docker, para jugar quieres toda la memoria libre. Un **modo** es esa configuración guardada con un nombre. Cambias desde la barra de menú y Modo cierra lo que no necesitas, abre lo que sí y, al terminar, **Detener y reabrir** lo deja todo como estaba.

En el editor eliges qué **se queda abierto** (todo lo demás se cierra), qué **se abre**, páginas web que abrir y opciones como mantener el Mac despierto o silenciar el sonido:

![Editor de modos](docs/screenshots/es/mode-editor.png)

Antes de aplicar un modo, Modo te muestra qué va a cerrar y solo actúa si confirmas.

## Instalar

1. Descarga `Modo-x.y.dmg` desde [Releases](../../releases).
2. Abre el `.dmg` y arrastra **Modo** a **Aplicaciones**.
3. Ábrelo: aparece un rayo en la barra de menú. La primera vez te guía por los permisos.

Requiere **macOS 15 o superior** y un Mac con **Apple Silicon**.

> **Estado:** hecho y probado por una sola persona, en un Mac mini M-series. Las temperaturas y el ventilador usan interfaces internas de macOS que Apple no documenta: en otros equipos o tras una actualización de macOS algunas lecturas pueden no aparecer o dejar de funcionar. Úsalo con ese criterio y abre un *issue* si algo falla.

## Permisos (todos opcionales según lo que uses)

| Permiso | Para qué |
|---|---|
| Automatización | Cerrar y abrir apps al cambiar de modo |
| Acceso total al disco | Vaciar la Papelera y limpiar residuos de apps borradas |
| Control del ventilador | Cambiar la velocidad del ventilador (pide la contraseña **una sola vez**) |

### Qué instala el control del ventilador (y cómo quitarlo)

Para cambiar la velocidad del ventilador hace falta ser administrador. Si pulsas **Activar** en Permisos (te pide la contraseña **una sola vez**), Modo instala:

- `/usr/local/libexec/modo-fan`: una copia de su propio programa, propiedad de root, para que nadie sin permisos pueda cambiar lo que se ejecuta como administrador.
- `/etc/sudoers.d/modo-fan`: una regla que deja a **tu usuario** ejecutar **solo esa orden** sin contraseña. El archivo se valida con `visudo` antes de instalarse.

Esa orden solo sabe hacer dos cosas: volver a *Automático* o fijar una velocidad **dentro del rango que declara el propio ventilador** (si le pides otra, la rechaza). Si no lo activas, Modo te pide la contraseña cada vez que cambias la velocidad. Se quita con el botón **Desactivar** del panel de Permisos, que borra los dos archivos. Puedes leer el código en `Sources/Modo/Fans.swift`.

Leer CPU, RAM, GPU, disco, red y temperaturas no necesita ningún permiso.

## Asistente de IA (opcional)

En el panel de control → **Asistente** describes lo que quieres («un modo para grabar vídeo») y Modo prepara un **borrador** que tú revisas en el editor. También puedes elegir un modo existente y pedir un cambio o **Sugerir mejoras**, o pulsar **Ideas** para que proponga modos nuevos según tus apps instaladas. **Nada se guarda ni se aplica hasta que pulses Guardar.**

**1. Descríbelo** con tus palabras, o pulsa **Ideas** para ver sugerencias según las apps que tienes:

![Asistente: petición e ideas](docs/screenshots/es/assistant-ideas.png)

**2. Revisa el borrador.** El asistente rellena el editor y te cuenta qué decidió. Cambia lo que quieras; no se guarda nada hasta que pulses **Guardar**:

![Borrador preparado por el asistente](docs/screenshots/es/assistant-draft.png)

Elige con qué piensa:

| Opción | Cómo se conecta |
|---|---|
| Claude (suscripción) | Usa el comando `claude` de Claude Code, que ya tiene tu sesión. Se llama **sin herramientas**: solo devuelve texto. |
| ChatGPT (suscripción) | Usa el comando `codex` (Codex CLI) en modo de solo lectura. |
| Claude (API) / GPT (API) | Con tu clave de API, guardada en el **Llavero de macOS** (nunca en un archivo). Se paga por uso. |
| Modelo local | Usa tu Ollama en `127.0.0.1`. No sale nada de tu Mac. |

**Qué se envía:** tu petición, los nombres de las apps instaladas, los nombres de los servicios de launchd que ve Modo (para escribir bien `launchctl start …`) y los nombres de tus modos. Nada más: ni archivos, ni contenido de tus apps, ni tu usuario. Con la opción local no sale nada del Mac.

**Qué puede y qué no:** el asistente solo propone. Se descartan las apps que no existan. Puede rellenar los comandos de Terminal opcionales de «Al entrar / Al salir» (por ejemplo `launchctl start …` para levantar un servicio), pero **solo se ejecutan si pulsas Guardar** y aparecen en el editor para que los leas. Como red de seguridad básica, Modo descarta los comandos que usan `sudo`, `rm -r`/`-f`, descargan de internet, tocan discos, apagan o reinician el Mac, o arrancan un servicio que no existe. Ese filtro no es una garantía: es un modelo de lenguaje y puede equivocarse o ser demasiado atrevido, así que lee siempre el borrador (y su nota) antes de guardar.

> Probado con Claude por suscripción. Codex, las APIs de Claude y OpenAI y Ollama están implementados pero tienen poco uso real; si alguno falla, el error se muestra en pantalla y puedes abrir un *issue*.

## Privacidad

- **Sin telemetría, sin cuentas, sin actualizaciones automáticas.** Lo único que Modo envía a internet es lo que usa el asistente si lo activas (arriba) y solo al pulsar sus botones.
- Todo lo demás (monitor, modos, limpieza, disco) ocurre en tu Mac.
- Sus datos viven en `~/Library/Application Support/Modo`.

## Tus modos

Crea y edita modos desde la app (panel de control → Modos). Se guardan en:

```
~/Library/Application Support/Modo/profiles/custom/
```

Las apps que **nunca** se cierran (además de Finder y Modo, que siempre se quedan) van en `~/Library/Application Support/Modo/keep.txt`, una por línea.

En el editor hay una sección **Avanzado** con dos campos, *Al entrar* y *Al salir*, para ejecutar tus propios comandos de Terminal. Cada comando va en su propia fila: añade uno con **Añadir comando** y quítalo con la **x** (por ejemplo `xcrun simctl shutdown all`, y en la fila siguiente `ollama stop llama3.2`).

Un modo también se puede escribir a mano:

```zsh
DESC="Estudio: solo lo necesario"
OPEN=("Notes" "Safari")
KEEP=("Spotify")          # apps que este modo no cierra
SERVICES_OFF=()           # servicios de launchd que se apagan
KEEP_AWAKE=1
```

Desde la terminal: `Modo.app/Contents/Resources/engine/modo list`, `modo <modo> --dry-run`, `modo stop`.

> ⚠️ Cerrar apps puede perder trabajo sin guardar. Modo pide cerrar con normalidad y solo fuerza el cierre si lo pides (`--hard`). Revisa siempre la lista que te muestra antes de confirmar.

## Desinstalar

1. En Modo: Permisos → **Desactivar** (quita el ayudante del ventilador) y General → desactiva el arranque automático.
2. Arrastra `Modo.app` a la papelera.
3. Opcional: borra `~/Library/Application Support/Modo`.

## Compilar desde el código

```bash
./build-app.sh     # Modo.app
./make-dmg.sh      # Modo-x.y.dmg
```

Necesitas Xcode (o las Command Line Tools) con Swift 6. Para publicar un `.dmg` que cualquiera abra sin avisos hace falta un certificado *Developer ID Application* y notarizar; los pasos están al principio de `make-dmg.sh`.

## Avisos

- Modo **no está afiliado** a Apple, Anthropic ni OpenAI. Los nombres se usan solo para describir con qué puede conectarse.
- El software se ofrece **tal cual**, sin garantía (ver [LICENSE](LICENSE)). Cerrar apps, forzar procesos y mover el ventilador son acciones reales sobre tu Mac.

## Apoyar el proyecto

Modo es gratis. Si te ahorra tiempo y quieres invitarme un café: **[ko-fi.com/andersonlucero](https://ko-fi.com/andersonlucero)**

## Licencia

[MIT](LICENSE)

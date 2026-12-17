# Modo

Cambia tu Mac entre **modos** (trabajo, juegos, estudio…): cierra lo que sobra, abre lo que toca y deja la memoria libre. Vive en la barra de menú, con monitor del sistema, temperaturas, control del ventilador y limpieza de disco.

Gratis y de código abierto. Si te sirve y quieres darme un café, abajo está el enlace ☕

## Qué hace

- **Modos:** cada modo es una lista de apps que se cierran, apps que se abren, servicios que se encienden o apagan, y si el Mac se queda despierto. Antes de aplicar uno, Modo te muestra qué va a cerrar y solo actúa si confirmas.
- **Detener y reabrir:** un botón devuelve el Mac a como estaba y reabre las apps que se cerraron.
- **Widgets en la barra de menú:** CPU, RAM, GPU, disco, temperaturas y consumo, cada uno con su panel. Se activan, ordenan o quitan a gusto.
- **Ventilador:** perfil *Automático* o *Freeze* (mantiene el chip lo más frío posible, o solo cuando hay carga alta).
- **Limpiar disco:** cachés, papelera y residuos de apps borradas; lo que no es caché solo se informa.
- **Panel de control:** dashboard con el detalle del Mac, modos, apariencia y permisos.

## Instalar

1. Descarga `Modo-x.y.dmg` desde [Releases](../../releases).
2. Abre el `.dmg` y arrastra **Modo** a **Aplicaciones**.
3. Ábrelo: aparece un rayo en la barra de menú. La primera vez te guía por los permisos.

Requiere **macOS 15 o superior** y un Mac con **Apple Silicon**. Las temperaturas y el ventilador se probaron en un Mac mini M-series; en otros equipos algunas lecturas pueden no aparecer.

## Permisos (todos opcionales según lo que uses)

| Permiso | Para qué |
|---|---|
| Automatización | Cerrar y abrir apps al cambiar de modo |
| Acceso total al disco | Vaciar la Papelera y limpiar residuos de apps borradas |
| Control del ventilador | Cambiar la velocidad del ventilador (pide la contraseña **una sola vez**) |

El control del ventilador instala un ayudante en `/usr/local/libexec/modo-fan` y una regla en `/etc/sudoers.d/modo-fan` limitada a esa única orden. Solo puede mover el ventilador dentro de su rango. Se quita con el botón **Desactivar** del panel de Permisos.

Leer CPU, RAM, GPU, disco y temperaturas no necesita ningún permiso.

## Tus modos

Crea y edita modos desde la app (panel de control → Modos). Se guardan en:

```
~/Library/Application Support/Modo/profiles/custom/
```

Las apps que **nunca** se cierran (además de Finder y Modo) van en `~/Library/Application Support/Modo/keep.txt`, una por línea.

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

## Apoyar el proyecto

Modo es gratis. Si te ahorra tiempo y quieres invitarme un café: **[AÑADE AQUÍ TU ENLACE]**

## Licencia

[MIT](LICENSE)

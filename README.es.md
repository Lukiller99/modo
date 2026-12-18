# Modo

[English](README.md) · **Español**

### Tu Mac, listo para lo que venga. De un clic.

¿Trabajando, jugando, estudiando, en una videollamada? **Modo** vive en tu barra de menú y deja tu Mac a punto: cierra lo que no necesitas, abre lo que sí y libera memoria. Además vigila la salud de tu Mac en tiempo real y te deja **dibujar tu propia curva del ventilador** para que sea tan silencioso o tan fresco como quieras.

**[⬇️ Descargar Modo](../../releases/latest)** · Gratis · Código abierto · Sin cuentas, sin rastreo

![Dashboard](docs/screenshots/es/dashboard.png)

---

## ⚡ Un clic, un Mac listo para el momento

Tu Mac necesita cosas distintas según la hora. En una videollamada quieres casi todo cerrado. Para programar, tu editor y Docker. Para jugar, toda la memoria libre. Un **modo** es esa configuración guardada con un nombre.

- **Cambia desde la barra de menú** y Modo cierra las apps que no necesitas y abre las que sí, además de las páginas web que quieras.
- **Nada ocurre por sorpresa:** antes de aplicar un modo, Modo te enseña lo que va a cerrar y espera tu visto bueno.
- **De vuelta a la normalidad en un toque:** *Detener y reabrir* deja tu Mac como estaba y reabre lo que se cerró.
- **Mantén el Mac despierto, ponlo en silencio o ejecuta tus propios comandos** al entrar o salir de un modo.

![Editor de modos](docs/screenshots/es/mode-editor.png)

## 🌀 Dibuja tu propia curva del ventilador

Silencio mientras trabajas, fresco mientras juegas. En vez de un interruptor de «más fresco, más ruido», **tú decides a qué velocidad gira el ventilador en cada temperatura**:

- **Arrastra cinco puntos** en una gráfica y listo. Una marca te enseña dónde está tu Mac en este momento.
- **Ajustes de un toque:** *Silencioso*, *Equilibrado* y *Frío*.
- **Automático cuando está fresco:** por debajo del primer punto, tu Mac lleva el ventilador solo. La curva entra únicamente cuando se calienta.
- **Seguridad incluida:** si el punto más caliente del chip se pasa de calor, el ventilador va a toda velocidad, diga lo que diga la curva.

<p align="center"><img src="docs/screenshots/es/fan-curve.png" alt="Curva del ventilador" width="380"></p>

## 📊 El pulso de tu Mac, siempre en la barra de menú

CPU, memoria, gráficos, disco, velocidad de red, temperatura y consumo, cada uno un pequeño widget con su propio panel al hacer clic. Activa solo lo que quieras, ponlos en el orden que prefieras y **hazlos tuyos**: colores, tipografías, tamaños y espaciado, un estilo para todos o uno por widget.

![Estilos de la barra de menú](docs/screenshots/es/menubar-styles.png)

| | |
|---|---|
| ![Widgets](docs/screenshots/es/widgets.png) | ![Apariencia](docs/screenshots/es/appearance.png) |

El **dashboard** lo junta todo: tarjetas en vivo, detalles de tu Mac y tus modos en un solo lugar. ⌘1…⌘7 saltan entre secciones y ⌘N crea un modo.

## 🤖 Un asistente que arma tus modos (opcional)

¿No tienes ganas de configurarlo todo a mano? Cuéntale a Modo lo que necesitas, *«un modo para grabar video»*, y te prepara un borrador. O pulsa **Ideas** y deja que te sugiera modos según las apps que ya tienes.

| 1. Descríbelo o pide ideas | 2. Revisa el borrador |
|---|---|
| ![Asistente: petición e ideas](docs/screenshots/es/assistant-ideas.png) | ![Borrador preparado por el asistente](docs/screenshots/es/assistant-draft.png) |

El asistente solo **propone**: nada se guarda ni se aplica hasta que pulses **Guardar**. Funciona con tu suscripción de **Claude** o **ChatGPT**, con tu propia clave de API o con un **modelo local** con el que nada sale de tu Mac.

## 🧹 Y algunas cosas más que te van a gustar

- **Libera espacio en disco:** limpia cachés, la Papelera y restos de apps borradas. Lo que no es caché solo se avisa, nunca se toca. El panel Disco te muestra a dónde se va tu espacio.
- **Cierra las apps pesadas en un toque:** abre el panel de RAM, toca lo que se come tu memoria y elige **Cerrar** o **Forzar**.
- **En tu idioma:** español o inglés, automáticamente, según tu Mac.

## Hecho para no estorbar

- **Gratis y de código abierto** (MIT).
- **Privado:** sin cuentas, sin telemetría, sin actualizaciones automáticas. Todo ocurre en tu Mac. Lo único que sale a internet es lo que necesita el asistente, si lo activas, y solo cuando pulsas sus botones.
- **Ligero:** una pequeña app de barra de menú que espera tranquila hasta que la necesites.

---

## Instalar

1. Descarga el último `Modo-x.y.dmg` desde [Releases](../../releases/latest).
2. Ábrelo y arrastra **Modo** a **Aplicaciones**.
3. Ábrelo: aparece un rayo en la barra de menú. La primera vez te guía por los permisos.

Requiere **macOS 15 o superior** y un Mac con **Apple Silicon**.

## Permisos (todos opcionales, según lo que uses)

| Permiso | Para qué |
|---|---|
| Automatización | Cerrar y abrir apps al cambiar de modo |
| Acceso total al disco | Vaciar la Papelera y limpiar restos de apps borradas |
| Control del ventilador | Usar la curva del ventilador (pide tu contraseña **una sola vez**) |

El control del ventilador instala un pequeño ayudante que solo puede hacer dos cosas: devolverle el ventilador a tu Mac, o fijar una velocidad dentro del rango que el propio ventilador indica. Puedes quitarlo cuando quieras desde el panel Permisos. Leer CPU, memoria, gráficos, disco, red y temperaturas no necesita ningún permiso.

## Bueno saber

- **Hecho por una sola persona** y probado en un Mac mini con chip M. Las temperaturas y el ventilador dependen de partes de macOS que Apple no documenta, así que en otros Mac, o tras una actualización de macOS, puede que algunas lecturas no aparezcan. Si algo falla, abre un *issue*.
- **Cerrar apps puede hacer perder trabajo sin guardar.** Modo pide a las apps que se cierren normalmente y solo las fuerza si lo pides. Revisa siempre la lista que te enseña antes de confirmar.
- **El asistente es una IA y puede equivocarse.** Solo envía tu petición y los nombres de tus apps, servicios y modos, nunca archivos ni contenido. Filtra comandos arriesgados (como `sudo` o borrar archivos) y no se ejecuta nada hasta que pulses Guardar, pero lee el borrador antes de guardar.
- Probado con Claude mediante suscripción; las demás opciones están implementadas pero casi no se han usado en la práctica.

## Desinstalar

1. En Modo: Permisos → **Desactivar** (quita el ayudante del ventilador) y General → desactiva el inicio al abrir sesión.
2. Arrastra `Modo.app` a la Papelera.
3. Opcional: borra `~/Library/Application Support/Modo` (tus modos y ajustes).

## Para desarrolladores

```bash
./build-app.sh     # Modo.app
./make-dmg.sh      # Modo-x.y.dmg
```

Necesitas Xcode (o las Command Line Tools) con Swift 6. Los pasos para firmar y notarizar un `.dmg` están al principio de `make-dmg.sh`. Los pull requests son bienvenidos, también las traducciones. Para avisar de un problema de seguridad, mira [SECURITY.md](SECURITY.md).

## Avisos

- Modo **no está afiliado** a Apple, Anthropic ni OpenAI. Los nombres se usan solo para describir a qué se puede conectar.
- El software se ofrece **tal cual**, sin garantía (mira [LICENSE](LICENSE)). Cerrar apps, forzar procesos y mover el ventilador son acciones reales sobre tu Mac.

## Apoya el proyecto ☕

Modo es gratis. Si te ahorra tiempo y quieres invitarme un café: **[ko-fi.com/andersonlucero](https://ko-fi.com/andersonlucero)**

## Licencia

[MIT](LICENSE)

# Security policy / Política de seguridad

## English

Modo can close apps, run optional Terminal commands you write, and (only if you turn it on) set the fan speed through a small helper. That makes security reports important to me.

**Please report vulnerabilities privately**, not in a public issue: go to the **Security** tab of this repository → **Report a vulnerability**. I'll answer as soon as I can; this is a one-person project, so please be patient.

Things I consider in scope: the fan-control helper and its `sudoers` entry (`Sources/Modo/Fans.swift`), anything that makes Modo run a command you didn't write or confirm (including the AI assistant), and anything that leaks data off your Mac.

Only the latest release is supported.

**Never paste in an issue:** API keys, passwords, your Mac's serial number or any personal data.

## Español

Modo puede cerrar apps, ejecutar comandos de Terminal opcionales que tú escribes y (solo si lo activas) cambiar la velocidad del ventilador con un pequeño ayudante. Por eso los reportes de seguridad me importan.

**Reporta las vulnerabilidades en privado**, no en un issue público: pestaña **Security** del repositorio → **Report a vulnerability**. Respondo en cuanto puedo; es un proyecto de una sola persona.

Lo que considero relevante: el ayudante del ventilador y su entrada de `sudoers` (`Sources/Modo/Fans.swift`), cualquier cosa que haga que Modo ejecute un comando que tú no escribiste ni confirmaste (incluido el asistente de IA) y cualquier fuga de datos fuera de tu Mac.

Solo se mantiene la última versión publicada.

**Nunca pegues en un issue:** claves de API, contraseñas, el número de serie de tu Mac ni datos personales.

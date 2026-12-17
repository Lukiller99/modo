DESC="Game mode: cierra todo lo que sobra para dejar la memoria libre al juego"
SHUTDOWN_SIMS=1
KEEP_AWAKE=1
# Si usas Ollama (IA local), descarga los modelos de la memoria
on_start() { for m in $(ollama ps 2>/dev/null | awk 'NR>1{print $1}'); do ollama stop "$m" >/dev/null 2>&1; done; }

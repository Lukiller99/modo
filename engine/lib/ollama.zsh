# Ollama afinado para modelos locales (se activa desde el editor de modos).
(( $+functions[t] )) || { source "${ROOT:-${0:A:h:h}}/lib/i18n.zsh" 2>/dev/null || t() { print -rn -- "$1" } }
_ollama_pid="${DATA:-$ROOT}/.ollama.pid"
_ollama_log="$HOME/Library/Logs/modo-ollama.log"

# $1 = modelo a precargar, $2 = contexto
ollama_boost() {
  local model="$1" ctx="${2:-16384}"
  echo "  $(t "Reiniciando Ollama con ajustes de rendimiento…")"
  pkill -x ollama 2>/dev/null; sleep 1
  # Flash attention + KV cache q8: ~la mitad de RAM de contexto. NUM_PARALLEL/MAX_LOADED=1: toda la RAM a una petición.
  OLLAMA_FLASH_ATTENTION=1 OLLAMA_KV_CACHE_TYPE=q8_0 OLLAMA_KEEP_ALIVE=-1 \
  OLLAMA_NUM_PARALLEL=1 OLLAMA_MAX_LOADED_MODELS=1 OLLAMA_CONTEXT_LENGTH="$ctx" \
    nohup ollama serve >"$_ollama_log" 2>&1 &
  echo $! > "$_ollama_pid"; disown
  local i; for i in {1..20}; do curl -sf localhost:11434/api/version >/dev/null && break; sleep 0.5; done
  echo "  Precargando $model en memoria…"
  curl -s localhost:11434/api/generate -d "{\"model\":\"$model\",\"prompt\":\"\",\"keep_alive\":-1}" >/dev/null \
    && echo "  ✔ $model listo (ctx $ctx)" \
    || echo "  ✖ $(t "no pude cargar") $model ($(t "¿existe? mira 'ollama list'"))"
  local lim; lim=$(sysctl -n iogpu.wired_limit_mb 2>/dev/null)
  [[ "$lim" == "0" ]] && echo "  ⚠ Límite de GPU por defecto (~16 GB). Para modelos grandes: sudo sysctl iogpu.wired_limit_mb=20480"
}

ollama_restore() {
  echo "  $(t "Descargando modelos y restaurando Ollama normal…")"
  ollama stop "$1" >/dev/null 2>&1
  pkill -x ollama 2>/dev/null; sleep 1
  rm -f "$_ollama_pid"
  nohup ollama serve >/dev/null 2>&1 & disown
}

# lib/clean.zsh — disk audit and cleaning for `modo clean`.
# It only deletes things that regenerate on their own (caches, old logs, temporary builds).
# What is NOT cache (AI models, Docker images, simulator data, downloads, Steam…) is only reported, never deleted.
# Functions it uses from the main script: running_apps, c_* colors.

# The graphical app starts with a minimal PATH: we add where docker, uv, etc. usually live.
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"

CL_AGE=7   # days: the most recent logs are kept

CL_AUTO=(appcaches logs npm brew uv xcode docker leftovers)   # they are cleaned with `modo clean run auto`
CL_OPTIN=(trash)                                    # permanent deletion: only if asked for by name

human() { awk -v b="${1:-0}" 'BEGIN{ split("B KB MB GB TB",u," "); i=1; while(b>=1024&&i<5){b/=1024;i++}; printf((i<3?"%.0f %s":"%.1f %s"), b, u[i]) }'; }
dirbytes() { local k; [[ -e "$1" ]] || { print 0; return }; k=$(du -sk "$1" 2>/dev/null | tail -1 | cut -f1); print $(( ${k:-0} * 1024 )) }
dsize() { awk -v v="$1" 'BEGIN{ n=v+0; u=v; sub(/^[0-9.]+/,"",u); m=1; if(u=="kB"||u=="KB")m=1e3; else if(u=="MB")m=1e6; else if(u=="GB")m=1e9; else if(u=="TB")m=1e12; printf "%d", n*m }'; }

# Empty a folder's contents (not the folder). Only inside $HOME, never a symbolic link.
wipe_contents() {
  local d="$1"
  [[ -n "$d" && "$d" == "$HOME/"?* && "$d" != *..* && -d "$d" && ! -L "$d" ]] || return 0
  find "$d" -mindepth 1 -delete 2>/dev/null
  return 0
}

# Folders in ~/Library/Caches that can be cleaned: not Apple's, not those of open apps, not Homebrew (handled separately) nor Claude/Modo.
cache_dirs() {
  local base="$HOME/Library/Caches" d name low
  local -a open_ids open_names
  open_ids=(${(L)${(f)"$(running_apps | cut -f1)"}}); open_names=(${(L)${(f)"$(running_apps | cut -f2)"}})
  for d in "$base"/*(N/); do
    name="${d:t}"; low="${(L)name}"
    [[ -L "$d" ]] && continue
    [[ "$low" == com.apple.* || "$low" == *claude* || "$low" == *modo* || "$low" == homebrew ]] && continue
    (( ${open_ids[(Ie)$low]} || ${open_names[(Ie)$low]} )) && continue
    print -r -- "$d"
  done
}

# ── Leftovers of already-deleted apps ───────────────────────────────────────
# When an app is dragged to the Trash its data stays in ~/Library. We detect it by the app's identifier
# (com.company.app) and MOVE IT TO THE TRASH (it isn't deleted: it can be recovered).
# Conservative on purpose: if there is ONE installed or open app from the same company (com.google.*, etc.),
# or Spotlight knows that identifier, or it was touched in the last 2 days, it is left alone.
LO_DIRS=("Application Support" "Preferences" "Containers" "Group Containers" "Saved Application State" "HTTPStorages" "WebKit" "Application Scripts")
LO_CACHE="${TMPDIR:-/tmp}/modo-leftovers.$$"

lo_vendor() { local -a q; q=(${(s:.:)1}); print -r -- "${q[1]}.${q[2]}" }

lo_installed_ids() {
  local app id
  { find /Applications /System/Applications "$HOME/Applications" -maxdepth 3 -name '*.app' -prune 2>/dev/null } | while IFS= read -r app; do
    id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null) && print -r -- "${(L)id}"
  done
  running_apps | cut -f1 | tr '[:upper:]' '[:lower:]'
}

# Names of installed apps, letters and digits only (docker, visualstudiocode…)
lo_installed_names() {
  local app n
  { find /Applications /System/Applications "$HOME/Applications" -maxdepth 3 -name '*.app' -prune 2>/dev/null } | while IFS= read -r app; do
    n="${(L)${app:t:r}//[^a-zA-Z0-9]/}"; (( ${#n} >= 4 )) && print -r -- "$n"
  done
}

# Prints "id<TAB>path" for each leftover found
lo_scan() {
  local -A vendors seen_ok seen_bad
  local id v dir entry name norm now=$(date +%s) mt flat n hit
  local -a names; names=(${(f)"$(lo_installed_names)"})
  for id in ${(f)"$(lo_installed_ids)"}; do [[ "$id" == *.*.* ]] && vendors[$(lo_vendor "$id")]=1; done
  for dir in "${LO_DIRS[@]}"; do
    for entry in "$HOME/Library/$dir"/*(N); do
      [[ -L "$entry" ]] && continue
      name="${entry:t}"; norm="${(L)name}"
      norm="${norm%.plist}"; norm="${norm%.savedstate}"; norm="${norm#group.}"
      [[ "$norm" == [a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9].* ]] && norm="${norm#??????????.}"
      [[ "$norm" =~ '^(com|org|net|io|app|dev|me|co|ai|de|fr|uk|us|edu|tv|so|xyz|ch|nl|jp|cn|ru|se|eu|it|es|at|ca|au)\.[a-z0-9_-]+\.[a-z0-9._-]+$' ]] || continue
      [[ "$norm" == com.apple.* || "$norm" == org.cups.* || "$norm" == org.python.* || "$norm" == com.breakpad.* ]] && continue
      [[ "$norm" == *claude* || "$norm" == *anthropic* || "$norm" == *modo* ]] && continue
      flat="${norm//./}"; hit=0   # if an installed app's name appears in the identifier, it belongs to that app
      for n in "${names[@]}"; do [[ "$flat" == *"$n"* ]] && { hit=1; break }; done
      (( hit )) && continue
      v=$(lo_vendor "$norm"); (( ${+vendors[$v]} )) && continue
      mt=$(stat -f %m "$entry" 2>/dev/null || print 0); (( now - mt < 172800 )) && continue
      if (( ! ${+seen_ok[$norm]} && ! ${+seen_bad[$norm]} )); then
        if [[ -n "$(mdfind "kMDItemCFBundleIdentifier == '$norm'c" 2>/dev/null | head -1)" ]]; then seen_bad[$norm]=1; else seen_ok[$norm]=1; fi
      fi
      (( ${+seen_bad[$norm]} )) && continue
      print -r -- "$norm"$'\t'"$entry"
    done
  done
}

lo_list() { [[ -f "$LO_CACHE" ]] || lo_scan > "$LO_CACHE"; cat "$LO_CACHE"; }

lo_label() {
  local -a ids; ids=(${(u)${(f)"$(lo_list | cut -f1)"}})
  (( ${#ids} )) || { print "$(t "Residuos de apps ya borradas (no encontré ninguno)")"; return }
  local -a short roots; short=(); roots=(); local i q r
  for i in "${ids[@]}"; do q=(${(s:.:)i}); r="${q[1]}.${q[2]}.${q[3]}"; (( ${roots[(Ie)$r]} )) || roots+=("$r"); done   # ru.keepcoder.telegram.* = a single app
  for r in "${roots[@]:0:4}"; do q=(${(s:.:)r}); short+=("${q[3]}"); done
  local more=""; (( ${#roots} > 4 )) && more=" +$(( ${#roots} - 4 ))"
  print "$(t "Residuos de apps ya borradas:") ${(j:, :)short}$more $(t "(van a la Papelera, se pueden recuperar)")"
}

lo_size() { local t=0 p; for p in ${(f)"$(lo_list | cut -f2)"}; do t=$(( t + $(dirbytes "$p") )); done; print $t }

# Moves to the Trash (never deletes). Only direct paths inside ~/Library/<allowed folder>.
lo_trash() {
  local p dir ok dest
  for p in ${(f)"$(lo_list | cut -f2)"}; do
    ok=0; for dir in "${LO_DIRS[@]}"; do [[ "${p:h}" == "$HOME/Library/$dir" ]] && ok=1; done
    (( ok )) && [[ "$p" != *..* && -e "$p" && ! -L "$p" ]] || continue
    dest="$HOME/.Trash/${p:t}"; [[ -e "$dest" ]] && dest="$dest $(date +%H%M%S)-$RANDOM"
    mv "$p" "$dest" 2>/dev/null
  done
  return 0
}

docker_up() { command -v docker >/dev/null && docker info >/dev/null 2>&1 }

cl_label() {
  case "$1" in
    appcaches) print "$(t "Cachés de apps cerradas (Spotify, navegadores, Playwright…)")" ;;
    logs)      print "$(t "Logs e informes de fallos de más de") $CL_AGE $(t "días")" ;;
    npm)       print "$(t "Caché de npm")" ;;
    brew)      print "$(t "Descargas viejas de Homebrew")" ;;
    uv)        print "$(t "Caché de uv (Python)")" ;;
    xcode)     print "$(t "Xcode: compilaciones temporales y simuladores no disponibles")" ;;
    docker)    print "$(t "Docker: caché de compilación e imágenes sin etiqueta")" ;;
    leftovers) lo_label ;;
    trash)     print "$(t "Papelera (se borra para siempre)")" ;;
  esac
}

cl_size() {
  local id="$1" d total=0
  case "$id" in
    appcaches) for d in ${(f)"$(cache_dirs)"}; do total=$(( total + $(dirbytes "$d") )); done; print $total ;;
    logs)      find "$HOME/Library/Logs" -type f -mtime +$CL_AGE -exec stat -f %z {} + 2>/dev/null | awk '{s+=$1}END{print s+0}' ;;
    npm)       dirbytes "$HOME/.npm/_cacache" ;;
    brew)      command -v brew >/dev/null && dirbytes "$(brew --cache 2>/dev/null)" || print 0 ;;
    uv)        dirbytes "$HOME/.cache/uv" ;;
    xcode)     dirbytes "$HOME/Library/Developer/Xcode/DerivedData" ;;
    docker)    if docker_up; then dsize "$(docker system df --format '{{.Type}}\t{{.Size}}' 2>/dev/null | awk -F'\t' '$1=="Build Cache"{print $2}')"; else print 0; fi ;;
    leftovers) lo_size ;;
    trash)     dirbytes "$HOME/.Trash" ;;
    *)         print 0 ;;
  esac
}

cl_clean() {
  local id="$1" d
  case "$id" in
    appcaches) for d in ${(f)"$(cache_dirs)"}; do wipe_contents "$d"; done ;;
    logs)      find "$HOME/Library/Logs" -type f -mtime +$CL_AGE -delete 2>/dev/null ;;
    npm)       if command -v npm >/dev/null; then npm cache clean --force >/dev/null 2>&1; else wipe_contents "$HOME/.npm/_cacache"; fi ;;
    brew)      command -v brew >/dev/null && brew cleanup --prune=all >/dev/null 2>&1 ;;
    uv)        if command -v uv >/dev/null; then uv cache clean >/dev/null 2>&1; else wipe_contents "$HOME/.cache/uv"; fi ;;
    xcode)     wipe_contents "$HOME/Library/Developer/Xcode/DerivedData"; command -v xcrun >/dev/null && xcrun simctl delete unavailable >/dev/null 2>&1 ;;
    docker)    docker_up && { docker builder prune -af >/dev/null 2>&1; docker image prune -f >/dev/null 2>&1 } ;;
    leftovers) lo_trash ;;
    trash)     wipe_contents "$HOME/.Trash" ;;
  esac
  return 0
}

# What takes up space but is NOT cache: only reported. "label<TAB>bytes<TAB>what to do"
cl_manual() {
  local b
  b=$(dirbytes "$HOME/.cache/huggingface");        (( b > 100000000 )) && print -r -- "$(t "Modelos de Hugging Face")"$'\t'$b$'\t'"$(t "Se pueden volver a bajar; revisa cuáles usas y borra el resto (~/.cache/huggingface).")"
  b=$(dirbytes "$HOME/.ollama");                    (( b > 100000000 )) && print -r -- "$(t "Modelos de Ollama (IA local)")"$'\t'$b$'\t'"$(t "Mira «ollama list» y quita los que no uses con «ollama rm <modelo>».")"
  if docker_up; then
    b=$(dsize "$(docker system df --format '{{.Type}}\t{{.Reclaimable}}' 2>/dev/null | awk -F'\t' '$1=="Images"{print $2}' | awk '{print $1}')")
    (( b > 100000000 )) && print -r -- "$(t "Docker: imágenes que ningún contenedor usa")"$'\t'$b$'\t'"$(t "«docker image prune -a» las quita (tendrás que volver a bajarlas si las necesitas).")"
  fi
  b=$(dirbytes "$HOME/Library/Developer/CoreSimulator/Devices"); (( b > 100000000 )) && print -r -- "$(t "Simuladores de iOS (datos de las apps)")"$'\t'$b$'\t'"$(t "«xcrun simctl delete <nombre>» borra uno; en Xcode > Window > Devices and Simulators puedes verlos.")"
  b=$(dirbytes "$HOME/Library/Developer/Xcode/Archives");        (( b > 100000000 )) && print -r -- "$(t "Archivos de Xcode (builds para publicar)")"$'\t'$b$'\t'"$(t "Son tus .xcarchive; bórralos desde Xcode > Organizer si ya publicaste esas versiones.")"
  b=$(dirbytes "$HOME/Library/Application Support/Steam");       (( b > 100000000 )) && print -r -- "$(t "Juegos de Steam")"$'\t'$b$'\t'"$(t "Desinstala los que no juegues desde Steam.")"
  b=$(dirbytes "$HOME/Downloads");                                (( b > 100000000 )) && print -r -- "$(t "Descargas")"$'\t'$b$'\t'"$(t "Revisa la carpeta Descargas.")"
  return 0
}

# modo clean            → readable audit (deletes nothing)
# modo clean --plain    → "AUTO|OPTIN<TAB>id<TAB>label<TAB>bytes" and "MANUAL<TAB>label<TAB>bytes<TAB>advice"
# modo clean run <ids|auto> [--plain] → deletes those categories and reports what was freed
clean_cmd() {
  local sub="${1:-audit}" plain=0 a
  for a in "$@"; do [[ "$a" == --plain ]] && plain=1; done
  case "$sub" in
    run)
      local want="${2:-}"; [[ -n "$want" && "$want" != --plain ]] || { echo "Uso: modo clean run <id,id,…|auto>"; return 1 }
      local -a ids; [[ "$want" == auto ]] && ids=("${CL_AUTO[@]}") || ids=(${(s:,:)want})
      local id before after freed total=0
      for id in "${ids[@]}"; do
        (( ${CL_AUTO[(Ie)$id]} || ${CL_OPTIN[(Ie)$id]} )) || { echo "  ${c_red}$(t "categoría desconocida:") $id${c_off}"; continue }
        [[ "$id" == leftovers ]] && rm -f "$LO_CACHE"   # fresh list: don't trust an old measurement
        before=$(cl_size "$id"); (( plain )) || echo "${c_bold}$(cl_label $id)${c_off}  ${c_dim}(≈ $(human $before))${c_off}"
        cl_clean "$id"
        if [[ "$id" == leftovers ]]; then   # they go to the Trash: they don't count as freed space until it is emptied
          echo "✔ $(t "Residuos de apps:") $(t "movió") $(human $before) $(t "a la Papelera (se libera al vaciarla)")"; continue
        fi
        after=$(cl_size "$id"); freed=$(( before > after ? before - after : 0 )); total=$(( total + freed ))
        echo "✔ $(cl_label $id): $(t "liberó") $(human $freed)"
      done
      echo "$(t "Total liberado:") $(human $total)"
      (( plain )) && print -r -- "FREED"$'\t'"$total"
      rm -f "$LO_CACHE"
      ;;
    *)
      local id bytes label hint
      if (( plain )); then
        for id in "${CL_AUTO[@]}"; do print -r -- "AUTO"$'\t'"$id"$'\t'"$(cl_label $id)"$'\t'"$(cl_size $id)"; done
        for id in "${CL_OPTIN[@]}"; do print -r -- "OPTIN"$'\t'"$id"$'\t'"$(cl_label $id)"$'\t'"$(cl_size $id)"; done
        cl_manual | sed $'s/^/MANUAL\t/'
      else
        echo "${c_bold}$(t "Auditoría de disco")${c_off}  $(df -h / | awk -v w="$(t 'libres de')" 'NR==2{print $4" "w" "$2}')"
        echo; echo "${c_bold}$(t "Se borra al limpiar (se vuelve a generar solo):")${c_off}"
        for id in "${CL_AUTO[@]}"; do printf "  %-10s %s\n" "$(human $(cl_size $id))" "$(cl_label $id)"; done
        echo; echo "${c_bold}$(t "Solo si lo pides (permanente):")${c_off}"
        for id in "${CL_OPTIN[@]}"; do printf "  %-10s %s  ${c_dim}(modo clean run $id)${c_off}\n" "$(human $(cl_size $id))" "$(cl_label $id)"; done
        echo; echo "${c_bold}$(t "Ocupa espacio pero NO es caché — revísalo tú, no se borra solo:")${c_off}"
        cl_manual | while IFS=$'\t' read -r label bytes hint; do printf "  %-10s %s\n             ${c_dim}%s${c_off}\n" "$(human $bytes)" "$label" "$hint"; done
        echo; echo "$(t "Para limpiar:") ${c_bold}modo clean run auto${c_off}"
        local -a lo; lo=(${(f)"$(lo_list)"})
        if (( ${#lo} )); then echo; echo "${c_bold}$(t "Residuos de apps borradas (irían a la Papelera):")${c_off}"; for id in "${lo[@]}"; do printf "  %s  ${c_dim}%s${c_off}\n" "${id%%$'\t'*}" "${id#*$'\t'}"; done; fi
      fi
      rm -f "$LO_CACHE"
      ;;
  esac
}

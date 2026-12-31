#!/bin/bash

# Limpieza segura de caches y temporales en macOS
# - Primero muestra un resumen de espacio potencial a liberar
# - Solo limpia tras confirmacion explicita (Y)
# - Soporta --dry-run, --force, --docker y --system-tmp

set -e
set -u
set -o pipefail
IFS=$' \n\t'

trap 'echo "Error en linea $LINENO: $BASH_COMMAND" >&2' ERR

FAILED_PATHS=()
CLEANED_PATHS_RESULT=0
FAILED_PATHS_RESULT=0

############################################
# Flags
############################################

FORCE=0
DRY_RUN=0
FREE_RAM=0
DOCKER=0
SYSTEM_TMP=0

for arg in "$@"; do
  case "$arg" in
    --force)
      FORCE=1
      ;;
    --dry-run)
      DRY_RUN=1
      ;;
    --docker)
      DOCKER=1
      ;;
    --system-tmp)
      SYSTEM_TMP=1
      ;;
    --help|-h)
      cat <<'EOF'
Uso: ./limpiaMacPro.sh [opciones]

Opciones:
  --dry-run     Simula limpieza sin borrar archivos
  --force       Omite confirmaciones interactivas
  --docker      Incluye limpieza de artefactos Docker
  --system-tmp  Incluye limpieza de /tmp (mas agresivo)
  --help, -h    Muestra esta ayuda
EOF
      exit 0
      ;;
    *)
      echo "Argumento desconocido: $arg"
      exit 1
      ;;
  esac
done

############################################
# Validacion macOS
############################################

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Este script esta pensado para macOS." >&2
  exit 1
fi

############################################
# Utils
############################################

trim_trailing_slash() {
  local p="$1"
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do
    p="${p%/}"
  done
  printf '%s\n' "$p"
}

resolve_path() {
  local p="$1"

  if command -v realpath >/dev/null 2>&1; then
    realpath "$p" 2>/dev/null || echo ""
    return 0
  fi

  if [ -d "$p" ]; then
    (cd "$p" 2>/dev/null && pwd -P) || echo ""
    return 0
  fi

  local parent base
  parent="$(dirname "$p")"
  base="$(basename "$p")"
  (cd "$parent" 2>/dev/null && printf '%s/%s\n' "$(pwd -P)" "$base") || echo ""
}

TMP_ROOT="$(trim_trailing_slash "${TMPDIR:-/tmp}")"
TMP_ROOT_REAL="$(resolve_path "$TMP_ROOT")"
if [ -z "$TMP_ROOT_REAL" ]; then
  TMP_ROOT_REAL="$TMP_ROOT"
fi

SYSTEM_TMP_ROOT="$(trim_trailing_slash "/tmp")"
SYSTEM_TMP_ROOT_REAL="$(resolve_path "$SYSTEM_TMP_ROOT")"
if [ -z "$SYSTEM_TMP_ROOT_REAL" ]; then
  SYSTEM_TMP_ROOT_REAL="$SYSTEM_TMP_ROOT"
fi

PUB_CACHE_ROOT="$(trim_trailing_slash "${PUB_CACHE:-$HOME/.pub-cache}")"
PUB_CACHE_ROOT_REAL="$(resolve_path "$PUB_CACHE_ROOT")"
if [ -z "$PUB_CACHE_ROOT_REAL" ]; then
  PUB_CACHE_ROOT_REAL="$PUB_CACHE_ROOT"
fi

attempt_free_ram() {
  local before_free_kb=0
  local before_cache_kb=0
  local before_purgeable_kb=0
  local before_potential_kb=0
  local after_free_kb=0
  local after_cache_kb=0
  local after_purgeable_kb=0
  local after_potential_kb=0
  local delta_free_kb=0
  local delta_abs_kb=0
  local delta_sign="+"
  local purge_executed=0

  read -r before_free_kb before_cache_kb before_purgeable_kb before_potential_kb < <(collect_ram_metrics)

  echo ""
  echo "Intentando liberar RAM..."
  echo "RAM antes:"
  echo "  Libre: $(format_kb "$before_free_kb")"
  echo "  Cache recuperable (aprox): $(format_kb "$before_cache_kb")"
  echo "  Purgeable: $(format_kb "$before_purgeable_kb")"
  echo "  Potencial liberable (aprox): $(format_kb "$before_potential_kb")"

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "Modo --dry-run: se omite liberacion real de RAM."
    return 0
  fi

  if command -v purge >/dev/null 2>&1; then
    if purge >/dev/null 2>&1; then
      echo "Liberacion de RAM completada con 'purge'."
      purge_executed=1
    else
      echo "No se pudo ejecutar 'purge' (puede requerir permisos o no estar soportado)."
    fi
  else
    echo "El comando 'purge' no esta disponible en esta version de macOS."
  fi

  read -r after_free_kb after_cache_kb after_purgeable_kb after_potential_kb < <(collect_ram_metrics)

  delta_free_kb=$((after_free_kb - before_free_kb))
  if [ "$delta_free_kb" -lt 0 ]; then
    delta_sign="-"
    delta_abs_kb=$(( -delta_free_kb ))
  else
    delta_sign="+"
    delta_abs_kb=$delta_free_kb
  fi

  echo "RAM despues:"
  echo "  Libre: $(format_kb "$after_free_kb")"
  echo "  Cache recuperable (aprox): $(format_kb "$after_cache_kb")"
  echo "  Purgeable: $(format_kb "$after_purgeable_kb")"
  echo "  Potencial liberable (aprox): $(format_kb "$after_potential_kb")"
  echo "Cambio RAM libre: ${delta_sign}$(format_kb "$delta_abs_kb")"

  if [ "$purge_executed" -eq 0 ]; then
    echo "Nota: no se ejecuto purge; el cambio puede ser solo por actividad del sistema."
  fi
}

############################################
# Categorias
############################################

CATEGORY_IDS=(
  "library_caches"
  "container_caches"
  "library_logs"
  "saved_state"
  "xcode_derived"
  "xcode_device_support"
  "tmpdir"
  "dot_cache"
  "npm_cache"
  "gradle_cache"
  "yarn_cache"
  "pnpm_store"
  "homebrew_cache"
  "cocoapods_cache"
  "pub_cache"
  "dart_server_cache"
  "flutter_cache"
  "temporary_items"
  "diagnostic_reports"
  "vscode_cache"
  "cursor_cache"
)

CATEGORY_LABELS=(
  "Library/Caches"
  "Caches en contenedores de apps"
  "Library/Logs"
  "Saved Application State"
  "Xcode DerivedData"
  "Xcode iOS DeviceSupport"
  "TMPDIR del usuario"
  "~/.cache"
  "~/.npm/_cacache"
  "~/.gradle/caches"
  "~/.cache/yarn y ~/Library/Caches/Yarn"
  "~/.pnpm-store"
  "Homebrew cache"
  "CocoaPods cache"
  "Pub cache (Flutter/Dart)"
  "~/.dartServer"
  "Flutter/Dart caches"
  "TemporaryItems del usuario"
  "DiagnosticReports"
  "VS Code caches"
  "Cursor caches"
)

if [ "$DOCKER" -eq 1 ]; then
  CATEGORY_IDS+=("docker_artifacts")
  CATEGORY_LABELS+=("Docker (images/containers/volumes/build cache)")
fi

if [ "$SYSTEM_TMP" -eq 1 ]; then
  CATEGORY_IDS+=("system_tmp")
  CATEGORY_LABELS+=("TMP del sistema (/tmp)")
fi

############################################
# Paths por categoria
############################################

print_if_exists() {
  local path="$1"
  if [ -e "$path" ]; then
    printf '%s\0' "$path"
  fi
}

category_paths() {
  local id="$1"

  case "$id" in
    library_caches)
      print_if_exists "$HOME/Library/Caches"
      ;;
    container_caches)
      if [ -d "$HOME/Library/Containers" ]; then
        find "$HOME/Library/Containers" -mindepth 4 -maxdepth 4 -type d -path '*/Data/Library/Caches' -print0 2>/dev/null || true
      fi
      ;;
    library_logs)
      print_if_exists "$HOME/Library/Logs"
      ;;
    saved_state)
      print_if_exists "$HOME/Library/Saved Application State"
      ;;
    xcode_derived)
      print_if_exists "$HOME/Library/Developer/Xcode/DerivedData"
      ;;
    xcode_device_support)
      print_if_exists "$HOME/Library/Developer/Xcode/iOS DeviceSupport"
      ;;
    tmpdir)
      print_if_exists "$TMP_ROOT"
      ;;
    dot_cache)
      print_if_exists "$HOME/.cache"
      ;;
    npm_cache)
      print_if_exists "$HOME/.npm/_cacache"
      ;;
    gradle_cache)
      print_if_exists "$HOME/.gradle/caches"
      ;;
    yarn_cache)
      print_if_exists "$HOME/.cache/yarn"
      print_if_exists "$HOME/Library/Caches/Yarn"
      ;;
    pnpm_store)
      print_if_exists "$HOME/.pnpm-store"
      ;;
    homebrew_cache)
      print_if_exists "$HOME/Library/Caches/Homebrew"
      ;;
    cocoapods_cache)
      print_if_exists "$HOME/Library/Caches/CocoaPods"
      ;;
    pub_cache)
      print_if_exists "$PUB_CACHE_ROOT"
      ;;
    dart_server_cache)
      print_if_exists "$HOME/.dartServer"
      ;;
    flutter_cache)
      print_if_exists "$HOME/Library/Caches/flutter"
      print_if_exists "$HOME/Library/Caches/dart"
      print_if_exists "$HOME/Library/Caches/dart-sdk"
      ;;
    temporary_items)
      print_if_exists "$HOME/Library/Application Support/TemporaryItems"
      ;;
    diagnostic_reports)
      print_if_exists "$HOME/Library/Logs/DiagnosticReports"
      ;;
    vscode_cache)
      print_if_exists "$HOME/Library/Application Support/Code/Cache"
      print_if_exists "$HOME/Library/Application Support/Code/CachedData"
      print_if_exists "$HOME/Library/Application Support/Code/GPUCache"
      ;;
    cursor_cache)
      print_if_exists "$HOME/Library/Application Support/Cursor/Cache"
      print_if_exists "$HOME/Library/Application Support/Cursor/CachedData"
      print_if_exists "$HOME/Library/Application Support/Cursor/GPUCache"
      ;;
  esac
}

############################################
# Formateo
############################################

format_kb() {
  local kb="${1:-0}"
  awk -v kb="$kb" 'BEGIN {
    b = kb * 1024;
    split("B KiB MiB GiB TiB", units, " ");
    i = 1;
    while (b >= 1024 && i < 5) {
      b /= 1024;
      i++;
    }
    printf "%.2f %s", b, units[i];
  }'
}

extract_vm_pages() {
  local vm_data="$1"
  local key="$2"
  printf '%s\n' "$vm_data" | awk -F: -v k="$key" '
    $1 == k {
      gsub(/[^0-9]/, "", $2);
      if ($2 == "") {
        print 0;
      } else {
        print $2;
      }
      found = 1;
      exit;
    }
    END {
      if (!found) print 0;
    }
  '
}

parse_human_size_to_kb() {
  local raw="${1:-0B}"
  local token="${raw%% *}"
  local num
  local unit
  local mul

  token="${token/,/.}"
  num="$(printf '%s\n' "$token" | sed -E 's/^([0-9]+([.][0-9]+)?).*$/\1/')"
  unit="$(printf '%s\n' "$token" | sed -E 's/^[0-9]+([.][0-9]+)?([A-Za-z]+)$/\2/' | tr '[:lower:]' '[:upper:]')"

  case "$num" in
    ''|*[!0-9.]*)
      printf '0\n'
      return 0
      ;;
  esac

  case "$unit" in
    B) mul="0.0009765625" ;;
    KB|KIB) mul="1" ;;
    MB|MIB) mul="1024" ;;
    GB|GIB) mul="1048576" ;;
    TB|TIB) mul="1073741824" ;;
    *)
      printf '0\n'
      return 0
      ;;
  esac

  awk -v n="$num" -v m="$mul" 'BEGIN { printf "%.0f\n", n * m }'
}

measure_docker_category() {
  local total_kb=0
  local count=0
  local df_data
  local line
  local reclaimable
  local kb

  if ! command -v docker >/dev/null 2>&1; then
    printf '0 0\n'
    return 0
  fi

  df_data="$(docker system df --format '{{.Type}}|{{.Reclaimable}}' 2>/dev/null || true)"
  [ -n "$df_data" ] || {
    printf '0 0\n'
    return 0
  }

  while IFS= read -r line; do
    [ -n "$line" ] || continue
    reclaimable="${line#*|}"
    kb="$(parse_human_size_to_kb "$reclaimable")"
    kb="${kb:-0}"
    case "$kb" in
      ''|*[!0-9]*)
        kb=0
        ;;
    esac
    total_kb=$((total_kb + kb))
    count=$((count + 1))
  done <<<"$df_data"

  printf '%s %s\n' "$total_kb" "$count"
}

collect_ram_metrics() {
  local vm_data
  local page_size
  local free_pages
  local inactive_pages
  local speculative_pages
  local purgeable_pages
  local cache_pages
  local potential_pages
  local free_kb
  local cache_kb
  local purgeable_kb
  local potential_kb

  vm_data="$(vm_stat 2>/dev/null || true)"
  if [ -z "$vm_data" ]; then
    printf '0 0 0 0\n'
    return 0
  fi

  page_size="$(printf '%s\n' "$vm_data" | sed -n 's/.*page size of \([0-9][0-9]*\) bytes.*/\1/p' | head -n 1)"
  case "$page_size" in
    ''|*[!0-9]*)
      page_size=4096
      ;;
  esac

  free_pages="$(extract_vm_pages "$vm_data" "Pages free")"
  inactive_pages="$(extract_vm_pages "$vm_data" "Pages inactive")"
  speculative_pages="$(extract_vm_pages "$vm_data" "Pages speculative")"
  purgeable_pages="$(extract_vm_pages "$vm_data" "Pages purgeable")"

  cache_pages=$((inactive_pages + speculative_pages))
  potential_pages=$((cache_pages + purgeable_pages))

  free_kb=$((free_pages * page_size / 1024))
  cache_kb=$((cache_pages * page_size / 1024))
  purgeable_kb=$((purgeable_pages * page_size / 1024))
  potential_kb=$((potential_pages * page_size / 1024))

  printf '%s %s %s %s\n' "$free_kb" "$cache_kb" "$purgeable_kb" "$potential_kb"
}

############################################
# Medicion
############################################

measure_category() {
  local id="$1"
  local total_kb=0
  local count=0
  local path
  local size

  if [ "$id" = "docker_artifacts" ]; then
    measure_docker_category
    return 0
  fi

  while IFS= read -r -d '' path; do
    [ -e "$path" ] || continue
    size="$(du -sk -x "$path" 2>/dev/null | awk '{print $1}' || true)"
    size="${size:-0}"
    case "$size" in
      ''|*[!0-9]*)
        size=0
        ;;
    esac
    total_kb=$((total_kb + size))
    count=$((count + 1))
  done < <(category_paths "$id")

  printf '%s %s\n' "$total_kb" "$count"
}

############################################
# Seguridad
############################################

is_path_allowed_for_category() {
  local id="$1"
  local real_path="$2"

  case "$id" in
    library_caches)
      [ "$real_path" = "$HOME/Library/Caches" ]
      ;;
    container_caches)
      case "$real_path" in
        "$HOME/Library/Containers/"*/Data/Library/Caches) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    library_logs)
      [ "$real_path" = "$HOME/Library/Logs" ]
      ;;
    saved_state)
      [ "$real_path" = "$HOME/Library/Saved Application State" ]
      ;;
    xcode_derived)
      [ "$real_path" = "$HOME/Library/Developer/Xcode/DerivedData" ]
      ;;
    xcode_device_support)
      [ "$real_path" = "$HOME/Library/Developer/Xcode/iOS DeviceSupport" ]
      ;;
    tmpdir)
      case "$real_path" in
        "$TMP_ROOT"|"$TMP_ROOT"/*|"$TMP_ROOT_REAL"|"$TMP_ROOT_REAL"/*) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    dot_cache)
      [ "$real_path" = "$HOME/.cache" ]
      ;;
    npm_cache)
      [ "$real_path" = "$HOME/.npm/_cacache" ]
      ;;
    gradle_cache)
      [ "$real_path" = "$HOME/.gradle/caches" ]
      ;;
    vscode_cache)
      case "$real_path" in
        "$HOME/Library/Application Support/Code/Cache"|"$HOME/Library/Application Support/Code/CachedData"|"$HOME/Library/Application Support/Code/GPUCache")
          return 0
          ;;
        *)
          return 1
          ;;
      esac
      ;;
    cursor_cache)
      case "$real_path" in
        "$HOME/Library/Application Support/Cursor/Cache"|"$HOME/Library/Application Support/Cursor/CachedData"|"$HOME/Library/Application Support/Cursor/GPUCache")
          return 0
          ;;
        *)
          return 1
          ;;
      esac
      ;;
    yarn_cache)
      case "$real_path" in
        "$HOME/.cache/yarn"|"$HOME/Library/Caches/Yarn") return 0 ;;
        *) return 1 ;;
      esac
      ;;
    pnpm_store)
      [ "$real_path" = "$HOME/.pnpm-store" ]
      ;;
    homebrew_cache)
      [ "$real_path" = "$HOME/Library/Caches/Homebrew" ]
      ;;
    cocoapods_cache)
      [ "$real_path" = "$HOME/Library/Caches/CocoaPods" ]
      ;;
    pub_cache)
      case "$real_path" in
        "$PUB_CACHE_ROOT"|"$PUB_CACHE_ROOT"/*|"$PUB_CACHE_ROOT_REAL"|"$PUB_CACHE_ROOT_REAL"/*) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    dart_server_cache)
      [ "$real_path" = "$HOME/.dartServer" ]
      ;;
    flutter_cache)
      case "$real_path" in
        "$HOME/Library/Caches/flutter"|"$HOME/Library/Caches/dart"|"$HOME/Library/Caches/dart-sdk") return 0 ;;
        *) return 1 ;;
      esac
      ;;
    temporary_items)
      [ "$real_path" = "$HOME/Library/Application Support/TemporaryItems" ]
      ;;
    diagnostic_reports)
      [ "$real_path" = "$HOME/Library/Logs/DiagnosticReports" ]
      ;;
    system_tmp)
      case "$real_path" in
        "$SYSTEM_TMP_ROOT"|"$SYSTEM_TMP_ROOT"/*|"$SYSTEM_TMP_ROOT_REAL"|"$SYSTEM_TMP_ROOT_REAL"/*) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    *)
      return 1
      ;;
  esac
}

is_path_safe_for_cleanup() {
  local id="$1"
  local path="$2"
  local real_path
  real_path="$(resolve_path "$path")"

  [ -n "$real_path" ] || return 1

  case "$real_path" in
    ""|"/"|"$HOME"|"$HOME/Library"|"$HOME/Library/Containers"|"$HOME/Library/Application Support"|"$HOME/.npm"|"$HOME/.gradle")
      return 1
      ;;
  esac

  is_path_allowed_for_category "$id" "$real_path"
}

############################################
# Limpieza
############################################

clean_category() {
  local id="$1"
  local cleaned_paths=0
  local failed_paths=0
  local path

  if [ "$id" = "docker_artifacts" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      CLEANED_PATHS_RESULT=1
      FAILED_PATHS_RESULT=0
      return 0
    fi

    if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; then
      FAILED_PATHS+=("docker|$id|docker-no-disponible")
      CLEANED_PATHS_RESULT=0
      FAILED_PATHS_RESULT=1
      return 0
    fi

    if ! docker container prune -f >/dev/null 2>&1; then
      failed_paths=$((failed_paths + 1))
      FAILED_PATHS+=("permiso|$id|docker container prune")
    fi
    if ! docker image prune -a -f >/dev/null 2>&1; then
      failed_paths=$((failed_paths + 1))
      FAILED_PATHS+=("permiso|$id|docker image prune -a")
    fi
    if ! docker volume prune -f >/dev/null 2>&1; then
      failed_paths=$((failed_paths + 1))
      FAILED_PATHS+=("permiso|$id|docker volume prune")
    fi
    if ! docker builder prune -a -f >/dev/null 2>&1; then
      failed_paths=$((failed_paths + 1))
      FAILED_PATHS+=("permiso|$id|docker builder prune -a")
    fi

    if [ "$failed_paths" -eq 0 ]; then
      cleaned_paths=1
    fi

    CLEANED_PATHS_RESULT="$cleaned_paths"
    FAILED_PATHS_RESULT="$failed_paths"
    return 0
  fi

  while IFS= read -r -d '' path; do
    [ -e "$path" ] || continue

    if ! is_path_safe_for_cleanup "$id" "$path"; then
      failed_paths=$((failed_paths + 1))
      FAILED_PATHS+=("seguridad|$id|$path")
      continue
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
      cleaned_paths=$((cleaned_paths + 1))
      continue
    fi

    if [ -d "$path" ]; then
      if find "$path" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null; then
        cleaned_paths=$((cleaned_paths + 1))
      else
        failed_paths=$((failed_paths + 1))
        FAILED_PATHS+=("permiso|$id|$path")
      fi
    else
      if rm -f "$path" 2>/dev/null; then
        cleaned_paths=$((cleaned_paths + 1))
      else
        failed_paths=$((failed_paths + 1))
        FAILED_PATHS+=("permiso|$id|$path")
      fi
    fi
  done < <(category_paths "$id")

  CLEANED_PATHS_RESULT="$cleaned_paths"
  FAILED_PATHS_RESULT="$failed_paths"
  return 0
}

############################################
# Analisis previo
############################################

if [ "$FORCE" -ne 1 ]; then
  printf "Deseas intentar liberar RAM antes del analisis? (Y/N): "
  read -r ram_confirm
  case "$ram_confirm" in
    Y|y) FREE_RAM=1 ;;
    *) FREE_RAM=0 ;;
  esac
fi

if [ "$FREE_RAM" -eq 1 ]; then
  attempt_free_ram
fi

echo ""
echo "Analizando archivos regenerables y temporales..."

CATEGORY_KB=()
CATEGORY_COUNT=()
TOTAL_BEFORE_KB=0

for i in "${!CATEGORY_IDS[@]}"; do
  id="${CATEGORY_IDS[$i]}"
  read -r kb count < <(measure_category "$id" || echo "0 0")
  CATEGORY_KB[$i]="$kb"
  CATEGORY_COUNT[$i]="$count"
  TOTAL_BEFORE_KB=$((TOTAL_BEFORE_KB + kb))
done

echo ""
echo "Resumen previo:"
printf '  %-36s %12s %9s\n' "Categoria" "Espacio" "Rutas"
printf '  %-36s %12s %9s\n' "------------------------------------" "------------" "---------"

for i in "${!CATEGORY_IDS[@]}"; do
  label="${CATEGORY_LABELS[$i]}"
  kb="${CATEGORY_KB[$i]}"
  count="${CATEGORY_COUNT[$i]}"
  human="$(format_kb "$kb")"
  printf '  %-36s %12s %9s\n' "$label" "$human" "$count"
done

echo ""
echo "Total potencial a limpiar: $(format_kb "$TOTAL_BEFORE_KB")"
echo ""

############################################
# Confirmacion
############################################

if [ "$FORCE" -ne 1 ] && [ "$DRY_RUN" -ne 1 ]; then
  printf "Confirmar limpieza? Escribe Y para continuar: "
  read -r confirm
  case "$confirm" in
    Y|y) ;;
    *)
      echo "Operacion cancelada."
      exit 0
      ;;
  esac
fi

############################################
# Limpieza
############################################

echo ""
echo "Iniciando limpieza..."

total_cleaned_paths=0
total_failed_paths=0

for i in "${!CATEGORY_IDS[@]}"; do
  id="${CATEGORY_IDS[$i]}"
  label="${CATEGORY_LABELS[$i]}"
  kb="${CATEGORY_KB[$i]}"

  if [ "$kb" -eq 0 ]; then
    continue
  fi

  printf "Procesando %-30s ... " "$label"
  if clean_category "$id"; then
    cleaned="$CLEANED_PATHS_RESULT"
    failed="$FAILED_PATHS_RESULT"
  else
    cleaned=0
    failed=1
  fi

  total_cleaned_paths=$((total_cleaned_paths + cleaned))
  total_failed_paths=$((total_failed_paths + failed))

  echo "OK"
done

############################################
# Resultado final
############################################

TOTAL_AFTER_KB=0
for i in "${!CATEGORY_IDS[@]}"; do
  id="${CATEGORY_IDS[$i]}"
  read -r kb _ < <(measure_category "$id" || echo "0 0")
  TOTAL_AFTER_KB=$((TOTAL_AFTER_KB + kb))
done

FREED_KB=$((TOTAL_BEFORE_KB - TOTAL_AFTER_KB))
[ "$FREED_KB" -lt 0 ] && FREED_KB=0

echo ""
echo "Limpieza finalizada."
echo "Espacio estimado antes: $(format_kb "$TOTAL_BEFORE_KB")"
echo "Espacio estimado despues: $(format_kb "$TOTAL_AFTER_KB")"
echo "Espacio liberado estimado: $(format_kb "$FREED_KB")"
echo "Rutas limpiadas: $total_cleaned_paths"

if [ "$total_failed_paths" -gt 0 ]; then
  echo "Rutas con incidencias/permisos: $total_failed_paths"
  if [ "${#FAILED_PATHS[@]}" -gt 0 ]; then
    echo "Detalle (max 20):"
    shown=0
    for entry in "${FAILED_PATHS[@]}"; do
      IFS='|' read -r reason category_id path <<<"$entry"
      printf '  - [%s] %s (%s)\n' "$reason" "$path" "$category_id"
      shown=$((shown + 1))
      if [ "$shown" -ge 20 ]; then
        break
      fi
    done
  fi
fi

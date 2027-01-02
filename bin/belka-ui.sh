# belka-ui.sh - salida con color al estilo Portage (POSIX sh, sin bashismos)
#
# Se carga con ". belka-ui.sh" y se inicializa una vez con belka_ui_init.
#
# Color:
#   - Solo si la salida es una terminal (stdout y stderr se deciden por separado).
#   - NO_COLOR (cualquier valor) y TERM=dumb lo apagan.
#   - BELKA_COLOR=always|never|auto fuerza el modo (por defecto auto).
#   - BELKA_QUIET=1 silencia ui_step y ui_info; los errores y avisos siguen.
#
# Un solo formato de línea para TODOS los paquetes (list, search, diff,
# install, remove, upgrade...):
#
#   [N] helix                25.07.1      github:helix-editor/helix
#   ^^^ ^^^^^^^^^^^^^^^^^^^^ ^^^^^^^^^^^^ ^^^^^^^^^^
#   |   nombre (20)         versión (12)  detalle
#   estado: N nuevo, U actualiza, R elimina, K sin cambios, vacío = solo listado

belka_ui_init() {
  UI_ESC=$(printf '\033')
  UI_OUT=0
  UI_ERR=0
  case "${BELKA_COLOR:-auto}" in
    always) UI_OUT=1; UI_ERR=1 ;;
    never) ;;
    *)
      if [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then
        if [ -t 1 ]; then UI_OUT=1; fi
        if [ -t 2 ]; then UI_ERR=1; fi
      fi
      ;;
  esac
}

# _ui_c <1|0> <código SGR>: imprime la secuencia solo si el flujo tiene color
_ui_c() {
  if [ "$1" = 1 ]; then printf '%s[%sm' "$UI_ESC" "$2"; fi
}
_ui_o() { _ui_c "$UI_OUT" "$1"; }
_ui_e() { _ui_c "$UI_ERR" "$1"; }

# >>> paso principal (verde, texto en negrita)
ui_step() {
  [ "${BELKA_QUIET:-0}" = 1 ] && return 0
  printf '%s>>>%s %s%s%s\n' \
    "$(_ui_o '1;32')" "$(_ui_o 0)" "$(_ui_o 1)" "$*" "$(_ui_o 0)"
}

#  * información (asterisco verde)
ui_info() {
  [ "${BELKA_QUIET:-0}" = 1 ] && return 0
  printf ' %s*%s %s\n' "$(_ui_o '1;32')" "$(_ui_o 0)" "$*"
}

#  * advertencia (asterisco amarillo, a stderr)
ui_warn() {
  printf ' %s*%s %s\n' "$(_ui_e '1;33')" "$(_ui_e 0)" "$*" >&2
}

#  * error (asterisco rojo, a stderr)
ui_err() {
  printf ' %s*%s %s\n' "$(_ui_e '1;31')" "$(_ui_e 0)" "$*" >&2
}

# ui_head <texto>: título de sección (negrita), para ayuda y listados largos
ui_head() {
  printf '%s%s%s\n' "$(_ui_o 1)" "$*" "$(_ui_o 0)"
}

# ui_pkg <estado> <nombre> [versión] [detalle]
# El estado es N, U, R, K o vacío. Con vacío deja el hueco para que las
# columnas queden alineadas con las líneas que sí tienen estado.
ui_pkg() {
  _f=${1:-}; _n=${2:-}; _v=${3:-}; _d=${4:-}
  case "$_f" in
    N) _col='1;32' ;;
    U) _col='1;34' ;;
    R) _col='1;31' ;;
    K) _col='1;33' ;;
    *) _col='' ;;
  esac
  if [ -n "$_f" ]; then
    printf '%s[%s%s%s%s%s]%s ' \
      "$(_ui_o '1;34')" "$(_ui_o 0)" \
      "$([ -n "$_col" ] && _ui_o "$_col")" "$_f" "$(_ui_o 0)" \
      "$(_ui_o '1;34')" "$(_ui_o 0)"
  else
    printf '    '
  fi
  if [ -n "$_v$_d" ]; then
    printf '%s%-20s%s' "$(_ui_o 1)" "$_n" "$(_ui_o 0)"
  else
    printf '%s%s%s' "$(_ui_o 1)" "$_n" "$(_ui_o 0)"
  fi
  if [ -n "$_v" ]; then
    if [ -n "$_d" ]; then
      printf ' %s%-12s%s' "$(_ui_o 36)" "$_v" "$(_ui_o 0)"
    else
      printf ' %s%s%s' "$(_ui_o 36)" "$_v" "$(_ui_o 0)"
    fi
  elif [ -n "$_d" ]; then
    printf ' %-12s' ''
  fi
  if [ -n "$_d" ]; then
    printf ' %s%s%s' "$(_ui_o 2)" "$_d" "$(_ui_o 0)"
  fi
  printf '\n'
}

# ui_total <N> <U> <R> <K> [detalle]: resumen con el mismo código de letras
# (omite ceros). El detalle opcional se agrega al final (p. ej. espacio).
ui_total() {
  [ "${BELKA_QUIET:-0}" = 1 ] && return 0
  _s=''
  for _p in "N:${1:-0}:1;32" "U:${2:-0}:1;34" "R:${3:-0}:1;31" "K:${4:-0}:1;33"; do
    _l=${_p%%:*}; _r=${_p#*:}; _k=${_r%%:*}; _c=${_r#*:}
    [ "$_k" -gt 0 ] || continue
    _s="${_s}${_s:+  }$(_ui_o '1;34')[$(_ui_o 0)$(_ui_o "$_c")${_l}$(_ui_o 0)$(_ui_o '1;34')]$(_ui_o 0) ${_k}"
  done
  [ -n "$_s" ] || _s='sin cambios'
  printf ' %s*%s Total: %s' "$(_ui_o '1;32')" "$(_ui_o 0)" "$_s"
  [ -z "${5:-}" ] || printf '  %s' "$5"
  printf '\n'
}

# ui_legend: explica las letras (para la ayuda y para -v)
ui_legend() {
  ui_head 'ESTADOS'
  printf '  %s[N]%s nuevo   %s[U]%s actualiza   %s[R]%s elimina   %s[K]%s sin cambios\n' \
    "$(_ui_o '1;32')" "$(_ui_o 0)" "$(_ui_o '1;34')" "$(_ui_o 0)" \
    "$(_ui_o '1;31')" "$(_ui_o 0)" "$(_ui_o '1;33')" "$(_ui_o 0)"
}

#!/bin/sh
# build.sh - regenera los bloques embebidos de bin/belka.
#
# bin/belka incluye copias byte a byte de:
#   belka-toml.awk   -> heredoc BELKA_DC_AWK_EOF
#   belka.toml       -> heredoc BELKA_DC_TOML_EOF
#   bin/belka-ui.sh  -> heredoc BELKA_UI_EOF
#
# Editá esas fuentes y corré ./build.sh; solo cambian las secciones embebidas.
# El heredoc agrega un salto de línea extra que belka_dc_trim_final_newline
# elimina en tiempo de ejecución, por eso se inyecta la fuente seguida de una
# línea en blanco antes del marcador de cierre.

set -u

root=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd) || exit 1
belka=$root/bin/belka
src_awk=$root/belka-toml.awk
src_toml=$root/belka.toml
src_ui=$root/bin/belka-ui.sh

for f in "$belka" "$src_awk" "$src_toml" "$src_ui"; do
    [ -f "$f" ] || { printf 'build.sh: falta %s\n' "$f" >&2; exit 1; }
done

tmp=$root/bin/.belka.build.$$
trap 'rm -f "$tmp"' EXIT HUP INT TERM

awk -v awk_src="$src_awk" -v toml_src="$src_toml" -v ui_src="$src_ui" \
    -v awk_m=BELKA_DC_AWK_EOF -v toml_m=BELKA_DC_TOML_EOF -v ui_m=BELKA_UI_EOF '
BEGIN {
    map[awk_m] = awk_src
    map[toml_m] = toml_src
    map[ui_m] = ui_src
}
{
    if (skip != "") {
        if ($0 == skip) { print; skip = "" }
        next
    }
    print
    for (m in map) {
        if (index($0, m) > 0 && $0 != m && index($0, "<<") > 0) {
            while ((getline line < map[m]) > 0) print line
            close(map[m])
            print ""
            skip = m
            seen[m] = 1
            break
        }
    }
}
END {
    rc = 0
    if (skip != "") {
        print "build.sh: falta el marcador de cierre " skip > "/dev/stderr"
        rc = 1
    }
    for (m in map) {
        if (!seen[m]) {
            print "build.sh: no se encontro el bloque " m > "/dev/stderr"
            rc = 1
        }
    }
    exit rc
}' "$belka" > "$tmp" || exit 1

chmod +x "$tmp"
mv -f "$tmp" "$belka"
printf 'build.sh: bin/belka regenerado desde las fuentes embebidas\n'

# belka-toml.awk - lector del subconjunto de TOML que usa belka.toml
#
# Uso:    awk -f belka-toml.awk belka.toml
# Salida: una línea por valor, "clave<TAB>valor"
#   escalares:  external.helix<TAB>github:helix-editor/helix
#   listas:     repos[]<TAB>https://...      (una línea por elemento)
#
# Subconjunto soportado:
#   - comentarios con # (también al final de una línea)
#   - secciones [nombre] y [nombre.sub]
#   - clave = "texto" | true | false | número
#   - claves simples con punto o + (external.heroic-games-launcher.librewolf)
#   - clave = [ "lista", "de", "textos" ]  (en una línea o en varias)
# No soporta: tablas en una línea { }, comillas con escapes, textos
# de varias líneas, claves entre comillas.
#
# Termina con código 1 y un mensaje en stderr si encuentra algo que no entiende.

function strip(s,   i, c, q, out) {
  q = 0; out = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\"") q = !q
    else if (c == "#" && !q) break
    out = out c
  }
  return out
}

function trim(s) {
  sub(/^[ \t\r]+/, "", s)
  sub(/[ \t\r]+$/, "", s)
  return s
}

function close_idx(s,   i, c, q) {
  q = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\"") q = !q
    else if (c == "]" && !q) return i
  }
  return 0
}

function emit_array(path, body,   s) {
  while (match(body, /"[^"]*"/)) {
    s = substr(body, RSTART + 1, RLENGTH - 2)
    printf "%s[]\t%s\n", path, s
    body = substr(body, RSTART + RLENGTH)
  }
}

function fail(msg) {
  print "belka-toml: línea " NR ": " msg | "cat 1>&2"
  exit 1
}

{
  line = trim(strip($0))

  if (inarr) {
    buf = buf " " line
    c = close_idx(buf)
    if (c) {
      emit_array(arrpath, substr(buf, 1, c - 1))
      inarr = 0
    }
    next
  }

  if (line == "") next

  if (line ~ /^\[[A-Za-z0-9_.+-]+\]$/) {
    section = substr(line, 2, length(line) - 2)
    if (section == "arch" || section ~ /^arch\./) {
      fail("la sección [arch] ya no está soportada; quitala de belka.toml")
    }
    next
  }

  if (line ~ /^[A-Za-z0-9_.+-]+[ \t]*=/) {
    key = line; sub(/[ \t]*=.*/, "", key)
    val = line; sub(/^[^=]*=[ \t]*/, "", val)
    path = (section == "") ? key : section "." key

    if (val ~ /^\[/) {
      buf = substr(val, 2)
      c = close_idx(buf)
      if (c) emit_array(path, substr(buf, 1, c - 1))
      else { inarr = 1; arrpath = path }
      next
    }
    if (val ~ /^"[^"]*"$/) {
      print path "\t" substr(val, 2, length(val) - 2)
      next
    }
    if (val ~ /^(true|false|-?[0-9]+)$/) {
      print path "\t" val
      next
    }
    fail("valor no soportado: " val)
  }

  fail("línea no reconocida: " line)
}

END {
  if (inarr) {
    print "belka-toml: lista sin cerrar: " arrpath | "cat 1>&2"
    exit 1
  }
}

# Auditoría del script `bin/belka`

> **Alcance**: `/home/ezequiel/Proyectos/Belka/bin/belka` (v2.0.1).
> Nota: el pedido original indicaba `/bin/belka`, ruta que **no existe** en este sistema; se auditó el script del repositorio (idéntico al instalado en `~/.local/belka/bin/belka`).
> **Modo**: solo lectura sobre el original. No se ejecutó el script original; solo análisis estático (`bash -n`, `sh -n`, `dash -n`, `busybox sh -n`) y fragmentos aislados sin efectos secundarios.
> **Correcciones propuestas**: cada snippet es código completo y ejecutable (sin placeholders), verificado con `bash -n` y `sh -n` antes de incluirse; los de lógica no trivial además se probaron funcionalmente (ver §3). Usan únicamente variables y funciones que existen en el script o que el propio snippet define.
> **Validación POSIX y sandbox**: en Gentoo `/bin/sh` es bash, por lo que la validez POSIX se verificó con `dash -n`, `busybox sh -n` y `shellcheck -s sh -x` vía `nix-shell` (sin instalar nada en el sistema). Los hallazgos corregidos se probaron además ejecutando la copia con el shebang original, con `dash` y con `busybox sh` en una suite de 16 casos de sandbox (ver §3). Los bugs detectados en las pruebas se registraron como hallazgos nuevos (H-24 a H-29) y se corrigieron en la misma pasada.
> **Reglas de verificación aplicadas**: (1) todo cambio de firma/contrato se verificó con `grep -n` sobre **todos** los call sites de la copia final (lista en `CAMBIOS_BELKA.md` §5); (2) las pruebas funcionales usan valores **distintos** de los defaults (`cat=Development`, `term=Y`); (3) los fixes que persisten datos se probaron con el ciclo completo escribir → leer con `grep` sobre el archivo real → reutilizar (manifiesto y config); (4) `diff -u` original vs copia verificado hunk por hunk contra la tabla de `CAMBIOS_BELKA.md` (43 hunks, todos con fila).

---

## 1. Resumen ejecutivo

`bin/belka` es un gestor de paquetes tipo tarball/AppImage en POSIX `sh` puro (~2677 líneas): descarga un índice TSV remoto, instala/actualiza/elimina binarios en un prefijo (`~/.local/belka` o `/usr/local/belka`), mantiene manifiestos por paquete, genera `.desktop` e iconos, y soporta rollback y actualizaciones delta vía `zsync`.

**Puntaje general: 7,5 / 10.** Es un script POSIX notablemente disciplinado (nada de `eval`, nada de `source`, prefijos tipo `local`, `mktemp` seguro, validación de nombres, `trap` de limpieza, códigos de salida tipo sysexits). Pierde puntos por bugs funcionales concretos, dos huecos de "hardening" frente a tarballs maliciosos y fricción de portabilidad GNU-only.

**Los 3 problemas más importantes:**

1. 🟠 **H-01** — `belka update <pkg> <tarball> --system` (y con `-j`) está **roto siempre**: se re-invoca `install` con los flags concatenados en un solo argumento (`"-f -s"`) y `getopts` aborta con `opcion invalida: - `. Reproducido de forma aislada.
2. 🟠 **H-02** — El escaneo de seguridad del tar valida nombres de miembros y destinos de symlink **absolutos**, pero **no destinos de symlink relativos con `..`**; un tarball puede dejar enlaces que escapan del prefijo. El filtro corregido se probó con un listado simulado: detecta los 4 casos de escape y deja pasar el enlace legítimo.
3. 🟠 **H-03** — Inyección en el `.desktop` generado: el `Exec=` se construye con nombres de archivo del tarball sin escapar, y el `Name=` se copia del `.desktop` del paquete; un paquete malicioso puede inyectar claves/comandos extra.

No se detectaron hallazgos 🔴 críticos (no hay `eval`/`source`, ni `rm -rf` sobre variables vacías o sin validar, ni ejecución remota automática). La postura de seguridad depende por diseño de que `sha256` y la firma GPG en el índice son **opcionales** (solo WARN si faltan) — ver H-04.

---

## 2. Información del script

| Atributo | Valor |
|---|---|
| Ruta | `/home/ezequiel/Proyectos/Belka/bin/belka` |
| Versión | `2.0.1` (línea 3) |
| Shebang | `#!/bin/sh` (línea 1) — POSIX sh |
| Líneas | 2677 |
| Subcomandos | `install/add`, `remove/rm/uninstall`, `update`, `upgrade`, `list/ls`, `search/find`, `info/show`, `verify/check`, `rollback`, `help` (líneas 2656-2673) |
| Entradas | args CLI (con `getopts` por subcomando), env (abajo), stdin/tty (confirmaciones y selección interactiva, líneas 503, 606, 2004), índice TSV remoto (`BELKA_INDEX_URL`) |
| Salidas | stdout (tablas/JSON/barra de progreso — ⚠ ver H-09), stderr (logs), archivos (ver efectos) |

**Variables de entorno leídas**: `BELKA_PREFIX`, `BELKA_STATE_DIR`, `BELKA_CACHE_DIR`, `BELKA_INDEX_URL`, `BELKA_INDEX_TTL`, `BELKA_CONFIG`, `BELKA_NO_ZSYNC`, `BELKA_SYSTEM` (línea 12; además `-s`), `BELKA_OPT_TYPE`/`BELKA_OPT_EXEC`/`BELKA_OPT_ZSYNC` (internas, seteadas por flags), `TMPDIR`, `HOME`, `XDG_CACHE_HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `BELKA_P_APP_NAME` (interna, exportada en 1887). Config persistente: `~/.config/belka/config` (o `$BELKA_CONFIG`, línea 160).

**Dependencias externas** (todas resueltas con `command -v` cuando hay fallback): obligatorias `awk sed grep find tar printf mktemp dirname basename sort head od wc tr cut date stat uname`; descargar `wget` o `curl`; hash `sha256sum`/`shasum`/`openssl` (238-247); opcionales `file`, `unzip`, `zstd`, `bzip2`/`bunzip2`, `xz`/`unxz`, `gpg` (1080), `unsquashfs` (944), `zsync` (1656/1753), `readelf`/`strings` (1613), `update-desktop-database` (1363), `gtk-update-icon-cache` (1367).

**Efectos sobre el sistema**: crea `mkdir -p` de prefix/state/cache (223); descarga índice, tarballs y firmas por red (HTTP/HTTPS y `file://`); extrae tarballs/zip/AppImages; escribe árbol de paquete en `$BELKA_PREFIX/pkg/...`, symlinks en `$PREFIX/bin`, manifiestos en `$STATE_DIR/<pkg>/{manifest,files}`; escribe `.desktop` en `~/.local/share/applications` o `/usr/share/applications` e iconos en hicolor; edita `~/.config/belka/config` (411-419); borra archivos listados en `files` al desinstalar. **No** usa `eval`, no interpreta datos externos como código, no toca `/etc`, no requiere root salvo `--system`.

---

## 3. Resultados del análisis estático

| Herramienta | Estado | Resultado |
|---|---|---|
| `bash -n` | ✅ Disponible | **Sin errores de sintaxis** en el script original ni en la copia (tras cada edit y al final). |
| `sh -n` (`/bin/sh` → bash) | ✅ Disponible | Ídem (no valida POSIX en Gentoo; solo sintaxis bash). |
| `dash -n` (vía `nix-shell`) | ✅ Ejecutado | **Sin errores de sintaxis** en original y copia. |
| `busybox sh -n` (vía `nix-shell`) | ✅ Ejecutado | **Sin errores de sintaxis** en original y copia. |
| `shellcheck -s sh -x -f gcc` (vía `nix-shell`, v0.11.0) | ✅ Ejecutado | Copia: **37 notes, 0 warnings, 0 errores** (original: 43 notes). Los notes (SC2086 sobre `$BELKA_NORMED` re-split intencional, SC2031, SC2012, SC1003) son preexistentes; **ninguna nota nueva** en las regiones editadas. |
| `shfmt -d` (vía `nix-shell`, v3.14.1) | ⚠️ Difiere | Solo reindentación global; por regla de cambios mínimos **no se reformatea** (no aplicable). |

**Pruebas de regresión sobre `belka.fixed`** (sandbox `mktemp`-like bajo `/tmp/opencode` con `HOME`/`XDG_*`/`BELKA_*` aislados, índice `file://` local, sin red; 16 casos; ejecutadas **tres veces**: con el shebang del script, con `INTP=dash` y con `INTP="busybox sh"` sobre la misma suite — **16/16 OK en los tres intérpretes**):

| Caso | Resultado |
|---|---|
| `install -f demo` (índice `file://` con sha) | rc=0, symlink + manifest con `cat`/`term` (H-10) ✅ |
| `list` y `-j list` | tabla y JSON correctos ✅ |
| `verify demo` | rc=0 ✅ |
| `update -n demo <tarball>` (H-01, re-exec) | rc=0, dry-run OK ✅ |
| `update demo <tarball>` | rc=0, instala (comportamiento original: paquete nuevo con id del tarball) ✅ |
| `upgrade -y` (índice con versión nueva) | rc=0, 1.0 → 1.2 ✅ |
| `rollback demo` | rc=0, vuelve a 1.0 con `cat=Utility term=N` preservados (H-10) ✅ |
| `belka --no-zsync upgrade -y` (H-16) | rc=0, opción aceptada ✅ |
| `remove demo` | rc=0, state y prefix limpios ✅ |
| tarball con `symlink -> ../../outside` (H-02) | rc=4, "tar contiene enlaces inseguros" ✅ |
| `BELKA_REQUIRE_SHA=1` + fila sin sha (H-04a) | rc=3 con mensaje del gate; sin variable rc=0 con WARN ✅ |
| `BELKA_REQUIRE_HTTPS=1` + `http://` (H-04b) | rc=2 con mensaje del gate; sin variable falla por red (no por gate) ✅ |
| `-j search` (H-18.2) | JSON válido ✅ |
| `install -e ../evil` (H-20) | aborta con "nombre de ejecutable invalido" ✅ |
| fila de índice con `sha256=-` (H-24) | sin variables: rc=0 con WARN "sin checksum"; con `BELKA_REQUIRE_SHA=1`: rc=3 con mensaje del gate; `verify`: rc=0 ✅ |
| `update demo <tarball>` (H-25) | actualiza `demo` in situ a 1.1 (no crea `demo-1.1`); `manifest.bak`=1.0; rollback → 1.0; verify rc=0 ✅ |
| `update -n demo <tarball>` y tarball sin forma `<pkg>-<ver>` (H-25) | dry-run dice "demo"; mismatch → WARN y `version=local` ✅ |

**Segunda suite de reglas** (`/tmp/opencode/rules_test.sh`; 28 verificaciones; valores **distintos de los defaults** y ciclos escribir→leer→reutilizar sobre archivos reales):

| Grupo | Verificaciones | Resultado |
|---|---|---|
| T1: H-25 update in situ + rollback (ciclo completo) | 8 | ✅ 8/8 |
| T2: H-25 dry-run y tarball sin versión inferible | 4 | ✅ 4/4 |
| T3a: H-10 con `cat=Development term=N` (no-default): manifiesto escrito, leído con `grep`, reutilizado en upgrade y rollback; `.desktop` `Categories=Development` persiste | 10 | ✅ 10/10 |
| T3b: H-10 con `term=Y` (no-default): `.desktop` suprimido, `term=Y` en manifiesto | 3 | ✅ 3/3 |
| T4: H-22 ciclo config (escribir vía prompt `<user>` → leer con `grep` → reutilizar en install sin variable) | 3 | ✅ 3/3 |

Esta suite detectó los hallazgos H-26, H-27, H-28 y H-29 (y el error de versión de H-25), corregidos en la misma pasada; ver §4.
| `bash -n` + `sh -n` + `dash -n` + `busybox sh -n` sobre la copia completa | sin errores (tras cada edit y al final) ✅ |
| sha256 del original tras todo el proceso | sin cambios ✅ |

**Observación adicional detectada en las pruebas** → registrada como hallazgo **H-24** (ver §4): el `read` con `IFS=$'\t'` de `belka_index_lookup` (línea 513 del original) trata el tab como IFS-whitespace, así que **un campo vacío intermedio colapsa** y desplaza las columnas siguientes. Corregido en la misma pasada usando la convención existente `-` para las columnas vacías del índice, sin cambiar el formato de los datos.

**Verificación de los snippets de corrección** (obligatorio antes de incluirlos en §4): los 21 fragmentos pasaron `bash -n` y `sh -n` en archivos temporales bajo `/tmp/opencode/h*.sh`. Además se probaron funcionalmente, con datos simulados y sin efectos sobre el sistema:

| Snippet | Prueba funcional | Resultado |
|---|---|---|
| H-02 | Listado simulado de `tar -tvf` con 4 escapes (absoluto, `../../`, `a/../b`, hardlink `..`) + control negativo | Detecta los 4, deja pasar el legítimo ✅ |
| H-05 | Selección con `"2"`, `"9;e"` y `""` | Validación y fallback correctos ✅ |
| H-07 | `stat -c '%y'` + awk en Linux | Fecha ISO correcta ✅ |
| H-09 | `belka_progress` con nivel 2 / nivel 1 (`-q`) / JSON | Imprime solo en nivel 2 y por stderr ✅ |
| H-11 | `belka_normargs -f -s "pkg.tar.gz"` + guardia con arg con `\n` | Split correcto; `DIE` en arg con salto ✅ |
| H-18 | `belka_jesc` con `"`/`\`/`\r`/`\t` y JSON de `search` con índice simulado | Escapes correctos, JSON válido ✅ |
| H-19 | JSON de `upgrade` con nombre `pkg-con "quote"` | `["pkg-con","\"quote\"","pkg-normal"]` ✅ |
| H-21 | Mapa bin→paquete con `firefox`, `firefox-esr`, AppImage | Match exacto, sin falsos positivos ✅ |

**Falso positivo descartado**: la sospecha inicial de que el `while` de `belka_remove_pkg` (813-848) perdía el contador de progreso por correr en subshell es **incorrecta** — `_belka_rm_curr` solo se usa *dentro* del bucle (843-847); tras el bucle no se lee. Ídem, el pre-cálculo de `-print` implícito en `find . -type f -o -type l` (769) es correcto en GNU/POSIX find.

---

## 4. Hallazgos

### Tabla resumen

| ID | Sev. | Categoría | Línea(s) | Título |
|---|---|---|---|---|
| H-01 | 🟠 | Robustez | 1891-1898, 1491-1498 | Re-invocación de `install` con flags concatenados rompe `getopts` |
| H-02 | 🟠 | Seguridad | 589-613 | Symlinks relativos con `..` en el tar no se rechazan |
| H-03 | 🟠 | Seguridad | 1324-1354 | Inyección de claves/comandos en el `.desktop` generado |
| H-04 | 🟠 | Seguridad | 9, 1075-1077, 259-277 | Integridad opcional: sha solo WARN, `http://` permitido para índice y paquetes |
| H-05 | 🟡 | Seguridad/Robustez | 502-506 | Selección interactiva inyecta input del tty en `sed` (GNU `e`) y no valida numérico |
| H-06 | 🟡 | Robustez | 708-711, 1109, 1125, 783 | Fallo silencioso en el filelist → paquete con `files` vacío (irremovible) |
| H-07 | 🟡 | Portabilidad | 2279-2283, 626, 1199 | GNU-only: `date -r ARCHIVO`, `stat -c`, `tar --zstd` |
| H-08 | 🟡 | Robustez | 1042, 1629 | `curl` sin `--max-time` puede colgar indefinidamente |
| H-09 | 🟡 | Corrección | 109-113, 810, 2035-2054 | Barra de progreso a stdout y no respeta `-q` |
| H-10 | 🟡 | Corrección | 532-548, 1183-1184, 1820, 2148 | Rollback pierde categoría/terminal: el manifiesto no persiste CAT/TERM |
| H-11 | 🟡 | Corrección | 1491-1498 (×9) | Normalización vía `IFS`+`set --` rompe argumentos con salto de línea |
| H-12 | 🟡 | Robustez | 769-771, 773-781 | Borrado previo sin respaldo: si la copia masiva falla se pierde el archivo existente |
| H-13 | 🟢 | Mantenibilidad | 755-786 vs 1174 | Docstring de `belka_install_files` no coincide con la firma real |
| H-14 | 🟢 | Mantenibilidad | 1651-1711, 2176-2182, 1888 | Código muerto: `belka_appimage_delta_update`, `belka_installed_names`, `BELKA_IS_LOCAL_UPDATE` |
| H-15 | 🟢 | Corrección | 516-519 | `[ a ] || [ b ] && c` funciona pero es frágil/ilegible |
| H-16 | 🟢 | Robustez | 2525-2540, 2583, 2623-2645 | `--no-zsync` documentado pero no implementado; `-a/--all` sin handler; `--exec=` ausente |
| H-17 | 🟢 | Robustez | 1197-1228, 1356 | Se registra en `files` rutas aunque `cp` haya fallado |
| H-18 | 🟢 | Corrección | 310-319, 2325-2342 | JSON: `belka_jesc` no escapa CR; `search` no escapa backslash |
| H-19 | 🟢 | Corrección | 2057-2065 | JSON de `upgrade` sin escapar nombres de paquetes |
| H-20 | 🟢 | Seguridad | 617, 630-652, 1512 | `-e/--exec` no valida `/` ni `..` → escribe fuera del staging |
| H-21 | 🟢 | Rendimiento | 2258-2268 | `list` escanea todos los symlinks por cada paquete (O(n·m) con procesos) |
| H-22 | 🟢 | Robustez | 409-419 | Reescritura del config puede fusionar líneas si el archivo no termina en `\n` |
| H-23 | 🟢 | Mantenibilidad | 854-874 | Dos docstrings pegadas; la de `belka_extract_metadata` quedó "dentro" de `perform_install` |
| H-24 | 🟡 | Corrección | 513 | `read` con IFS=tab colapsa campos vacíos intermedios del índice TSV (desplazamiento de columnas) |
| H-25 | 🟠 | Corrección | 1891-1901, 1530-1551 | `update <pkg> <tarball>` instala un paquete **distinto** de `<pkg>` (id derivado del tarball) |
| H-26 | 🟡 | Corrección | 1183-1185 | El call site de `belka_write_manifest` pasaba 9 args: el manifiesto siempre registraba `cat=Utility term=N` |
| H-27 | 🟡 | Corrección | 1891-1901 | `update <pkg> <tarball>` pierde `cat`/`term` del paquete anterior (reset a los defaults) |
| H-28 | 🟡 | Corrección | 9, 2619-2625 | Precedencia env > config > default rota: el default se aplica antes de capturar el entorno y pisa el config |
| H-29 | 🟡 | Corrección | 2130-2135 | `rollback` descarga a un temporal sin extensión: `belka_extract` (despacha por nombre) siempre fallaba fuera del cache |

**Total: 29 hallazgos — 🔴 0 · 🟠 5 · 🟡 13 · 🟢 11**

---

### H-01 — Re-invocación de `install` con flags concatenados rompe `getopts` 🟠

**Categoría**: Robustez · **Ubicación**: 1891-1898 (origen), 1491-1498 y 1503-1519 (receptor)

**Estado**: ✅ aplicado en `belka.fixed` (verificado: `update -n <pkg> <tarball>` termina rc=0 en sandbox).

**Problema**: en la actualización desde tarball local, `belka_cmd_update` acumula las banderas en *una sola cadena* y la re-invocación se re-parsea a través de `belka_normargs`, que no separa `" -f -s"` en opciones discretas (solo divide por `\n`). Al llegar a `getopts`, el espacio dentro del argumento se interpreta como opción inválida y el comando aborta. Verificado de forma aislada: `getopts` sobre `"-f -s"` produce `opcion invalida: - `. Consecuencia: `belka update <pkg> <tarball> --system`, `--dry-run`, `-j` o `-v` **fallan siempre**, aunque los flags sin combinar (`-f` solo) funcionan.

**Código actual**:
```sh
_belka_upd_args="-f"
[ "$BELKA_SYSTEM" -eq 1 ] && _belka_upd_args="$_belka_upd_args -s"
[ "$BELKA_DRY_RUN" -eq 1 ] && _belka_upd_args="$_belka_upd_args -n"
...
"$_belka_self" install "$_belka_upd_args" "$2"        # re-invoca: install "-f -s" pkg.tar
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n` — reemplaza las líneas 1891-1899 de `belka_cmd_update`; las banderas viajan como argumentos separados):

```sh
_belka_upd_tar=$2
set -- install -f
[ "$BELKA_SYSTEM" -eq 1 ] && set -- "$@" -s
[ "$BELKA_DRY_RUN" -eq 1 ] && set -- "$@" -n
[ "$BELKA_JSON" -eq 1 ] && set -- "$@" -j
case $BELKA_LOG_LEVEL in
    1) set -- "$@" -q ;;
    3) set -- "$@" -v ;;
esac
set -- "$@" "$_belka_upd_tar"
"$_belka_self" "$@"
return $?
```

---

### H-02 — Symlinks relativos con `..` en el tar no se rechazan 🟠

**Categoría**: Seguridad · **Ubicación**: 589-613

**Estado**: ✅ aplicado en `belka.fixed` (verificado: tarball con `bin/escape -> ../../outside` rechazado con rc=4 y mensaje "enlaces inseguros").

**Problema**: `belka_extract` inspecciona el TOC del tar para rechazar (a) nombres de miembro con componentes `..` o absolutos (591) y (b) destinos de symlink/hardlink **absolutos** (595-612, solo `tgt ~ /^\//`). No se valida que el *destino* del symlink no contenga `..`. Un tarball con `bin/foo -> ../../etc/...` pasa todos los filtros: el symlink queda instalado dentro del prefijo apuntando fuera de él, y operaciones posteriores que lo siguen (`belka_pick_icon` usa `find -L`, línea 895) pueden leer archivos fuera del paquete. El contenido extraído **no** se copia fuera, pero el árbol instalado queda con un enlace trampolín.

**Código actual**:
```awk
/^l/ && / -> / {
    n = split($0, parts, " -> ")
    tgt = parts[n]
    gsub(/^[ \t]+|[ \t]+$/, "", tgt)
    if (tgt ~ /^\//) bad = 1      # solo rechaza destino absoluto
}
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado con listado simulado: detecta `-> /abs`, `-> ../../etc/passwd`, `-> a/../b` y hardlink `link to ../../outside`; deja pasar `-> bin/other` — reemplaza las líneas 595-613):

```sh
LC_ALL=C tar -tvf "$2" 2>/dev/null | awk '
    /^l/ && / -> / {
        n = split($0, parts, " -> ")
        tgt = parts[n]
        gsub(/^[ \t]+|[ \t]+$/, "", tgt)
        if (tgt ~ /^\// || tgt ~ /(^|\/)\.\.(\/|$)/) bad = 1
    }
    /^h/ && / link to / {
        n = split($0, parts, " link to ")
        tgt = parts[n]
        gsub(/^[ \t]+|[ \t]+$/, "", tgt)
        if (tgt ~ /^\// || tgt ~ /(^|\/)\.\.(\/|$)/) bad = 1
    }
    END { exit (bad ? 1 : 0) }
' || {
    belka_log ERROR "tar contiene enlaces inseguros: $2"
    return 1
}
```

---

### H-03 — Inyección de claves/comandos en el `.desktop` generado 🟠

**Categoría**: Seguridad · **Ubicación**: 1324-1340 (rama con `.desktop` original), 1343-1354 (heredoc)

**Estado**: ✅ aplicado en `belka.fixed`, con dos ajustes sobre este snippet: (a) el filtro del nombre de ejecutable es una **whitelist** (`*[!A-Za-z0-9._+-]*`), mas segura que la blacklist; (b) si el nombre es inseguro se omite solo el `.desktop` (con WARN) y el symlink se conserva con su nombre original, evitando un symlink con nombre vacio. El bloque reemplazado es 1317-1368 (absorbe el registro en `files`, el log y `update-desktop-database`/`gtk-update-icon-cache`, que pasan a ejecutarse solo si la escritura del `.desktop` tuvo exito).

**Problema**: tres fuentes sin saneamiento alimentan el `.desktop`:
1. `Exec=` se construye con `_belka_bin_name`, que es el `basename` de un archivo **elegido por el tarball** (1242-1252, 1297). Un nombre tipo `x"; rm -rf ~; #` produce `Exec=".../x"; rm -rf ~; #"` — los parsers de `.desktop` ejecutan el contenido de `Exec=` con quoting tipo shell al lanzar la app.
2. `Name=` (1346) puede venir del `.desktop` original del paquete (1324-1325). Un `Name=` con `\n` incrustado permite inyectar claves adicionales (`Exec=`, `TryExec=`) *antes* del `Exec=` legítimo; muchos parsers toman la primera ocurrencia.
3. `Categories=${_belka_p_cat};` (1349) viene de un campo del índice TSV sin validar.

El nombre del paquete sí se valida (`*/*|*..*|.*`, líneas 1429/1454/1470), pero **no se filtran comillas ni saltos de línea**. Requiere un paquete malicioso (mismo modelo de amenaza que ya instala binarios), pero convierte un tarball "que solo corre al abrirlo" en ejecución con argumentos arbitrarios del atacante y alcanza a metadatos del índice.

**Código actual**:
```sh
cat <<EOF2 > "$_belka_desk_file"
[Desktop Entry]
Type=Application
Name=$_belka_d_name
Exec="$BELKA_PREFIX/bin/${_belka_bin_name%.AppImage}"
Terminal=$_belka_term_val
Categories=${_belka_p_cat};
EOF2
```

**Corrección aplicada** (verificado con `bash -n` y `sh -n`; la función `belka_desktop_sanitize` se define en el propio snippet y se ubicó donde estaban las docstrings pegadas de H-23, líneas 854-874; el bloque de escritura reemplaza las líneas 1317-1368, absorbiendo el registro en `files`, el log y las llamadas a `update-desktop-database`/`gtk-update-icon-cache`, que ahora solo corren si la escritura del `.desktop` tuvo éxito; el conflict-check de las líneas 1305-1309 queda fuera, sin duplicar):

```sh
# 1) Funcion nueva (en el lugar de las docstrings pegadas, lineas 854-874):
belka_desktop_sanitize() {
    printf '%s' "$1" | tr -d '\n\r"\\' | cut -c1-80
}

# 2) Reemplaza las lineas 1317-1368 de belka_perform_install (escritura del .desktop):
            _belka_term_val="false"
            [ "$BELKA_OPT_TERM" = "1" ] && _belka_term_val="true"

            _belka_d_name=$(belka_desktop_sanitize "${BELKA_P_APP_NAME:-$_belka_p_name}")
            if [ -n "$BELKA_MD_DESKTOP" ]; then
                _belka_orig_name=$(sed -n 's/^Name=//p' "$BELKA_MD_DESKTOP" | head -n 1)
                if [ -n "$_belka_orig_name" ]; then
                    _belka_d_name=$(belka_desktop_sanitize "$_belka_orig_name")
                fi
            fi
            _belka_p_cat=$(belka_desktop_sanitize "${_belka_p_cat:-Utility}")

            _belka_desktop_ok=1
            case $_belka_bin_name in
                ''|*[!A-Za-z0-9._+-]*)
                    belka_log WARN "nombre de ejecutable inseguro para .desktop: $_belka_bin_name; se omite el acceso directo"
                    _belka_desktop_ok=0
                    ;;
            esac

            if [ "$_belka_desktop_ok" -eq 1 ]; then
                if [ -n "$BELKA_MD_DESKTOP" ]; then
                    if awk -v exec="$BELKA_PREFIX/bin/${_belka_bin_name%.AppImage}" \
                           -v term="$_belka_term_val" -v name="$_belka_d_name" -v icon="$_belka_p_name" '
                        BEGIN { exec_done=0; term_done=0; name_done=0; icon_done=0 }
                        /^Exec=/     { print "Exec=" exec;     exec_done=1; next }
                        /^Terminal=/ { print "Terminal=" term; term_done=1; next }
                        /^Name=/     { print "Name=" name;     name_done=1; next }
                        /^Icon=/     { print "Icon=" icon;     icon_done=1; next }
                        { print }
                        END {
                            if (!exec_done) print "Exec=" exec
                            if (!term_done) print "Terminal=" term
                            if (!name_done) print "Name=" name
                            if (!icon_done) print "Icon=" icon
                        }
                    ' "$BELKA_MD_DESKTOP" > "$_belka_desk_file"; then
                        _belka_has_md=1
                    else
                        belka_log WARN "no se pudo escribir el .desktop de $_belka_p_name"
                    fi
                else
                    if cat <<EOF2 > "$_belka_desk_file"
[Desktop Entry]
Type=Application
Name=$_belka_d_name
Exec="$BELKA_PREFIX/bin/${_belka_bin_name%.AppImage}"
Terminal=$_belka_term_val
Categories=${_belka_p_cat};
EOF2
                    then
                        if [ -n "$BELKA_MD_ICON" ]; then
                            echo "Icon=$_belka_p_name" >> "$_belka_desk_file"
                        fi
                        _belka_has_md=1
                    else
                        belka_log WARN "no se pudo escribir el .desktop de $_belka_p_name"
                    fi
                fi

                printf '%s\n' "$_belka_desk_file" >> "$_belka_p_state/files"
                if [ "$_belka_has_md" -eq 1 ]; then
                    belka_log INFO "metadata grafica integrada (icono y/o .desktop)"
                else
                    belka_log INFO "acceso directo creado: $_belka_desk_file"
                fi

                command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$_belka_desk_dir"
                _belka_icon_cache_dir="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor"
                [ "$BELKA_SYSTEM" -eq 1 ] && _belka_icon_cache_dir="/usr/share/icons/hicolor"
                if [ "$_belka_has_md" -eq 1 ]; then
                    command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -q "$_belka_icon_cache_dir" >/dev/null 2>&1 || :
                fi
            fi
```

---

### H-04 — Integridad opcional: sha solo WARN y `http://` permitido 🟠

**Categoría**: Seguridad · **Ubicación**: 9 (URL por defecto), 1075-1077, 259-277

**Estado**: ⚠️ aplicado como **opt-in** en `belka.fixed` (ver H-04 abajo): `BELKA_REQUIRE_SHA=1` exige checksum y `BELKA_REQUIRE_HTTPS=1` rechaza HTTP plano. Los defaults siguen siendo WARN/tolerante para no romper flujos legítimos (instalacion por URL directa sin sha, HTTP). **Endurecer los defaults queda pendiente de decisión humana.**

**Problema**: el modelo de seguridad del gestor es "confía en el índice". Concretamente:
- Si la entrada del índice no tiene `sha256`, el paquete se instala igual con un solo `WARN` (1076). Un atacante que controle el índice (o un MITM, porque `BELKA_INDEX_URL` acepta `http://` sin más, línea 259) instala binarios arbitrarios.
- La firma GPG se omite silenciosamente si `gpg` no está (1091-1093), y el hash de la vía zsync también es best-effort (1694-1703).

No es un bug de implementación sino una decisión de diseño que conviene explicitar y endurecer: el mínimo defendible para un gestor de paquetes es *fallar* (no avisar) cuando no haya checksum, y exigir HTTPS por defecto.

**Código actual**:
```sh
else
    belka_log WARN "$_belka_p_name: sin checksum en el indice; no se verifica integridad"
fi
```

**Corrección aplicada — parte 1** (opt-in; verificado con `bash -n` y `sh -n`; reemplaza las líneas 1075-1077 — exige checksum solo si `BELKA_REQUIRE_SHA=1`):

```sh
    else
        if [ "${BELKA_REQUIRE_SHA:-0}" -eq 1 ]; then
            belka_log ERROR "$_belka_p_name: el indice no declara sha256; instalacion rechazada (BELKA_REQUIRE_SHA=1)"
            return $BELKA_EX_VERIFY
        fi
        belka_log WARN "$_belka_p_name: sin checksum en el indice; no se verifica integridad"
    fi
```

*(Parche más duro, pendiente de decisión: exigir checksum salvo exención explícita `BELKA_ALLOW_UNVERIFIED=1`:)*

```sh
    else
        if [ "${BELKA_ALLOW_UNVERIFIED:-0}" -ne 1 ]; then
            belka_log ERROR "$_belka_p_name: el indice no declara sha256; instalacion rechazada"
            belka_log ERROR "usa BELKA_ALLOW_UNVERIFIED=1 para aceptar paquetes sin checksum"
            return $BELKA_EX_VERIFY
        fi
        belka_log WARN "$_belka_p_name: sin checksum en el indice; no se verifica integridad (BELKA_ALLOW_UNVERIFIED=1)"
    fi
```

**Corrección aplicada — parte 2** (opt-in; verificado con `bash -n` y `sh -n`; inserta el gate al inicio de `belka_download`, línea 258 — rechaza HTTP plano solo si `BELKA_REQUIRE_HTTPS=1`):

```sh
belka_download() {
    case $1 in
        http://*)
            if [ "${BELKA_REQUIRE_HTTPS:-0}" -eq 1 ]; then
                belka_log ERROR "descarga por HTTP plano rechazada por seguridad (BELKA_REQUIRE_HTTPS=1): $1"
                belka_log ERROR "usa https:// o desactiva BELKA_REQUIRE_HTTPS para permitir HTTP"
                return $BELKA_EX_DOWNLOAD
            fi
            ;;
    esac
    case $1 in
        http://*|https://*)
            if command -v wget >/dev/null 2>&1; then
                wget -q --show-progress --timeout=10 --read-timeout=300 -O "$2" "$1"
            elif command -v curl >/dev/null 2>&1; then
                curl -# -fSL --connect-timeout 10 --max-time 300 -o "$2" "$1"
            else
                belka_log ERROR "se necesita wget o curl para descargar $1"
                return $BELKA_EX_DEP
            fi
            ;;
        file://*)
            cp "${1#file://}" "$2"
            ;;
        *)
            cp "$1" "$2"
            ;;
    esac
}
```

*(Parche más duro, pendiente de decisión: rechazar HTTP por defecto salvo `BELKA_ALLOW_HTTP=1`, con el cuerpo de `belka_download` sin cambios por detrás del gate.)*

**Nota de pruebas (regresión)**: con `BELKA_REQUIRE_SHA=1` y una entrada de índice sin sha, `install` termina rc=3 con el mensaje del gate; sin la variable, rc=0 con WARN. Con `BELKA_REQUIRE_HTTPS=1` y URL `http://`, rc=2 con el mensaje del gate; sin la variable, la descarga intenta normalmente. Limitación heredada del script original (detectada en las pruebas): el `read` con `IFS=$'\t'` de `belka_index_lookup` colapsa los campos vacíos, así que una fila con columna sha256 vacía y descripción no vacía desplaza las columnas y falla antes por "checksum invalido" (fail-safe); el gate alcanza a las filas cortas (menos de 4 columnas).

---

### H-05 — Selección interactiva inyecta el tty en `sed` (GNU `e`) 🟡

**Categoría**: Seguridad/Robustez · **Ubicación**: 502-506

**Estado**: ✅ aplicado en `belka.fixed`.

**Problema**: la respuesta del usuario se interpola literalmente en el *script* de sed. GNU sed implementa `e [cmd]`, que **ejecuta comandos de shell** (verificado: `sed -n '1e touch /tmp/opencode/demo2p'` crea el archivo). Con `_belka_ans='1e touch /tmp/x'`, el script generado es `1e touch /tmp/xp` y sed ejecuta `touch /tmp/xp`. El vector es la propia terminal del usuario (mismo uid), así que no cruza un límite de privilegios, pero: (a) es ejecución de comandos por inyección, (b) cualquier entrada no numérica produce errores crípticos de sed en vez de un reintento limpio.

**Código actual**:
```sh
printf "Selecciona una opción [1]: " >&2
read -r _belka_ans </dev/tty || _belka_ans=1
[ -z "$_belka_ans" ] && _belka_ans=1
_belka_l_line=$(printf '%s\n' "$_belka_l_lines" | sed -n "${_belka_ans}p")
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado: `"2"` selecciona la 2ª línea, `'9;e'` y `""` caen al default sin ejecutar nada — reemplaza las líneas 502-506):

```sh
printf "Selecciona una opción [1]: " >&2
read -r _belka_ans </dev/tty || _belka_ans=1
case $_belka_ans in
    ''|*[!0-9]*) _belka_ans=1 ;;
esac
[ "$_belka_ans" -ge 1 ] && [ "$_belka_ans" -le "$_belka_l_count" ] || _belka_ans=1
_belka_l_line=$(printf '%s\n' "$_belka_l_lines" | awk -v n="$_belka_ans" 'NR==n {print; exit}')
if [ -z "$_belka_l_line" ]; then
    _belka_l_line=$(printf '%s\n' "$_belka_l_lines" | head -n 1)
fi
```

---

### H-06 — Fallo silencioso del filelist → paquete irremovible 🟡

**Categoría**: Robustez · **Ubicación**: 708-711, 1109, 1125, 783

**Estado**: ✅ aplicado en `belka.fixed` (H-06.3 quedó fusionado dentro de la reescritura de `belka_install_files` de H-12).

**Problema**: `belka_build_filelist` (708-711) puede devolver una lista vacía sin que el código que la llama lo note: si `cd "$1"` falla, el `find` no corre pero el pipeline termina bien (el estado final es el de `sort`); su resultado se ignora en 1109 y 1125 (no hay `set -e`). La lista vacía hace que `belka_check_conflicts` no vea nada y que el dry-run informe 0 archivos. Más grave: `belka_install_files` genera el `files` definitivo con otro `find` (783) cuyo fallo tampoco se propaga — si el `cd`/`find` falla, se instala un paquete cuyo manifiesto de archivos está vacío y que **nunca podrá desinstalarse** (`remove` no borraría nada).

**Código actual**:
```sh
belka_build_filelist() {
    ( cd "$1" && find . \( -type f -o -type l \) -print ) |
        sed 's|^\./||' | LC_ALL=C sort > "$2"
}
...
belka_build_filelist "$_belka_p_staging" "$_belka_p_list"   # rc ignorado
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n`; las tres piezas del snippet reemplazan respectivamente la función 708-711, los call sites 1109/1125 y el final de `belka_install_files` 783-786):

```sh
# 1) Reemplaza la funcion belka_build_filelist completa (lineas 708-711).
# Ahora propagan el error y rechazan listas vacias.
belka_build_filelist() {
    ( cd "$1" && find . \( -type f -o -type l \) -print ) |
        sed 's|^\./||' | LC_ALL=C sort > "$2.tmp" || {
        rm -f "$2.tmp"
        return 1
    }
    if [ ! -s "$2.tmp" ]; then
        rm -f "$2.tmp"
        return 1
    fi
    mv "$2.tmp" "$2"
    return 0
}

# 2) Call sites en belka_perform_install (lineas 1109 y 1125):
if ! belka_build_filelist "$_belka_p_staging" "$_belka_p_list"; then
    belka_log ERROR "no se pudo generar la lista de archivos de $_belka_p_name"
    return $BELKA_EX_INSTALL
fi

# 3) Reemplaza el final de belka_install_files (lineas 783-786):
# si el manifiesto de archivos queda vacio, el paquete seria irremovible.
( cd "$1" && find . ! -type d 2>/dev/null ) | sed 's|^\./||' > "$_belka_if_installed"
if [ ! -s "$_belka_if_installed" ]; then
    belka_log ERROR "lista de archivos instalados vacia; revirtiendo cambios parciales"
    ( cd "$1" && find . -type f -o -type l 2>/dev/null ) | sed 's|^\./||' | while IFS= read -r _belka_if_g; do
        [ -n "$_belka_if_g" ] || continue
        rm -f "$BELKA_PREFIX/$_belka_if_g"
        belka_rmdir_chain "$_belka_if_g"
    done
    rm -f "$_belka_if_installed"
    return 1
fi
mv "$_belka_if_installed" "$3"
return 0
```

---

### H-07 — Portabilidad: utilidades GNU-only degradan funcionalidad 🟡

**Categoría**: Portabilidad · **Ubicación**: 2279-2283, 626, 1199

**Estado**: ✅ aplicado en `belka.fixed` (probado en Linux; rama BSD sin probar por falta de equipo, mantiene sintaxis documentada de `stat -f`).

**Problema**: el script se declara POSIX (`#!/bin/sh`) pero dependencias GNU se usan sin fallback multiplataforma:
- `date -r ARCHIVO` (2279): en GNU imprime la fecha de modificación del archivo; en BSD/macOS `-r` espera *segundos epoch* → error → el fallback `stat -c` (2281) también es GNU-only → la columna ACTUALIZADO siempre es `desconocida` en macOS/BSD.
- `tar --zstd` (626): no existe en BSD tar ni busybox; el fallback `zstd -dc | tar -xf -` de la misma línea lo salva, bien.
- `readlink -f` (1199): en macOS anterior a Ventura no existe; hay `|| printf`, bien pero degradado.

**Código actual**:
```sh
_belka_ls_date=$(date -r "$_belka_ls_d" -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null)
if [ -z "$_belka_ls_date" ]; then
    _belka_ls_date=$(stat -c "%y" "$_belka_ls_d" 2>/dev/null | awk '{print $1"T"$2"Z"}' | awk -F. '{print $1"Z"}')
    [ -z "$_belka_ls_date" ] && _belka_ls_date="desconocida"
fi
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado en Linux (`stat -c '%y'` → `2026-11-10T21:55:27Z`); en Darwin/BSD usa la sintaxis BSD — reemplaza las líneas 2279-2283):

```sh
_belka_ls_date=""
case $(uname -s 2>/dev/null) in
    Darwin|*BSD*)
        _belka_ls_date=$(LC_ALL=C stat -f '%Sm' -t '%Y-%m-%dT%H:%M:%SZ' "$_belka_ls_d" 2>/dev/null)
        ;;
    *)
        _belka_ls_date=$(LC_ALL=C stat -c '%y' "$_belka_ls_d" 2>/dev/null |
            awk '{print $1 "T" substr($2, 1, 8) "Z"}')
        ;;
esac
if [ -z "$_belka_ls_date" ]; then
    _belka_ls_date="desconocida"
fi
```

---

### H-08 — `curl` sin `--max-time` puede colgar 🟡

**Categoría**: Robustez · **Ubicación**: 1042, 1629

**Estado**: ✅ aplicado en `belka.fixed`.

**Problema**: `belka_download` sí acota tiempos (`--connect-timeout 10 --max-time 300` / `--timeout=10 --read-timeout=300`, líneas 262/264), pero las dos llamadas sueltas de `curl` **no tienen timeout alguno**: el HEAD para calcular tamaño (1042) y la API de GitHub para zsync (1629). Con un servidor tonto o red caída a medias, el proceso se queda colgado indefinidamente.

**Código actual**:
```sh
_belka_p_bytes=$(curl -sI "$_belka_p_url" 2>/dev/null | awk ...)
...
_belka_rz_json=$(curl -sSfL "$_belka_rz_api" 2>/dev/null) || return 1
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n`):

```sh
# Linea 1042 de belka_perform_install: HEAD de curl con timeout.
_belka_p_bytes=$(curl -sI --connect-timeout 5 --max-time 15 "$_belka_p_url" 2>/dev/null |
    awk '{ line = tolower($0) } line ~ /^content-length:/ {print $2; exit}' | tr -d '\r')

# Linea 1629 de belka_resolve_zsync_url: API de GitHub con timeout.
_belka_rz_json=$(curl -sSfL --connect-timeout 10 --max-time 60 "$_belka_rz_api" 2>/dev/null) || return 1
```

---

### H-09 — Barra de progreso a stdout y no respeta `-q` 🟡

**Categoría**: Corrección · **Ubicación**: 109-113, 810, 2035-2054

**Estado**: ✅ aplicado en `belka.fixed`. **Nota de comportamiento**: el progreso ahora sale por **stderr** y se suprime con `-q` y `-j`; quien parseara stdout capturaria el progreso hoy y dejaria de hacerlo.

**Problema**: `belka_progress` imprime con `\r` en **stdout** (109), aunque stdout es el canal de *datos* (JSON de `list`/`search`/`upgrade`). En `belka_cmd_upgrade` la barra corre incluso con `-q` (BELKA_LOG_LEVEL=1) y en modo `-j` (2035-2054), ensuciando la salida consumible. La combinación `\r` + JSON obliga al consumidor a filtrar.

**Código actual**:
```sh
printf '\r%-25.25s [%s] %3d%%' "$_belka_msg" "$_belka_bar" "$_belka_pct"
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado: imprime solo con `BELKA_LOG_LEVEL>=2`, por stderr; call sites 810 y 2035-2054 no requieren cambios — reemplaza la función completa, líneas 85-114):

```sh
belka_progress() {
    _belka_curr=$1
    _belka_tot=$2
    _belka_msg=$3

    [ "$BELKA_JSON" -eq 1 ] && return 0
    [ "$BELKA_LOG_LEVEL" -ge 2 ] || return 0
    [ "$_belka_tot" -eq 0 ] && return 0

    _belka_pct=$(( (_belka_curr * 100) / _belka_tot ))
    _belka_filled=$(( (_belka_curr * 40) / _belka_tot ))
    _belka_empty=$(( 40 - _belka_filled ))

    _belka_bar=""
    _belka_i=0
    while [ "$_belka_i" -lt "$_belka_filled" ]; do
        _belka_bar="${_belka_bar}#"
        _belka_i=$((_belka_i + 1))
    done

    _belka_i=0
    while [ "$_belka_i" -lt "$_belka_empty" ]; do
        _belka_bar="${_belka_bar}-"
        _belka_i=$((_belka_i + 1))
    done

    printf '\r%-25.25s [%s] %3d%%' "$_belka_msg" "$_belka_bar" "$_belka_pct" >&2

    if [ "$_belka_curr" -ge "$_belka_tot" ]; then
        printf '\n' >&2
    fi
}
```

---

### H-10 — Rollback pierde categoría y terminal 🟡

**Categoría**: Corrección · **Ubicación**: 532-548, 1183-1184, 1820, 2148

**Estado**: ✅ aplicado en `belka.fixed` (verificado: install → upgrade → rollback conserva `cat=Utility term=N`). Los call sites 1820 y 2148 no se tocaron: `BELKA_M_CAT`/`BELKA_M_TERM` pasan a poblarse.

**Problema**: `belka_manifest_read` solo carga `name/version/url/sha256/prefix/tarball/type/zsync/installed_at` (536-545); **no lee `cat` ni `term`** (que el manifiesto, de hecho, no escribe — `belka_write_manifest` 558-570 tampoco los persiste). En `belka_update_one` (1820) y `belka_cmd_rollback` (2148) la reinstalación pasa `$BELKA_M_CAT`/`$BELKA_M_TERM`, que quedan vacías → el `.desktop` restaurado pierde `Categories` (vuelve a `Utility`) y `Terminal` (vuelve a `N`). Un paquete de terminal reinstalado por rollback abre en GUI.

**Código actual**:
```sh
printf 'installed_at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$1"
# ... y en belka_manifest_read no hay case para cat/term
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n`; los call sites 1820 y 2148 quedan sin cambios porque `BELKA_M_CAT`/`BELKA_M_TERM` pasan a estar poblados):

```sh
# 1) Reemplaza la funcion belka_write_manifest completa (lineas 558-570).
# Ahora persiste cat y term, que el rollback necesita.
belka_write_manifest() {
    {
        printf 'name=%s\n' "$2"
        printf 'version=%s\n' "$3"
        printf 'url=%s\n' "$4"
        printf 'sha256=%s\n' "$5"
        printf 'prefix=%s\n' "$6"
        printf 'tarball=%s\n' "$7"
        printf 'type=%s\n' "$8"
        printf 'zsync=%s\n' "$9"
        printf 'cat=%s\n' "${10:-Utility}"
        printf 'term=%s\n' "${11:-N}"
        printf 'installed_at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } > "$1"
}

# 2) Reemplaza la funcion belka_manifest_read completa (lineas 531-548).
# Ahora lee cat y term, con defaults retrocompatibles.
belka_manifest_read() {
    BELKA_M_NAME='' BELKA_M_VERSION='' BELKA_M_URL='' BELKA_M_SHA='' BELKA_M_PREFIX=''
    BELKA_M_TARBALL='' BELKA_M_DATE='' BELKA_M_TYPE='' BELKA_M_ZSYNC=''
    BELKA_M_CAT='' BELKA_M_TERM=''
    [ -f "$1" ] || return 1
    while IFS='=' read -r _belka_r_key _belka_r_val; do
        case $_belka_r_key in
            name)         BELKA_M_NAME=$_belka_r_val ;;
            version)      BELKA_M_VERSION=$_belka_r_val ;;
            url)          BELKA_M_URL=$_belka_r_val ;;
            sha256)       BELKA_M_SHA=$_belka_r_val ;;
            prefix)       BELKA_M_PREFIX=$_belka_r_val ;;
            tarball)      BELKA_M_TARBALL=$_belka_r_val ;;
            type)         BELKA_M_TYPE=$_belka_r_val ;;
            zsync)        BELKA_M_ZSYNC=$_belka_r_val ;;
            cat)          BELKA_M_CAT=$_belka_r_val ;;
            term)         BELKA_M_TERM=$_belka_r_val ;;
            installed_at) BELKA_M_DATE=$_belka_r_val ;;
        esac
    done < "$1"
    [ -n "$BELKA_M_CAT" ] || BELKA_M_CAT='Utility'
    [ -n "$BELKA_M_TERM" ] || BELKA_M_TERM='N'
    return 0
}

# 3) Call site en belka_perform_install (lineas 1183-1184):
#    pasa cat y term para que el rollback los preserve.
belka_write_manifest "$_belka_p_state/manifest" "$_belka_p_name" "$_belka_p_version" \
    "$_belka_p_url" "$_belka_p_sha" "$BELKA_PREFIX" "$(basename "$_belka_p_src")" \
    "$_belka_p_type" "$_belka_p_zsync" "$_belka_p_cat" "$_belka_p_term"
```

---

### H-11 — Normalización de args rompe argumentos con salto de línea 🟡

**Categoría**: Corrección · **Ubicación**: 1491-1498 (patrón repetido en 9 comandos: 1491, 1542, 1842, 1946, 2086, 2193, 2301, 2371, 2449)

**Estado**: ✅ aplicado en `belka.fixed` (incluye `--exec=valor` y elimina `--all`, cubriendo la parte de H-16 sobre `normargs`). **Decision implicita**: un operando con `\n` ahora aborta con error de uso; soportarlo requeriria un separador NUL, pendiente de decisión.

**Problema**: `belka_normargs` junta los argumentos con `\n` y el receptor hace `IFS='\n'; set -- $BELKA_NORMED`. Cualquier *operando* que contenga un salto de línea (una ruta de tarball válida en Unix) se parte en dos argumentos y falla la validación `[ $# -eq 1 ]`. Es raro pero legal, y el error que produce es confuso.

**Código actual**:
```sh
for _belka_na_arg do
    case $_belka_na_arg in
        --dry-run)  _belka_na_arg=-n ;;
        ...
    esac
```
(sin ningún guardia contra operandos con `\n`).

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado: `-f -s "pkg.tar.gz"` se separa bien y un argumento con `\n` aborta con mensaje claro — reemplaza la función completa, líneas 2521-2548; de paso agrega `--exec=valor` y quita `--all`, que ningún subcomando acepta — ver H-16):

```sh
belka_normargs() {
    BELKA_NORMED=''
    for _belka_na_arg do
        case $_belka_na_arg in
            *'
'*) belka_die $BELKA_EX_USAGE "argumento con salto de linea no soportado" ;;
            --dry-run)  _belka_na_arg=-n ;;
            --force)    _belka_na_arg=-f ;;
            --quiet)    _belka_na_arg=-q ;;
            --verbose)  _belka_na_arg=-v ;;
            --json)     _belka_na_arg=-j ;;
            --system)   _belka_na_arg=-s ;;
            --yes)      _belka_na_arg=-y ;;
            --exec)     _belka_na_arg=-e ;;
            --exec=*)   _belka_na_arg="-e${_belka_na_arg#*=}" ;;
            --type)     _belka_na_arg=-T ;;
            --type=*)   _belka_na_arg="-T${_belka_na_arg#*=}" ;;
            --terminal) _belka_na_arg=-t ;;
            --zsync)    _belka_na_arg=-z ;;
            --zsync=*)  _belka_na_arg="-z${_belka_na_arg#*=}" ;;
            --help)     _belka_na_arg=-h ;;
        esac
        if [ -z "$BELKA_NORMED" ]; then
            BELKA_NORMED=$_belka_na_arg
        else
            BELKA_NORMED="$BELKA_NORMED
$_belka_na_arg"
        fi
    done
    return 0
}
```

---

### H-12 — Borrado previo sin respaldo en la copia masiva 🟡

**Categoría**: Robustez · **Ubicación**: 769-771, 773-781

**Estado**: ✅ aplicado en `belka.fixed` (incluye la validacion de `files` no vacio de H-06.3).

**Problema**: `belka_install_files` **borra primero** los archivos de destino que va a reemplazar (769-771) y recién después copia con `tar`. Si el `tar` falla, el rollback (775-779) elimina lo copiado a medias, pero el archivo preexistente que ya se borró **no se restaura** (no hay copia de seguridad). Escenario real: `install --force` sobre un paquete gestionado cuyo prefijo está en un volumen lleno → el ejecutable anterior desaparece.

**Código actual**:
```sh
( cd "$1" && find . -type f -o -type l 2>/dev/null ) | sed 's|^\./||' | while IFS= read -r _belka_if_f; do
    [ -n "$_belka_if_f" ] && rm -f "$BELKA_PREFIX/$_belka_if_f"
done
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n` — reemplaza la función completa, líneas 766-786; respalda en el tmpdir y restaura si el `tar` falla):

```sh
belka_install_files() {
    _belka_if_installed=$BELKA_TMPDIR/installed.$$
    _belka_if_backup=$BELKA_TMPDIR/backup.$$
    mkdir -p "$_belka_if_backup"

    ( cd "$1" && find . -type f -o -type l 2>/dev/null ) | sed 's|^\./||' | while IFS= read -r _belka_if_f; do
        [ -n "$_belka_if_f" ] || continue
        if [ -e "$BELKA_PREFIX/$_belka_if_f" ] || [ -L "$BELKA_PREFIX/$_belka_if_f" ]; then
            mkdir -p "$_belka_if_backup/$(dirname "$_belka_if_f")"
            cp -a "$BELKA_PREFIX/$_belka_if_f" "$_belka_if_backup/$_belka_if_f" 2>/dev/null
        fi
        rm -f "$BELKA_PREFIX/$_belka_if_f"
    done

    if ! ( cd "$1" && tar cf - . ) | ( cd "$BELKA_PREFIX" && tar xf - 2>/dev/null ); then
        belka_log ERROR "fallo en la copia masiva; revirtiendo cambios parciales"
        ( cd "$1" && find . -type f -o -type l 2>/dev/null ) | sed 's|^\./||' | while IFS= read -r _belka_if_g; do
            [ -n "$_belka_if_g" ] || continue
            rm -f "$BELKA_PREFIX/$_belka_if_g"
            belka_rmdir_chain "$_belka_if_g"
        done
        ( cd "$_belka_if_backup" && find . -type f -o -type l 2>/dev/null ) | sed 's|^\./||' | while IFS= read -r _belka_if_b; do
            [ -n "$_belka_if_b" ] || continue
            mkdir -p "$BELKA_PREFIX/$(dirname "$_belka_if_b")"
            mv "$_belka_if_backup/$_belka_if_b" "$BELKA_PREFIX/$_belka_if_b"
        done
        rm -rf "$_belka_if_backup"
        return 1
    fi
    rm -rf "$_belka_if_backup"

    ( cd "$1" && find . ! -type d 2>/dev/null ) | sed 's|^\./||' > "$_belka_if_installed"
    if [ ! -s "$_belka_if_installed" ]; then
        belka_log ERROR "no se listaron archivos instalados; abortando"
        rm -f "$_belka_if_installed"
        return 1
    fi
    mv "$_belka_if_installed" "$3"
    return 0
}
```

---

### H-13 — Docstring de `belka_install_files` no coincide con la firma 🟢

**Categoría**: Mantenibilidad · **Ubicación**: 755-786, llamada en 1174

**Estado**: ✅ aplicado en `belka.fixed`.

**Problema**: el comentario declara `$2 - Directorio destino`, `$3 - Nombre del paquete`, `$4 - Archivo temporal de lista`, pero la implementación usa `$3` como ruta final del `files` e **ignora `$2`** (el prefijo real es la global `BELKA_PREFIX`, y la lista se genera adentro). La llamada `belka_install_files "$_belka_p_staging" "$_belka_p_list" "$_belka_p_state/files"` con 3 argumentos deja `$4` sin usar. Quien lea el encabezado va a deducir mal el contrato.

**Corrección propuesta**: reemplazar el bloque de comentario (líneas 755-765) por:

```sh
# Copia fisicamente los archivos del paquete al sistema de destino definitivo.
#
# Argumentos:
#   $1 - Directorio fuente (staging)
#   $2 - IGNORADO (la funcion genera su propia lista; se mantiene la posicion
#        por compatibilidad con el call site actual)
#   $3 - Ruta final del manifiesto "files" del paquete (destino del mv)
# Globales:
#   BELKA_PREFIX, BELKA_TMPDIR
# Retorna:
#   0 si tiene exito copiado completo, 1 en fallo
```

---

### H-14 — Código muerto 🟢

**Categoría**: Mantenibilidad · **Ubicación**: 1651-1711, 2176-2182, 1888

**Estado**: ✅ aplicado en `belka.fixed` (eliminados los tres bloques). **Pendiente de decisión humana**: si `belka_appimage_delta_update` se quiere como feature (delta update real), habria que reconectarlo y auditar su uso de `BELKA_L_*`; tal como estaba era un bug latente.

**Problema**: `belka_appimage_delta_update` (1651) y `belka_installed_names` (2176) **no tienen ningún call site** (verificado por grep: la única ocurrencia de cada una es su propia definición), y `BELKA_IS_LOCAL_UPDATE` (1888) se exporta pero nadie lo lee. El código muerto además arrastra riesgo: usa `BELKA_L_*` globales que pueden estar desactualizadas si un lookup previo falló (1676-1679) — si algún día se conecta, será un bug.

**Corrección propuesta**: eliminar las definiciones (líneas 1651-1711 y 2176-2182) y la exportación (línea 1888). Verificación previa, ejecutable y de solo lectura:

```sh
grep -n 'belka_appimage_delta_update\|belka_installed_names\|BELKA_IS_LOCAL_UPDATE' bin/belka
# Resultado esperado: solo 3 lineas de definicion/exportacion (1651, 2176, 1888)
# y ninguna llamada. Si apareciera un call site nuevo, NO eliminar.
```

---

### H-15 — `[ a ] || [ b ] && c` frágil 🟢

**Categoría**: Corrección · **Ubicación**: 516-519

**Estado**: ✅ aplicado en `belka.fixed`.

**Problema**: en POSIX `&&`/`||` tienen igual precedencia y asocian a la izquierda, así que `[ -z "$X" ] || [ "$X" = "-" ] && X="default"` *funciona como se espera*… pero es la construcción más malinterpretada de shell: si mañana alguien encadena otra condición o se añade `set -e`, el comportamiento cambia sutilmente (y con `set -e`, un test falso al final del && abortaría).

**Código actual**:
```sh
[ -z "$BELKA_L_CAT" ] || [ "$BELKA_L_CAT" = "-" ] && BELKA_L_CAT="Utility"
[ -z "$BELKA_L_TERM" ] || [ "$BELKA_L_TERM" = "-" ] && BELKA_L_TERM="N"
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n` — reemplaza las líneas 516-519):

```sh
if [ -z "$BELKA_L_CAT" ] || [ "$BELKA_L_CAT" = "-" ]; then
    BELKA_L_CAT="Utility"
fi
if [ -z "$BELKA_L_TERM" ] || [ "$BELKA_L_TERM" = "-" ]; then
    BELKA_L_TERM="N"
fi
if [ -z "$BELKA_L_TYPE" ]; then
    BELKA_L_TYPE="tar"
fi
if [ "$BELKA_L_ZSYNC" = "-" ]; then
    BELKA_L_ZSYNC=""
fi
```

---

### H-16 — Opciones documentadas sin implementar / formas `=` ausentes 🟢

**Categoría**: Robustez/UX · **Ubicación**: 2525-2540, 2583, 2623-2645

**Estado**: ✅ aplicado en `belka.fixed` (`--no-zsync` en el bucle global; `--exec=` y baja de `--all` via H-11). Nota: `--no-zsync` sigue siendo solo opcion global (antes del subcomando), igual que las demas opciones globales del script.

**Problema**: tres inconsistencias del CLI:
- `--no-zsync` está documentado en la ayuda (2583) pero el bucle global (2623-2645) no lo reconoce → `belka upgrade --no-zsync` da `opcion desconocida`. Solo se puede vía env `BELKA_NO_ZSYNC=1` (1655/1753).
- `-a/--all` se normaliza (2527) pero ningún subcomando acepta `-a`.
- `--type=valor` y `--zsync=valor` tienen forma `=` (2535, 2538), pero `--exec=valor` no (2533) — asimetría confusa.

**Código actual**:
```sh
--offline)    BELKA_OFFLINE=1; shift ;;
--index)
```
(sin `--no-zsync` en ninguna parte del parseo).

**Corrección propuesta** (verificado con `bash -n` y `sh -n`; la forma `--exec=valor` y la eliminación de `--all` ya quedan cubiertas por el snippet de H-11 — reemplaza el bucle de opciones globales completo en `belka_main`, líneas 2623-2645):

```sh
    while [ $# -gt 0 ]; do
        case $1 in
            -h|--help)    belka_usage; exit 0 ;;
            -V|--version) printf '%s %s\n' "$PROG_NAME" "$BELKA_VERSION"; exit 0 ;;
            -q|--quiet)   BELKA_LOG_LEVEL=1; shift ;;
            -v|--verbose) BELKA_LOG_LEVEL=3; shift ;;
            -j|--json)    BELKA_JSON=1; shift ;;
            -s|--system)  BELKA_SYSTEM=1; shift ;;
            -n|--dry-run) BELKA_DRY_RUN=1; shift ;;
            -f|--force)   BELKA_FORCE=1; shift ;;
            --offline)    BELKA_OFFLINE=1; shift ;;
            --no-zsync)   BELKA_NO_ZSYNC=1; shift ;;
            --index)
                [ $# -ge 2 ] || belka_die $BELKA_EX_USAGE "--index requiere un valor"
                BELKA_INDEX_URL=$2
                shift 2
                ;;
            --index=*) BELKA_INDEX_URL=${1#--index=}; shift ;;
            --) shift; break ;;
            -*) belka_log ERROR "opcion desconocida: $1"; belka_usage >&2
                exit $BELKA_EX_USAGE ;;
            *)  break ;;
        esac
    done
```

---

### H-17 — Se registran rutas en `files` aunque la copia haya fallado 🟢

**Categoría**: Robustez · **Ubicación**: 1197-1228, 1356

**Estado**: ✅ aplicado en `belka.fixed` (la parte del `.desktop` quedó cubierta por el bloque de H-03).

**Problema**: los iconos se copian con `cp -L ... 2>/dev/null` y luego la ruta se agrega a `$state/files` **incondicionalmente**. Si el `cp` falla (staging sin el icono, permisos), el manifiesto queda con una ruta fantasma → `belka verify <pkg>` fallará ("falta archivo instalado") y `remove` intentará borrar algo inexistente (inofensivo pero sucio). Ídem el `.desktop` (1356; su guardia está incluida en el snippet de H-03).

**Código actual**:
```sh
cp -L "$_belka_real_icon" "$_belka_icons_svg_dir/$_belka_p_name.svg" 2>/dev/null
printf '%s\n' "$_belka_icons_svg_dir/$_belka_p_name.svg" >> "$_belka_p_state/files"
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n` — reemplaza las líneas 1197-1228):

```sh
_belka_has_md=0
if [ -n "$BELKA_MD_ICON" ]; then
    _belka_real_icon=$(readlink -f "$BELKA_MD_ICON" 2>/dev/null || printf '%s' "$BELKA_MD_ICON")
    _belka_icon_kind=$(belka_icon_kind "$_belka_real_icon")
    if [ -z "$_belka_icon_kind" ]; then
        case "$_belka_real_icon" in
            *.svg) _belka_icon_kind="svg" ;;
            *) _belka_icon_kind="png" ;;
        esac
    fi

    if [ "$_belka_icon_kind" = "svg" ]; then
        mkdir -p "$_belka_icons_svg_dir" 2>/dev/null
        if cp -L "$_belka_real_icon" "$_belka_icons_svg_dir/$_belka_p_name.svg" 2>/dev/null; then
            printf '%s\n' "$_belka_icons_svg_dir/$_belka_p_name.svg" >> "$_belka_p_state/files"
            _belka_has_md=1
        else
            belka_log WARN "no se pudo copiar el icono svg de $_belka_p_name; se omite del manifest"
        fi
    else
        _belka_sz=$(belka_png_size "$_belka_real_icon")
        case "$_belka_sz" in
            16|22|24|32|48|64|128|256|512) ;;
            *) _belka_sz=512 ;;
        esac
        _belka_png_tgt="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/${_belka_sz}x${_belka_sz}/apps"
        [ "$BELKA_SYSTEM" -eq 1 ] && _belka_png_tgt="/usr/share/icons/hicolor/${_belka_sz}x${_belka_sz}/apps"
        mkdir -p "$_belka_png_tgt" 2>/dev/null
        if cp -L "$_belka_real_icon" "$_belka_png_tgt/$_belka_p_name.png" 2>/dev/null; then
            printf '%s\n' "$_belka_png_tgt/$_belka_p_name.png" >> "$_belka_p_state/files"
            _belka_has_md=1
        else
            belka_log WARN "no se pudo copiar el icono png de $_belka_p_name; se omite del manifest"
        fi
    fi
fi
```

---

### H-18 — Escape JSON incompleto 🟢

**Categoría**: Corrección · **Ubicación**: 310-319, 2325-2342

**Estado**: ✅ aplicado en `belka.fixed`.

**Problema**: `belka_jesc` escapa `\`, `"`, tab y `\n`, pero **no** `\r`, lo que genera JSON inválido si el índice/manifiesto lo contiene. Además `belka_cmd_search` reimplementa el escape a mano (`gsub(/"/, "\\\"", d)`, 2334) **sin escapar backslash** — un `\` en la descripción rompe el JSON de `search`.

**Código actual**:
```sh
gsub(/\\/, "\\\\")
gsub(/"/, "\\\"")
gsub(/\t/, "\\t")
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado: `"con \"comillas\" y \\backslash"`, `\r\n\t` escapados, y el JSON de `search` produce salida válida con un índice simulado):

```sh
# 1) Reemplaza la funcion belka_jesc completa (lineas 310-319).
# Ahora tambien escapa el retorno de carro. Limitacion POSIX awk: los demas
# caracteres de control (<0x20) siguen sin escaparse.
belka_jesc() {
    printf '%s' "$1" | awk '
    {
        gsub(/\\/, "\\\\")
        gsub(/"/, "\\\"")
        gsub(/\r/, "\\r")
        gsub(/\t/, "\\t")
        if (NR > 1) printf "\\n"
        printf "%s", $0
    }'
}

# 2) En belka_cmd_search, reemplaza la rama JSON (lineas 2325-2342).
# Usa el mismo orden de escape que belka_jesc (el backslash primero).
    if [ "$BELKA_JSON" -eq 1 ]; then
        printf '{"results":['
        awk -F "$BELKA_TAB" -v p="$_belka_s_pat" '
            BEGIN { pl = tolower(p); f = 0 }
            $1 ~ /^#/ || NF < 4 { next }
            {
                line = tolower($0)
                if (index(line, pl) > 0) {
                    d = $5
                    gsub(/\\/, "\\\\", d)
                    gsub(/"/, "\\\"", d)
                    gsub(/\r/, "\\r", d)
                    gsub(/\t/, "\\t", d)
                    t = ($9 == "" ? "tar" : $9)
                    printf "%s{\"name\":\"%s\",\"version\":\"%s\",\"type\":\"%s\",\"description\":\"%s\"}",
                        (f++ ? "," : ""), $1, $2, t, d
                }
            }' "$_belka_index_file"
        printf ']}\n'
        exit $BELKA_EX_OK
    fi
```

---

### H-19 — JSON de `upgrade` sin escapar nombres 🟢

**Categoría**: Corrección · **Ubicación**: 2057-2065

**Estado**: ✅ aplicado en `belka.fixed` (probado: nombre con comillas produce JSON valido).

**Problema**: la lista de fallidos se serializa con `printf '"%s",' "$f"` sin usar `belka_jesc`. Un nombre con `"` (permitido por la validación de `install`, que solo rechaza `/`, `..` y `.` inicial) produce JSON inválido.

**Código actual**:
```sh
"$(for f in $_belka_up_failed; do printf '"%s",' "$f"; done | sed 's/,$//')"
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado con un paquete llamado `pkg-con "quote"` → JSON válido — reemplaza el bloque JSON de `belka_cmd_upgrade`, líneas 2057-2065):

```sh
    if [ "$BELKA_JSON" -eq 1 ]; then
        _belka_up_fcount=0
        _belka_up_failed_json=""
        if [ -n "$_belka_up_failed" ]; then
            _belka_up_fcount=$(printf '%s\n' "$_belka_up_failed" | wc -w)
            for _belka_up_f in $_belka_up_failed; do
                _belka_up_failed_json="$_belka_up_failed_json\"$(belka_jesc "$_belka_up_f")\","
            done
            _belka_up_failed_json=${_belka_up_failed_json%,}
        fi
        if [ -z "$_belka_up_failed" ]; then
            _belka_up_status="success"
        else
            _belka_up_status="error"
        fi
        printf '{"status":"%s","updated":%d,"failed":%d,"failed_packages":[%s]}\n' \
            "$_belka_up_status" "$_belka_up_ok" "$_belka_up_fcount" "$_belka_up_failed_json"
        if [ -n "$_belka_up_failed" ]; then
            return $BELKA_EX_INSTALL
        fi
        return 0
    fi
```

---

### H-20 — `-e/--exec` sin validar rutas 🟢

**Categoría**: Seguridad · **Ubicación**: 617, 630-652, 1512

**Estado**: ✅ aplicado en `belka.fixed` (verificado: `install -e ../evil` aborta con "nombre de ejecutable invalido").

**Problema**: el valor de `-e` se usa directamente como nombre de archivo de destino (`$3/$_belka_target_name`) en `belka_extract` para formatos de archivo único (630-652). `belka install foo.tar.gz -e "../evil"` escribe `evil` fuera del staging (en `BELKA_TMPDIR` o más arriba según los `..`). No cruza límites de privilegios (tmpdir del propio usuario) pero viola la frontera del staging y envenena el nombre del symlink/`.desktop` después.

**Código actual**:
```sh
e) BELKA_OPT_EXEC="$OPTARG" ;;
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n`; usa la misma validación `*/*|*..*|.` que ya aplica el script a los nombres de paquete — reemplaza el bucle `getopts` completo de `belka_cmd_install`, líneas 1503-1519):

```sh
    while getopts ':hnfsqjve:tT:z:' _belka_opt; do
        case $_belka_opt in
            h) belka_usage; return 0 ;;
            n) BELKA_DRY_RUN=1 ;;
            f) BELKA_FORCE=1 ;;
            s) BELKA_SYSTEM=1 ;;
            q) BELKA_LOG_LEVEL=1 ;;
            v) BELKA_LOG_LEVEL=3 ;;
            j) BELKA_JSON=1 ;;
            e)
                case $OPTARG in
                    ''|*/*|*..*|.)
                        belka_die $BELKA_EX_USAGE "nombre de ejecutable invalido: $OPTARG"
                        ;;
                esac
                BELKA_OPT_EXEC="$OPTARG"
                ;;
            T) BELKA_OPT_TYPE="$OPTARG" ;;
            t) BELKA_OPT_TERM=1 ;;
            z) BELKA_OPT_ZSYNC="$OPTARG" ;;
            :) belka_die $BELKA_EX_USAGE "falta argumento para -$OPTARG" ;;
            *) belka_die $BELKA_EX_USAGE "opcion invalida: -$OPTARG" ;;
        esac
    done
```

---

### H-21 — `list` con coste O(n·m) 🟢

**Categoría**: Rendimiento · **Ubicación**: 2258-2268

**Estado**: ✅ aplicado en `belka.fixed` (mapa bin->paquete construido una vez en `belka_cmd_list`).

**Problema**: por cada paquete instalado se itera **todo** `$PREFIX/bin` con `readlink`+`grep` por binario (un proceso por enlace). Con N paquetes y M enlaces son N·M procesos: con 50 paquetes y 100 bins son ~5000 forks en un `belka list`.

**Código actual**:
```sh
if [ -d "$BELKA_PREFIX/bin" ]; then
    for _belka_ls_bin in "$BELKA_PREFIX/bin"/*; do
        [ -h "$_belka_ls_bin" ] || continue
        if readlink "$_belka_ls_bin" | grep -Fq "/$_belka_ls_id/"; then
            _belka_ls_name=$(basename "$_belka_ls_bin")
            break
        fi
    done
fi
```

**Corrección propuesta** (verificado con `bash -n`/`sh -n` y probado: `firefox` matchea su fila exacta, `firefox-esr` la suya y "nope" no matchea nada, sin falsos positivos por nombres prefijados — el match es solo a mitad de camino, igual que el `grep -Fq "/<id>/"` original; parte (a) se inserta una vez antes del bucle de paquetes, parte (b) reemplaza las líneas 2258-2268):

```sh
# (a) Mapa global (se construye una vez por ejecucion):
_belka_ls_map=$BELKA_TMPDIR/binmap.$$
: > "$_belka_ls_map"
if [ -d "$BELKA_PREFIX/bin" ]; then
    for _belka_ls_bin in "$BELKA_PREFIX/bin"/*; do
        [ -h "$_belka_ls_bin" ] || continue
        _belka_ls_tgt=$(readlink "$_belka_ls_bin")
        case $_belka_ls_tgt in
            */pkg/*) printf '%s\t%s\n' "$_belka_ls_tgt" "$(basename "$_belka_ls_bin")" >> "$_belka_ls_map" ;;
        esac
    done
fi

# (b) Lookup por paquete (reemplaza las lineas 2258-2268):
_belka_ls_name=""
if [ -s "$_belka_ls_map" ]; then
    _belka_ls_name=$(awk -F'\t' -v id="$_belka_ls_id" '
        {
            if (index($1, "/" id "/") > 0) { print $2; exit }
        }' "$_belka_ls_map")
fi
```

---

### H-22 — Reescritura del config puede fusionar líneas 🟢

**Categoría**: Robustez · **Ubicación**: 409-419

**Estado**: ✅ aplicado en `belka.fixed`.

**Problema**: si `~/.config/belka/config` no termina en `\n`, `grep -v` produce una salida sin `\n` final y el `printf 'BELKA_INDEX_URL=%s\n' >>` fusiona la nueva entrada con la última línea previa, corrompiendo ambas claves. Además la URL del tty se escribe sin validar.

**Código actual**:
```sh
grep -v "^BELKA_INDEX_URL=" "$_belka_cfg_dir/config" > "$_belka_tmp_cfg" 2>/dev/null || :
printf "BELKA_INDEX_URL=%s\n" "$_belka_new_url" >> "$_belka_tmp_cfg"
```

**Corrección propuesta** (verificado con `bash -n` y `sh -n`; el `\n` previo es inofensivo para el parser del config, que descarta líneas vacías en 164 — reemplaza las líneas 409-419):

```sh
case $_belka_new_url in
    http://*|https://*|file://*) : ;;
    *)
        [ -f "$_belka_new_url" ] ||
            belka_log WARN "valor de indice no parece URL ni archivo; se guarda igual: $_belka_new_url"
        ;;
esac
_belka_cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/belka"
mkdir -p "$_belka_cfg_dir"
if [ -f "$_belka_cfg_dir/config" ]; then
    _belka_tmp_cfg="$_belka_cfg_dir/config.$$"
    grep -v "^BELKA_INDEX_URL=" "$_belka_cfg_dir/config" > "$_belka_tmp_cfg" 2>/dev/null || :
    printf '\nBELKA_INDEX_URL=%s\n' "$_belka_new_url" >> "$_belka_tmp_cfg"
    mv "$_belka_tmp_cfg" "$_belka_cfg_dir/config"
else
    printf 'BELKA_INDEX_URL=%s\n' "$_belka_new_url" > "$_belka_cfg_dir/config"
fi
belka_log INFO "Configuracion guardada en $_belka_cfg_dir/config"
```

---

### H-23 — Docstrings desalineadas en `perform_install`/`extract_metadata` 🟢

**Categoría**: Mantenibilidad · **Ubicación**: 854-874

**Estado**: ✅ aplicado en `belka.fixed` (docstrings reubicadas sobre 921 y 1014; en el lugar de las docstrings pegadas quedo el helper `belka_desktop_sanitize` de H-03).

**Problema**: hay dos bloques de documentación consecutivos (854-861 y 862-874) pegados sin la función entre medio: la cabecera de `belka_extract_metadata` quedó "colgada" antes de `belka_icon_kind`, y `belka_perform_install` (1014) no tiene docstring propia a la vista. Confunde al mantener el archivo.

**Corrección propuesta**: mover el bloque de `belka_extract_metadata` (líneas 862-874) justo encima de su función (línea 921) y escribir la docstring real de `belka_perform_install` encima de la línea 1014:

```sh
# Orquesta de principio a fin el flujo completo de instalacion de un tarball.
#
# Argumentos:
#   $1  - Nombre del paquete
#   $2  - Version
#   $3  - URL de origen
#   $4  - sha256 esperado (opcional)
#   $5  - URL de firma GPG (opcional)
#   $6  - Tarball local (opcional; si esta vacio se descarga $3)
#   $7  - Nombre de ejecutable forzado (opcional)
#   $8  - Categoria para el .desktop (default Utility)
#   $9  - Terminal Y/N (default N)
#   $10 - Tipo tar|appimage (default tar)
#   $11 - Fuente zsync (opcional)
# Globales:
#   BELKA_PREFIX, BELKA_STATE_DIR, BELKA_CACHE_DIR, BELKA_TMPDIR, BELKA_FORCE,
#   BELKA_DRY_RUN, BELKA_SYSTEM, BELKA_OPT_TERM, BELKA_P_APP_NAME
# Retorna:
#   0 en exito, codigo de salida BELKA_EX_* en cualquier fallo critico
belka_perform_install() {
```

---

### H-24 — El `read` con IFS=tab colapsa campos vacíos del índice TSV 🟡

**Categoría**: Corrección (detectado en pruebas de sandbox) · **Ubicación**: 513 (`belka_index_lookup`)

**Estado**: ✅ aplicado en `belka.fixed` (verificado: fila con `sha256=-` → rc=0 con WARN "sin checksum"; con `BELKA_REQUIRE_SHA=1` → rc=3 con mensaje del gate; `verify` → rc=0; suite completa 16/16 en bash, `dash` y `busybox sh`).

**Problema**: el `read` con `IFS=$BELKA_TAB` (tab) trata el tab como IFS-whitespace, así que **dos tabs consecutivos colapsan a un solo separador**: un campo vacío intermedio desplaza todas las columnas siguientes. Una fila con columna `sha256` vacía (o cualquier vacía antes de la última) hace que el checksum se compare contra la descripción ("checksum invalido") o que cualquier columna tome un valor equivocado. Falla de forma segura en el caso sha, pero el aviso "sin checksum en el indice" solo era alcanzable con filas cortas (<4 columnas), y una fila con columna `exec` o `type` vacía podía instalar con datos corridos.

**Código actual**:
```sh
IFS=$BELKA_TAB read -r _belka_l_name BELKA_L_VERSION BELKA_L_URL BELKA_L_SHA BELKA_L_DESC BELKA_L_EXEC BELKA_L_CAT BELKA_L_TERM BELKA_L_TYPE BELKA_L_SIG BELKA_L_ZSYNC << EOF
```

**Corrección aplicada** (usando la convención existente `-` para valores vacíos del TSV, que ya usan las columnas `cat`, `term`, `sig` y `zsync`; no se cambia el formato de los datos ni se re-parsea con NUL; se inserta en el bloque de defaults de `belka_index_lookup`, junto a los mapeos CAT/TERM/TYPE/ZSYNC):

```sh
    # Convencion: las columnas vacias del indice TSV se escriben como "-" porque
    # el read con IFS=tab colapsa campos vacios intermedios (H-24).
    if [ "$BELKA_L_SHA" = "-" ]; then
        BELKA_L_SHA=""
    fi
```

**Nota sobre los datos**: los índices TSV deben escribir `-` en toda columna vacía intermedia (incluida `sha256`); una columna vacía al final (`zsync`) no colapsa pero `-` es igualmente la convención. La firma (`sig`) ya se maneja: el gate de firma en `perform_install` descarta el valor `-` explícitamente.

**Prueba de verificación** (`/tmp/opencode/h24_test.sh`): índice `file://` con fila `demo\t1.0\tfile://...\t-\tpaquete demo sin sha\tdemoapp\tUtility\tN\ttar\t-\t-` →
- sin variables: `[ADVERTENCIA] demo: sin checksum en el indice; no se verifica integridad`, rc=0 ✅
- `BELKA_REQUIRE_SHA=1`: `[ERROR] demo: el indice no declara sha256; instalacion rechazada (BELKA_REQUIRE_SHA=1)`, rc=3 ✅
- `verify demo` tras instalar: `verificacion correcta: demo 1.0`, rc=0 ✅

---

### H-25 — `update <pkg> <tarball>` instala un paquete distinto de `<pkg>` 🟠

**Categoría**: Corrección (detectado al revisar la semántica del comando) · **Ubicación**: 1891-1901 (`belka_cmd_update`), 1530-1551 (`belka_resolve_pkg`)

**Estado**: ✅ aplicado en `belka.fixed` (verificado en sandbox, 3 intérpretes: update in situ + rollback + verify; suite de reglas 28/28).

**Problema**: el comando se llama `update <pkg> <tarball>` pero re-ejecuta `install -f <tarball>`; `belka_resolve_pkg` deriva el nombre del paquete del tarball (`demo-1.1.tar.gz` → paquete `demo-1.1`), así que **no actualiza `<pkg>`: crea un paquete nuevo** y deja el viejo intacto. Un comportamiento que contradice el nombre y el propósito del comando es un bug, no un cambio de contrato.

**Código actual**:
```sh
export BELKA_R_NAME="$1"
export BELKA_P_APP_NAME="${_belka_prev_name:-$1}"
...
set -- install -f
...
set -- "$@" "$_belka_upd_tar"
"$_belka_self" "$@"
```

**Corrección aplicada** (el camino `install -f` ya maneja el reemplazo del mismo nombre con respaldo de `manifest.bak` para rollback; el fix hace que el tarball se resuelva como el paquete `<pkg>`):

```sh
# En belka_cmd_update, antes del re-exec:
export BELKA_UPD_PKG="$1"
# Respaldo para rollback (H-25: el update in situ necesita manifest.bak)
cp -p "$BELKA_STATE_DIR/$1/manifest" "$BELKA_STATE_DIR/$1/manifest.bak"

# En belka_resolve_pkg, rama tarball local:
if [ -n "${BELKA_UPD_PKG:-}" ]; then
    case $BELKA_R_NAME in
        "$BELKA_UPD_PKG"-*) BELKA_R_VERSION=${BELKA_R_NAME#"$BELKA_UPD_PKG"-} ;;
    esac
    case $BELKA_R_VERSION in
        ''|*/*|*..*|.) BELKA_R_VERSION=local ;;
    esac
    if [ "$BELKA_R_VERSION" = "local" ]; then
        belka_log WARN "no se pudo inferir la version del tarball para $BELKA_UPD_PKG; se registra como 'local'"
    fi
    BELKA_R_NAME=$BELKA_UPD_PKG
fi
```

La versión se infiere del nombre del tarball **sin extensión** (`demo-1.1.tar.gz` → `demo` + `1.1`); si el nombre no tiene la forma `<pkg>-<version>`, se registra `local` con WARN. Semántica conservada para `install <tarball>` suelto (sin `BELKA_UPD_PKG` el comportamiento no cambia).

**Prueba de verificación** (`/tmp/opencode/rules_test.sh`, T1/T2): install demo 1.0 → `update demo demo-1.1.tar.gz` → existe solo el paquete `demo` con `version=1.1` (grep sobre el manifiesto real), `manifest.bak` con `version=1.0`, `list` muestra 1.1, `rollback demo` → `version=1.0`, `verify` rc=0. Dry-run dice "se instalaria demo". Tarball sin forma `<pkg>-<ver>` → WARN y `version=local`. ✅

---

### H-26 — El manifiesto siempre registraba `cat=Utility term=N` 🟡

**Categoría**: Corrección (detectado con valores no-default en las pruebas) · **Ubicación**: 1183-1185 (call site de `belka_write_manifest`)

**Estado**: ✅ aplicado en `belka.fixed` (verificado: índice con `cat=Development` → manifiesto real contiene `cat=Development`).

**Problema**: la corrección de H-10 agregó los parámetros `$10`/`$11` a `belka_write_manifest`, pero el call site de `belka_perform_install` siguió pasando **9 argumentos**, así que el manifiesto siempre recibía los defaults `Utility`/`N`. La categoría del índice llegaba al `.desktop` pero **no** al manifiesto: el rollback de H-10 restauraba `Utility` aunque el usuario hubiera instalado con `Development`. (El informe anterior afirmaba que este call site había sido actualizado a 11 args: el código manda y demuestra que no fue así.)

**Código actual**:
```sh
belka_write_manifest "$_belka_p_state/manifest" "$_belka_p_name" "$_belka_p_version" \
    "$_belka_p_url" "$_belka_p_sha" "$BELKA_PREFIX" "$(basename "$_belka_p_src")" "$_belka_p_type" "$_belka_p_zsync"
```

**Corrección aplicada** (append de los dos argumentos que la firma ya esperaba):
```sh
belka_write_manifest "$_belka_p_state/manifest" "$_belka_p_name" "$_belka_p_version" \
    "$_belka_p_url" "$_belka_p_sha" "$BELKA_PREFIX" "$(basename "$_belka_p_src")" "$_belka_p_type" "$_belka_p_zsync" \
    "$_belka_p_cat" "$_belka_p_term"
```

Verificación de call sites con `grep -n` sobre la copia: `belka_write_manifest` tiene un único call site (línea 1290 de la copia) y quedó con 11 argumentos; los 5 call sites de `belka_perform_install` (1688, 1877, 1891, 1918, 2278) tienen 11 argumentos. ✅

---

### H-27 — `update <pkg> <tarball>` pierde categoría y terminal 🟡

**Categoría**: Corrección (consecuencia de H-25 detectada en pruebas) · **Ubicación**: 1891-1901

**Estado**: ✅ aplicado en `belka.fixed` (verificado: update por tarball sobre un paquete `cat=Development term=Y` conserva ambos en el manifiesto nuevo).

**Problema**: con el update in situ de H-25, el tarball no aporta metadatos de índice, así que `belka_resolve_pkg` usaba los defaults `Utility`/`N`: el manifiesto nuevo perdía la categoría y el terminal del paquete anterior (antes de H-25 este dato simplemente no se veía, porque el update creaba un paquete nuevo).

**Corrección aplicada** (viaja por el re-exec en variables de entorno internas):
```sh
# En belka_cmd_update:
if [ -f "$BELKA_STATE_DIR/$1/manifest" ]; then
    cp -p "$BELKA_STATE_DIR/$1/manifest" "$BELKA_STATE_DIR/$1/manifest.bak"
    belka_manifest_read "$BELKA_STATE_DIR/$1/manifest" || BELKA_M_CAT='' BELKA_M_TERM=''
    [ -n "${BELKA_M_CAT:-}" ] && export BELKA_UPD_CAT="$BELKA_M_CAT"
    [ -n "${BELKA_M_TERM:-}" ] && export BELKA_UPD_TERM="$BELKA_M_TERM"
fi

# En belka_resolve_pkg (rama tarball): los defaults van ANTES del override.
# Si el override se coloca antes, los defaults Utility/N lo pisan (regresion
# detectada por la prueba de term=Y y corregida en esta misma pasada).
BELKA_R_CAT='Utility'
BELKA_R_TERM='N'
BELKA_R_TYPE='tar'
case "$1" in
    *.AppImage|*.appimage) BELKA_R_TYPE='appimage' ;;
esac
[ -n "${BELKA_UPD_CAT:-}" ] && BELKA_R_CAT=$BELKA_UPD_CAT
[ -n "${BELKA_UPD_TERM:-}" ] && BELKA_R_TERM=$BELKA_UPD_TERM
```

**Prueba**: índice con `cat=Development term=Y` → install → `update demo <tarball>` → `grep '^cat='` y `grep '^term='` sobre el manifiesto real: `cat=Development`, `term=Y`; `.desktop` suprimido (term=Y). ✅

---

### H-28 — Precedencia env > config > default rota para `BELKA_INDEX_URL` 🟡

**Categoría**: Corrección (detectado con `bash -x` en el ciclo de config) · **Ubicación**: 9 y 2619-2625 (`belka_main`)

**Estado**: ✅ aplicado en `belka.fixed` (verificado: config con `BELKA_INDEX_URL=file://...` se respeta cuando el entorno no define la variable; el dato del config se reutiliza en un install posterior).

**Problema**: la línea 9 aplicaba el default **antes** de que `belka_main` capturara "el entorno" (`_belka_env_index=$BELKA_INDEX_URL`), con lo que `_belka_env_index` contenía el **default**, no el entorno. Tras `belka_load_config`, el bloque de restauración pisaba siempre el valor del config con el default: **un usuario config-only nunca obtenía su URL** (la precedencia documentada env > config > defaults era falsa).

**Código actual**:
```sh
BELKA_INDEX_URL=${BELKA_INDEX_URL:-https://raw.githubusercontent.com/ezequielgk/Belka/main/packages.tsv}
...
    _belka_env_index=$BELKA_INDEX_URL
    belka_load_config
    [ -n "$_belka_env_index" ] && BELKA_INDEX_URL=$_belka_env_index
```

**Corrección aplicada**:
```sh
# Linea 9:
BELKA_INDEX_URL_DEFAULT='https://raw.githubusercontent.com/ezequielgk/Belka/main/packages.tsv'
BELKA_INDEX_URL=${BELKA_INDEX_URL:-}

# En belka_main, tras el bloque de restauracion:
[ -n "$BELKA_INDEX_URL" ] || BELKA_INDEX_URL=$BELKA_INDEX_URL_DEFAULT
```

**Prueba** (T4, con pty via `script`): config sin `\n` final y con línea previa `BELKA_OTRA=valor1`; se dispara el prompt con el placeholder `<user>`; se alimenta `file://<sandbox>/repo/index.tsv`; `grep` sobre el config real: línea previa intacta y `BELKA_INDEX_URL` en línea propia (H-22); luego `install -f demo` **sin** la variable en el entorno → usa la URL del config y `state/demo/manifest` contiene `version=1.0`. ✅

---

### H-29 — `rollback` fuera del cache siempre fallaba al extraer 🟡

**Categoría**: Corrección (detectado en el ciclo update→upgrade→rollback) · **Ubicación**: 2130-2135 (`belka_cmd_rollback`)

**Estado**: ✅ aplicado en `belka.fixed` (verificado: rollback que descarga por URL extrae e instala correctamente).

**Problema**: `belka_extract` elige el descompresor por la **extensión del nombre de archivo**, pero `belka_cmd_rollback` descargaba la versión anterior a un temporal sin extensión (`$BELKA_TMPDIR/rollback.$$`), que siempre caía en la rama "formato no soportado o archivo corrupto". Solo funcionaba cuando la versión anterior ya estaba en el cache con nombre `$sha-<tarball>.ext`. Preexistente; quedó visible con el ciclo update→upgrade→rollback de H-25.

**Código actual**:
```sh
_belka_rb_src=$BELKA_TMPDIR/rollback.$$
if ! belka_download "$_belka_rb_url" "$_belka_rb_src"; then
```

**Corrección aplicada** (el temporal conserva la extensión del tarball; si el campo `tarball` del manifiesto no la tiene, se usa el basename de la URL, sin query string):
```sh
case $(basename "${_belka_rb_tarball:-}") in
    *.tar.gz|*.tgz|*.tar.xz|*.txz|*.tar.bz2|*.tbz2|*.tar.zst|*.tzst|*.zip|*.gz|*.bz2|*.xz|*.zst)
        _belka_rb_src=$BELKA_TMPDIR/rollback.$$_$(basename "$_belka_rb_tarball") ;;
    *)
        _belka_rb_src=$BELKA_TMPDIR/rollback.$$_$(basename "${_belka_rb_url%%\?*}") ;;
esac
if ! belka_download "$_belka_rb_url" "$_belka_rb_src"; then
```

**Prueba**: install 1.0 (índice) → `update demo demo-1.1.tar.gz` (sin cache de 1.1) → upgrade a 1.2 → `rollback demo` → `rollback completado: demo -> 1.1`, rc=0. ✅

---

## 5. Aspectos positivos

Conviene mantener:
- **Disciplina POSIX real**: sin `eval`, sin `source`, sin `[[ ]]`, sin arrays, sin `local`; uso de prefijos `_funcion_` como pseudo-locales. Ejecutable con dash/busybox razonablemente.
- **Higiene de errores**: códigos de salida tipo sysexits declarados (21-27) y usados consistentemente; `belka_die`; fallbacks de herramientas (`sha256sum`→`shasum`→`openssl`, 238-247; `wget`→`curl`, 261-268; readelf→strings, 1613).
- **Temporales seguros**: `mktemp -d` con fallback `mkdir`+`umask 077` (138-149) y `trap` de limpieza en EXIT más señales (2650-2654); todos los `rm -rf` operan sobre rutas de mktemp o rutas derivadas con guardias (`-n`, `-d`) — **no hay** `rm -rf` de variable posiblemente vacía.
- **Defensas de extracción**: validación de nombres de paquete (`*/*|*..*|.*`, 1428-1430), chequeo de TOC contra rutas absolutas y `..` (591), chequeo de destinos de symlink absolutos (595-612), whitelist de prefijos para rutas absolutas en `files` al desinstalar (815-819) con rechazo de `..` en rutas relativas (822-824), y `set -f` al re-splittear argumentos (evita globbing).
- **Atomicidad donde importa**: descarga a `.tmp` + `mv` para el índice (381-383), `manifest.bak`/`files.bak` con reversión automática en update (1745, 1823-1827) y `rollback` con restauración de estado al fallar (2153-2158).
- **UX**: `--dry-run`, salida JSON en varios comandos, selección interactiva con fallback a "primero" en modo no interactivo (491-510), barra de progreso por archivos, precedencia correcta env > config > defaults (2610-2621).
- **Sintaxis limpia**: `bash -n` y `sh -n` sin errores en 2677 líneas, y lo mismo para cada snippet de corrección propuesto.

---

## 6. Plan de mejora (prioridad y esfuerzo)

1. **H-01** (quick win, alto impacto): pasar banderas separadas en el re-exec de `update <pkg> <tarball>`. ~10 líneas. Snippet verificado.
2. **H-08** (quick win): `--max-time` en los dos `curl` sueltos. ~2 líneas. Verificado.
3. **H-05** (quick win): validar `_belka_ans` numérico y usar `awk NR==n`. ~3 líneas. Verificado y probado.
4. **H-09** (quick win): progreso a stderr + guardia `-q`/`-j`. Función completa. Verificado y probado.
5. **H-06** (quick win, alta ganancia): propagar el rc de `belka_build_filelist` y validar `files` no vacío. Verificado.
6. **H-16** (quick win): implementar `--no-zsync` (con H-11: `--exec=`, borrar `--all`). Verificado.
7. **H-17 / H-22 / H-19 / H-15** (quick wins varios): guardias de cp, `\n` previo en config, `belka_jesc` en JSON, `if/then` explícitos. Verificados (H-18/H-19/H-21 además probados).
8. **H-02 / H-20** (medio): extender el filtro de symlink a `..` (probado) y validar `-e`. Verificados.
9. **H-03** (medio): `belka_desktop_sanitize` + saneamiento de `Exec`/`Name`/`Categories`. Verificado.
10. **H-04** (decisión de diseño): exigir sha256 salvo `BELKA_ALLOW_UNVERIFIED=1`, exigir HTTPS salvo `BELKA_ALLOW_HTTP=1`. Verificado.
11. **H-12** (medio): respaldo previo al borrado en la copia masiva. Verificado.
12. **H-10** (medio): persistir `cat`/`term` en el manifiesto. Verificado.
13. **H-11** (medio): guardia de `\n` en `belka_normargs` (probado).
14. **H-07** (medio): rutas de fecha/estadística portables. Probado en Linux.
15. **H-13 / H-14 / H-23** (bajo): limpiar docstrings y código muerto.
16. **H-21 / H-18** (bajo): optimizar `list` (probado), endurecer `belka_jesc` (probado).
17. **H-24** (quick win): mapear `sha256=-` a vacío en `belka_index_lookup` usando la convención `-` (probado: WARN rc=0, gate rc=3, verify rc=0).
18. **H-26 / H-27** (quick wins): pasar `cat`/`term` al `write_manifest` y conservarlos en el update por tarball (probado con `Development`/`Y`).
19. **H-28** (medio, alto impacto para usuarios de config): aplicar el default de `BELKA_INDEX_URL` solo si ni env ni config lo definieron (probado con ciclo config completo).
20. **H-29** (quick win): temporal de rollback con la extensión del tarball (probado con ciclo update→upgrade→rollback).
21. **H-25** (medio): `update <pkg> <tarball>` actualiza `<pkg>` in situ, con versión inferida del tarball y `manifest.bak` para rollback (probado).

---

## 7. Versión refactorizada (fragmentos clave)

Los helpers reutilizables ya están definidos como código completo en sus hallazgos correspondientes y listos para pegar:

- **`belka_normargs`** final (guardia de `\n`, `--exec=valor`, sin `--all`) → H-11.
- **`belka_desktop_sanitize`** + bloque de escritura de `.desktop` saneado → H-03.
- **`belka_progress`** final (stderr + guardias `-q`/`-j`) → H-09.
- **`belka_build_filelist`** con propagación de errores → H-06.
- **`belka_install_files`** con respaldo/rollback → H-12.
- **`belka_write_manifest` / `belka_manifest_read`** con `cat`/`term` → H-10.
- **`belka_jesc`** con escape de CR y JSON de `search` corregido → H-18.
- **`belka_download`** con gate de HTTPS → H-04 (parte 2).

Orden de aplicación sugerido para minimizar conflictos: primero funciones autocontenidas (H-09, H-11, H-18, H-10, H-04b, H-12, H-06), luego bloques dentro de `belka_perform_install` (H-04a, H-08, H-17, H-03), y al final los bucles de parseo (H-01, H-16, H-20) y puntos menores (H-05, H-15, H-21, H-22). Tras cada paso: `bash -n` + `sh -n` sobre `bin/belka` completo.

---

*Auditoría generada el 2026-11-10. Método: lectura completa (2677 líneas), `bash -n`/`sh -n`/`dash -n`/`busybox sh -n` (OK, los dos últimos vía `nix-shell`), `shellcheck -s sh -x` (vía `nix-shell`), inspección manual según checklist (robustez/seguridad/corrección/portabilidad/mantenibilidad/rendimiento), y verificación de sospechas con fragmentos aislados (§3). Los snippets de corrección pasaron `bash -n` y `sh -n` en `/tmp/opencode/h*.sh`; los de lógica no trivial además se probaron funcionalmente con datos simulados sin efectos sobre el sistema.*

**Fase 2 — aplicación**: los 29 hallazgos corregibles se aplicaron sobre la copia `belka.fixed` (36 edits por rango de líneas del original + 9 edits de los hallazgos detectados en pruebas H-24 a H-29, con verificación `bash -n`/`sh -n`/`dash -n`/`busybox sh -n` tras cada uno). Call sites verificados con `grep -n` sobre la copia y `diff -u` revisado hunk por hunk (43 hunks, todos mapeados en `CAMBIOS_BELKA.md`). Único pendiente de decisión humana: endurecer los defaults de H-04 (parche duro listo en §H-04); los demás "pendientes" (H-14, H-11) son decisiones de alcance ya resueltas en la copia.

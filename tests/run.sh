#!/bin/sh
# belka — tests del modo declarativo (etapas 0 y 1).
#
# Uso:
#   sh tests/run.sh
#   BELKA_SH=dash dash tests/run.sh
#   BELKA_SH=bash bash tests/run.sh
#
# No usa red: las pruebas de red llegan en etapas posteriores con curl falso.

set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BELKA_BIN=$ROOT/bin/belka
TOML_SRC=$ROOT/belka.toml
AWK_SRC=$ROOT/belka-toml.awk
BELKA_SH=${BELKA_SH:-sh}
SHA_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
SHA_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
SHA_C=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc

[ -f "$BELKA_BIN" ] || { printf 'no se encuentra %s\n' "$BELKA_BIN" >&2; exit 2; }
[ -f "$TOML_SRC" ] || { printf 'no se encuentra %s\n' "$TOML_SRC" >&2; exit 2; }
[ -f "$AWK_SRC" ] || { printf 'no se encuentra %s\n' "$AWK_SRC" >&2; exit 2; }

TESTS_RUN=0
TESTS_FAIL=0
SBOXES=''
T=''

t_cleanup() {
    for _t_dir in $SBOXES; do
        rm -rf "$_t_dir"
    done
}
trap t_cleanup 0

t_sandbox() {
    _t_dir=$(mktemp -d "${TMPDIR:-/tmp}/bdc.XXXXXX" 2>/dev/null) ||
        _t_dir="${TMPDIR:-/tmp}/bdc.$$.$TESTS_RUN"
    [ -d "$_t_dir" ] || mkdir -p "$_t_dir"
    SBOXES="$SBOXES $_t_dir"
    mkdir -p "$_t_dir/home" "$_t_dir/xdg/belka" "$_t_dir/xdgdata" \
        "$_t_dir/cache" "$_t_dir/tmp" "$_t_dir/fakebin" "$_t_dir/fakehttp" \
        "$_t_dir/syslib"
    : > "$_t_dir/fakehttp/map"
    cat > "$_t_dir/fakebin/curl" <<'EOF'
#!/bin/sh
[ -n "${FAKE_CURL_LOG:-}" ] && printf '%s\n' "$*" >> "$FAKE_CURL_LOG"
exit 1
EOF
    cat > "$_t_dir/fakebin/wget" <<'EOF'
#!/bin/sh
out=''
url=''
while [ $# -gt 0 ]; do
    case $1 in
        -O) out=$2; shift 2 ;;
        -*) shift ;;
        *) url=$1; shift ;;
    esac
done
[ -n "${FAKEHTTP_DIR:-}" ] || exit 1
[ -n "$out" ] && [ -n "$url" ] || exit 1
while IFS="$(printf '\t')" read -r _fu _fp; do
    if [ "$_fu" = "$url" ]; then
        cp "$_fp" "$out"
        exit 0
    fi
done < "$FAKEHTTP_DIR/map"
exit 1
EOF
    cat > "$_t_dir/fakebin/uname" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-m" ]; then
    printf '%s\n' "${FAKE_UNAME_M:-x86_64}"
else
    exec /usr/bin/uname "$@"
fi
EOF
    cat > "$_t_dir/fakebin/readelf" <<'EOF'
#!/bin/sh
_v=0
_d=0
_syms=0
_file=''
for _a in "$@"; do
    case $_a in
        -V) _v=1 ;;
        -d) _d=1 ;;
        --dyn-syms) _syms=1 ;;
        -W) ;;
        -*) ;;
        *) _file=$_a ;;
    esac
done
_base=${_file##*/}
_dir=${FAKE_READELF_DIR:-}
if [ "$_v" = 1 ]; then
    _any=0
    if [ -n "$_dir" ] && [ -f "$_dir/$_base.verneed" ]; then
        _any=1
        printf "Version needs section '.gnu.version_r' contains 1 entries:\n"
        printf ' Addr: 0x0000000000000000  Offset: 0x0000000000000000  Link: 1 (.dynstr)\n'
        LC_ALL=C awk -F "$(printf '\t')" 'NF >= 3 {
            printf "  000000: Version: 1  File: %s  Cnt: 1\n", $1
            printf "  0x0010:   Name: %s  Flags: %s  Version: %s\n", $2, (NF >= 4 ? $4 : "none"), $3
        }' "$_dir/$_base.verneed"
    fi
    if [ -n "$_dir" ] && [ -f "$_dir/$_base.verdef" ]; then
        _any=1
        printf "Version definition section '.gnu.version_d' contains 1 entries:\n"
        LC_ALL=C awk 'NF {
            printf "  0x%04x: Rev: 1  Flags: none  Index: %d  Cnt: 1  Name: %s\n", (NR - 1) * 16, NR + 1, $0
        }' "$_dir/$_base.verdef"
    fi
    if [ "$_any" = 1 ]; then
        exit 0
    fi
    [ -n "${FAKE_READELF_GLIBC:-}" ] &&
        printf '  0x0000:   Name: GLIBC_%s\n' "$FAKE_READELF_GLIBC"
    exit 0
fi
if [ "$_d" = 1 ]; then
    if [ -n "$_dir" ] && [ -f "$_dir/$_base.needed" ]; then
        while IFS= read -r _n; do
            [ -n "$_n" ] || continue
            printf ' 0x0000000000000001 (NEEDED)             Shared library: [%s]\n' "$_n"
        done < "$_dir/$_base.needed"
        if [ -f "$_dir/$_base.rpath" ]; then
            _rp=$(cat "$_dir/$_base.rpath")
            [ -n "$_rp" ] &&
                printf ' 0x000000000000000f (RPATH)              Library rpath: [%s]\n' "$_rp"
        fi
        if [ -f "$_dir/$_base.runpath" ]; then
            _rnp=$(cat "$_dir/$_base.runpath")
            [ -n "$_rnp" ] &&
                printf ' 0x000000000000001d (RUNPATH)            Library runpath: [%s]\n' "$_rnp"
        fi
        exit 0
    fi
    for _n in ${FAKE_READELF_NEEDED:-}; do
        printf ' 0x0000000000000001 (NEEDED)             Shared library: [%s]\n' "$_n"
    done
    [ -n "${FAKE_READELF_RPATH:-}" ] &&
        printf ' 0x000000000000000f (RPATH)              Library rpath: [%s]\n' "$FAKE_READELF_RPATH"
    [ -n "${FAKE_READELF_RUNPATH:-}" ] &&
        printf ' 0x000000000000001d (RUNPATH)            Library runpath: [%s]\n' "$FAKE_READELF_RUNPATH"
    exit 0
fi
if [ "$_syms" = 1 ]; then
    if [ -n "$_dir" ] && [ -f "$_dir/$_base.dynsyms" ]; then
        LC_ALL=C awk -F "$(printf '\t')" '
            $1 == "D" { n++; printf "%6d: %016x %6d FUNC    GLOBAL DEFAULT   12 %s\n", n, 4096 + n, 16, $2; next }
            $1 == "DV" { n++; printf "%6d: %016x %6d FUNC    GLOBAL DEFAULT   12 %s@@%s\n", n, 4096 + n, 16, $2, $3; next }
            $1 == "U" { n++; printf "%6d: %016x %6d FUNC    GLOBAL DEFAULT  UND %s\n", n, 0, 0, $2; next }
            $1 == "UV" { n++; printf "%6d: %016x %6d FUNC    GLOBAL DEFAULT  UND %s@%s (%s)\n", n, 0, 0, $2, $3, $4; next }
            $1 == "UW" { n++; printf "%6d: %016x %6d FUNC    WEAK   DEFAULT  UND %s\n", n, 0, 0, $2; next }
            $1 == "UVW" { n++; printf "%6d: %016x %6d FUNC    WEAK   DEFAULT  UND %s@%s (%s)\n", n, 0, 0, $2, $3, $4; next }
        ' "$_dir/$_base.dynsyms"
    fi
    exit 0
fi
exit 0
EOF
    # ldd no debe ejecutarse sobre binarios de paquetes (puede correr su interprete).
    cat > "$_t_dir/fakebin/ldd" <<'EOF'
#!/bin/sh
[ -n "${FAKE_LDD_TRAP:-}" ] && printf 'ldd %s\n' "$*" >> "$FAKE_LDD_TRAP"
printf '%s\n' 'ldd (GNU libc) 2.39'
EOF
    # ldconfig simulado: solo los sonames de FAKE_LDCONFIG estan en el sistema.
    cat > "$_t_dir/fakebin/ldconfig" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-p" ] || exit 0
printf '%s\n' 'libc.so.6 (libc6,x86-64) => /lib/libc.so.6'
for _l in ${FAKE_LDCONFIG:-}; do
    printf '%s (libc6,x86-64) => /usr/lib/%s\n' "$_l" "$_l"
done
exit 0
EOF
    chmod +x "$_t_dir/fakebin/curl" "$_t_dir/fakebin/wget" \
        "$_t_dir/fakebin/uname" "$_t_dir/fakebin/readelf" \
        "$_t_dir/fakebin/ldd" "$_t_dir/fakebin/ldconfig"
    printf '%s\n' "$_t_dir"
}

t_belka() {
    env -i PATH="${T_PATH:-$T/fakebin:$PATH}" HOME="$T/home" \
        XDG_CONFIG_HOME="$T/xdg" XDG_DATA_HOME="$T/xdgdata" \
        XDG_CACHE_HOME="$T/cache" TMPDIR="$T/tmp" \
        BELKA_PREFIX="$T/prefix" BELKA_STATE_DIR="$T/state" \
        BELKA_CACHE_DIR="$T/cache" FAKEHTTP_DIR="$T/fakehttp" \
        BELKA_INDEX_URL="${T_INDEX_URL:-}" \
        BELKA_COLOR="${T_COLOR:-never}" \
        FAKE_UNAME_M="${T_UNAME_M:-x86_64}" \
        FAKE_READELF_NEEDED="${T_READELF_NEEDED:-}" \
        FAKE_READELF_GLIBC="${T_READELF_GLIBC:-}" \
        FAKE_READELF_RPATH="${T_READELF_RPATH:-}" \
        FAKE_READELF_RUNPATH="${T_READELF_RUNPATH:-}" \
        FAKE_READELF_DIR="$T/readelf" \
        FAKE_LDD_TRAP="${T_LDD_TRAP:-}" \
        FAKE_LDD_MODE="${T_LDD_MODE:-}" \
        FAKE_LDCONFIG="${T_LDCONFIG:-}" \
        BELKA_ARCH_DEPS_MAX="${T_ARCH_DEPS_MAX:-}" \
        BELKA_ARCH_DEPS_DEPTH="${T_ARCH_DEPS_DEPTH:-}" \
        BELKA_ARCH_EXCLUDE="${T_ARCH_EXCLUDE:-}" \
        BELKA_ARCH_SYS_LIBDIRS="$T/syslib" \
        BELKA_ARCH_VERIFY="${T_ARCH_VERIFY:-auto}" \
        BELKA_ARCH_MIRROR="${T_ARCH_MIRROR:-file://$T/mirror}" \
        BELKA_DC_DIR="${T_DC_DIR:-}" \
        "$BELKA_SH" "$BELKA_BIN" "$@"
}

t_gen() {
    t_belka __dc-gen "$@"
}

# Crea una generacion con un solo comando y devuelve su numero.
t_make_gen() {
    _t_mg_name=$1
    _t_mg_target=$T/prefix/store/$_t_mg_name/1.0/tree/bin/$_t_mg_name
    mkdir -p "$(dirname "$_t_mg_target")" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_t_mg_target" || return 1
    chmod +x "$_t_mg_target" || return 1
    _t_mg_stage=$(t_gen begin) || return 1
    t_gen add-link "$_t_mg_stage" "$_t_mg_name" "$_t_mg_target" || return 1
    t_gen add-meta "$_t_mg_stage" "$_t_mg_name" 1.0 "$SHA_A" \
        "https://x/$_t_mg_name" || return 1
    t_gen commit "$_t_mg_stage"
}

t_toml() {
    mkdir -p "$T/xdg/belka"
    cat > "$T/xdg/belka/belka.toml"
}

t_url() {
    printf '%s\t%s\n' "$1" "$2" >> "$T/fakehttp/map"
}

# Escribe un indice TSV minimo: nombre, version, url, sha.
t_index() {
    _t_i_file=$1
    shift
    : > "$_t_i_file"
    for _t_i_line in "$@"; do
        printf '%s\n' "$_t_i_line" >> "$_t_i_file"
    done
}

# Crea un tar.gz con bin/<cmd> dentro de un directorio de nivel superior.
t_tar_pkg() {
    _t_tp_dir=$1
    _t_tp_top=$2
    _t_tp_cmd=$3
    _t_tp_out=$4
    mkdir -p "$_t_tp_dir/$_t_tp_top/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_t_tp_dir/$_t_tp_top/bin/$_t_tp_cmd" || return 1
    chmod +x "$_t_tp_dir/$_t_tp_top/bin/$_t_tp_cmd" || return 1
    tar -czf "$_t_tp_out" -C "$_t_tp_dir" "$_t_tp_top" || return 1
}

t_tar_moz() {
    _t_tm_dir=$1
    _t_tm_top=$2
    _t_tm_cmd=$3
    _t_tm_out=$4
    mkdir -p "$_t_tm_dir/$_t_tm_top" || return 1
    {
        printf '#!/bin/sh\n'
        printf 'printf "%%s\\n" "${MOZ_LEGACY_PROFILES-}"\n'
    } > "$_t_tm_dir/$_t_tm_top/$_t_tm_cmd" || return 1
    chmod +x "$_t_tm_dir/$_t_tm_top/$_t_tm_cmd" || return 1
    printf '[App]\nVendor=Mozilla\nName=TestFox\nProfile=testfox\n' \
        > "$_t_tm_dir/$_t_tm_top/application.ini" || return 1
    tar -czf "$_t_tm_out" -C "$_t_tm_dir" "$_t_tm_top" || return 1
}

t_sha() {
    sha256sum "$1" | awk '{print $1}'
}

# Crea un paquete Arch (.pkg.tar.zst) y su entrada de índice en un mirror local.
# Argumentos: mirror repo nombre version [bin...]
# El primer bin genera un .desktop Exec=/usr/bin/<bin>.
t_arch_pkg() {
    _t_ap_mirror=$1
    _t_ap_repo=$2
    _t_ap_name=$3
    _t_ap_ver=$4
    shift 4
    [ $# -ge 1 ] || return 1
    command -v zstd >/dev/null 2>&1 || return 1
    _t_ap_src=$_t_ap_mirror/.build/$_t_ap_name
    mkdir -p "$_t_ap_src/usr/bin" "$_t_ap_src/usr/share/applications" || return 1
    for _t_ap_b in "$@"; do
        printf '#!/bin/sh\nexit 0\n' > "$_t_ap_src/usr/bin/$_t_ap_b" || return 1
        chmod +x "$_t_ap_src/usr/bin/$_t_ap_b" || return 1
    done
    printf '[Desktop Entry]\nType=Application\nName=%s\nExec=/usr/bin/%s\nIcon=%s\n' \
        "$_t_ap_name" "$1" "$_t_ap_name" \
        > "$_t_ap_src/usr/share/applications/$_t_ap_name.desktop" || return 1
    _t_ap_fn="$_t_ap_name-$_t_ap_ver-x86_64.pkg.tar.zst"
    mkdir -p "$_t_ap_mirror/$_t_ap_repo/os/x86_64" || return 1
    tar -cf "$_t_ap_src.tar" -C "$_t_ap_src" . || return 1
    zstd -q -f "$_t_ap_src.tar" \
        -o "$_t_ap_mirror/$_t_ap_repo/os/x86_64/$_t_ap_fn" || return 1
    rm -f "$_t_ap_src.tar"
    _t_ap_sha=$(t_sha "$_t_ap_mirror/$_t_ap_repo/os/x86_64/$_t_ap_fn")
    _t_ap_db=$_t_ap_mirror/.db/$_t_ap_repo/$_t_ap_name-$_t_ap_ver
    mkdir -p "$_t_ap_db" || return 1
    {
        printf '%%FILENAME%%\n%s\n\n' "$_t_ap_fn"
        printf '%%NAME%%\n%s\n\n' "$_t_ap_name"
        printf '%%VERSION%%\n%s\n\n' "$_t_ap_ver"
        printf '%%SHA256SUM%%\n%s\n\n' "$_t_ap_sha"
        printf '%%DEPENDS%%\n%s\n\n' "${T_ARCH_DEPENDS:-glibc}"
    } > "$_t_ap_db/desc" || return 1
}

# Crea un paquete de Arch con librerias (sin binarios) y su entrada de indice.
# Argumentos: mirror repo nombre version provides(coma) [depends(coma)]
t_arch_lib() {
    _t_al_mirror=$1
    _t_al_repo=$2
    _t_al_name=$3
    _t_al_ver=$4
    _t_al_provides=${5:-}
    _t_al_depends=${6:-glibc}
    command -v zstd >/dev/null 2>&1 || return 1
    _t_al_src=$_t_al_mirror/.build/$_t_al_name
    mkdir -p "$_t_al_src/usr/lib" || return 1
    printf '%s\n' "$_t_al_provides" | tr ',' '\n' |
        while IFS= read -r _t_al_so; do
            [ -n "$_t_al_so" ] || continue
            _t_al_so=${_t_al_so%%=*}
            printf 'lib\n' > "$_t_al_src/usr/lib/$_t_al_so" || exit 1
        done || return 1
    _t_al_fn="$_t_al_name-$_t_al_ver-x86_64.pkg.tar.zst"
    mkdir -p "$_t_al_mirror/$_t_al_repo/os/x86_64" || return 1
    tar -cf "$_t_al_src.tar" -C "$_t_al_src" . || return 1
    zstd -q -f "$_t_al_src.tar" \
        -o "$_t_al_mirror/$_t_al_repo/os/x86_64/$_t_al_fn" || return 1
    rm -f "$_t_al_src.tar"
    _t_al_sha=$(t_sha "$_t_al_mirror/$_t_al_repo/os/x86_64/$_t_al_fn")
    _t_al_db=$_t_al_mirror/.db/$_t_al_repo/$_t_al_name-$_t_al_ver
    mkdir -p "$_t_al_db" || return 1
    {
        printf '%%FILENAME%%\n%s\n\n' "$_t_al_fn"
        printf '%%NAME%%\n%s\n\n' "$_t_al_name"
        printf '%%VERSION%%\n%s\n\n' "$_t_al_ver"
        printf '%%SHA256SUM%%\n%s\n\n' "$_t_al_sha"
        printf '%%DEPENDS%%\n%s\n\n' "$_t_al_depends"
        [ -z "$_t_al_provides" ] ||
            printf '%%PROVIDES%%\n%s\n\n' "$_t_al_provides" | tr ',' '\n'
    } > "$_t_al_db/desc" || return 1
}

# Stubs de las herramientas de cache post-instalacion de [arch].
# Argumentos: directorio fakebin archivo-log
t_arch_cache_stubs() {
    _t_acs_bin=$1
    _t_acs_log=$2
    cat > "$_t_acs_bin/glib-compile-schemas" <<EOF
#!/bin/sh
printf 'glib-compile-schemas %s\\n' "\$*" >> "$_t_acs_log"
_out=''
for _a in "\$@"; do
    case \$_a in
        --targetdir=*) _out=\${_a#--targetdir=} ;;
        --targetdir) shift; _out=\$1 ;;
    esac
done
[ -n "\$_out" ] || exit 1
mkdir -p "\$_out" || exit 1
: > "\$_out/gschemas.compiled"
EOF
    cat > "$_t_acs_bin/update-mime-database" <<EOF
#!/bin/sh
printf 'update-mime-database %s\\n' "\$*" >> "$_t_acs_log"
_dir=\${1:-}
[ -d "\$_dir" ] || exit 1
: > "\$_dir/mime.cache"
EOF
    cat > "$_t_acs_bin/update-desktop-database" <<EOF
#!/bin/sh
printf 'update-desktop-database %s\\n' "\$*" >> "$_t_acs_log"
_dir=\${1:-}
[ -d "\$_dir" ] || exit 1
: > "\$_dir/mimeinfo.cache"
EOF
    chmod +x "$_t_acs_bin/glib-compile-schemas" \
        "$_t_acs_bin/update-mime-database" \
        "$_t_acs_bin/update-desktop-database"
    cat > "$_t_acs_bin/gtk-update-icon-cache" <<EOF
#!/bin/sh
printf 'gtk-update-icon-cache %s\\n' "\$*" >> "$_t_acs_log"
exit 1
EOF
    chmod +x "$_t_acs_bin/gtk-update-icon-cache"
}

# Arma un PATH sin las herramientas de cache de [arch], conservando el resto.
# Argumentos: directorio-destino
t_arch_path_without_cache_tools() {
    _t_apw_out=$1
    mkdir -p "$_t_apw_out" || return 1
    _t_apw_oldifs=$IFS
    IFS=:
    for _t_apw_d in $PATH; do
        [ -d "$_t_apw_d" ] || continue
        for _t_apw_f in "$_t_apw_d"/*; do
            [ -f "$_t_apw_f" ] && [ -x "$_t_apw_f" ] || continue
            _t_apw_b=${_t_apw_f##*/}
            case $_t_apw_b in
                glib-compile-schemas|update-mime-database|update-desktop-database)
                    continue
                    ;;
            esac
            [ -e "$_t_apw_out/$_t_apw_b" ] ||
                ln -s "$_t_apw_f" "$_t_apw_out/$_t_apw_b" || {
                IFS=$_t_apw_oldifs
                return 1
            }
        done
    done
    IFS=$_t_apw_oldifs
    return 0
}

# Empaqueta las entradas de índice de un repo y deja <repo>.db en el mirror.
# Argumentos: mirror repo
# Publica un arbol ya armado como paquete zst en el mirror y su desc.
# Argumentos: mirror repo nombre version dir-fuente
t_arch_publish() {
    _t_pb_mirror=$1
    _t_pb_repo=$2
    _t_pb_name=$3
    _t_pb_ver=$4
    _t_pb_src=$5
    command -v zstd >/dev/null 2>&1 || return 1
    _t_pb_fn="$_t_pb_name-$_t_pb_ver-x86_64.pkg.tar.zst"
    mkdir -p "$_t_pb_mirror/$_t_pb_repo/os/x86_64" || return 1
    tar -cf "$_t_pb_src.tar" -C "$_t_pb_src" . || return 1
    zstd -q -f "$_t_pb_src.tar" \
        -o "$_t_pb_mirror/$_t_pb_repo/os/x86_64/$_t_pb_fn" || return 1
    rm -f "$_t_pb_src.tar"
    _t_pb_sha=$(t_sha "$_t_pb_mirror/$_t_pb_repo/os/x86_64/$_t_pb_fn")
    _t_pb_db=$_t_pb_mirror/.db/$_t_pb_repo/$_t_pb_name-$_t_pb_ver
    mkdir -p "$_t_pb_db" || return 1
    {
        printf '%%FILENAME%%\n%s\n\n' "$_t_pb_fn"
        printf '%%NAME%%\n%s\n\n' "$_t_pb_name"
        printf '%%VERSION%%\n%s\n\n' "$_t_pb_ver"
        printf '%%SHA256SUM%%\n%s\n\n' "$_t_pb_sha"
        printf '%%DEPENDS%%\n%s\n\n' "${T_ARCH_PUBLISH_DEPENDS:-glibc}"
    } > "$_t_pb_db/desc" || return 1
}

# Lista los enlaces absolutos bajo un arbol (deberia quedar vacio en el store).
t_abs_links() {
    find "$1" -type l -print 2>/dev/null | while IFS= read -r _t_al; do
        case $(readlink "$_t_al" 2>/dev/null) in
            /*) printf '%s\n' "$_t_al" ;;
        esac
    done
}

t_arch_db() {
    _t_ad_mirror=$1
    _t_ad_repo=$2
    mkdir -p "$_t_ad_mirror/.db/$_t_ad_repo" \
        "$_t_ad_mirror/$_t_ad_repo/os/x86_64" || return 1
    # Los repos oficiales siempre existen. Para que core no quede vacio (el
    # parser lo rechaza) se agrega un paquete inerte de relleno.
    mkdir -p "$_t_ad_mirror/.db/core/coreplaceholder-1.0-1" \
        "$_t_ad_mirror/core/os/x86_64" || return 1
    {
        printf '%%FILENAME%%\ncoreplaceholder-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\ncoreplaceholder\n\n%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' \
            '0000000000000000000000000000000000000000000000000000000000000000'
    } > "$_t_ad_mirror/.db/core/coreplaceholder-1.0-1/desc" || return 1
    tar -czf "$_t_ad_mirror/core/os/x86_64/core.db" \
        -C "$_t_ad_mirror/.db/core" . || return 1
    tar -czf "$_t_ad_mirror/$_t_ad_repo/os/x86_64/$_t_ad_repo.db" \
        -C "$_t_ad_mirror/.db/$_t_ad_repo" . || return 1
    # Cada .db nuevo invalida el índice cacheado del sandbox.
    rm -rf "$T/cache/dc/arch"
}

# Los tests de [arch] necesitan zstd para armar los paquetes.
t_arch_can() {
    command -v zstd >/dev/null 2>&1
}

t_line() {
    grep -qxF -- "$2" "$1"
}

t_run() {
    TESTS_RUN=$((TESTS_RUN + 1))
    if "$@" >"$TMPBASE/last.log" 2>&1; then
        printf 'ok   - %s\n' "$1"
    else
        TESTS_FAIL=$((TESTS_FAIL + 1))
        printf 'FAIL - %s\n' "$1"
        sed 's/^/       /' "$TMPBASE/last.log" >&2
    fi
}

TMPBASE=$(mktemp -d "${TMPDIR:-/tmp}/bdclog.XXXXXX" 2>/dev/null) ||
    TMPBASE="${TMPDIR:-/tmp}/bdclog.$$"
SBOXES="$SBOXES $TMPBASE"

# --------------------------------------------------------------------------
# 0) Parser y plantilla
# --------------------------------------------------------------------------

test_parser_template() {
    T=$(t_sandbox)
    cp "$TOML_SRC" "$T/orig.toml"
    awk -f "$AWK_SRC" "$TOML_SRC" > "$T/parsed" || return 1
    cmp "$TOML_SRC" "$T/orig.toml" >/dev/null 2>&1 || return 1
    t_line "$T/parsed" "$(printf 'repos[]\thttps://github.com/ezequielgk/Belka')" || return 1
    if grep -q '^packages\[\]' "$T/parsed"; then
        printf 'la plantilla no deberia emitir packages activos\n' >&2
        return 1
    fi
    if grep -q '^external\.' "$T/parsed"; then
        printf 'la plantilla no deberia emitir external activos\n' >&2
        return 1
    fi
}

test_embedded_parser() {
    T=$(t_sandbox)
    t_belka __dc-parser > "$T/parser.awk" || return 1
    cmp "$T/parser.awk" "$AWK_SRC" >/dev/null 2>&1
}

test_embedded_template() {
    T=$(t_sandbox)
    t_belka __dc-template > "$T/template.toml" || return 1
    cmp "$T/template.toml" "$TOML_SRC" >/dev/null 2>&1
}

# --------------------------------------------------------------------------
# 1) Carga y validacion
# --------------------------------------------------------------------------

test_defaults() {
    T=$(t_sandbox)
    cp "$TOML_SRC" "$T/xdg/belka/belka.toml"
    t_belka __dc-dump > "$T/out" || return 1
    t_line "$T/out" "$(printf 'toml\t%s' "$T/xdg/belka/belka.toml")" || return 1
    t_line "$T/out" "$(printf 'lock\t%s' "$T/xdg/belka/belka.lock")" || return 1
    t_line "$T/out" "$(printf 'repos[]\thttps://github.com/ezequielgk/Belka')" || return 1
    t_line "$T/out" "$(printf 'rebuild.update\t0')" || return 1
    t_line "$T/out" "$(printf 'rebuild.jobs\t4')" || return 1
    t_line "$T/out" "$(printf 'rebuild.verify\t1')" || return 1
    t_line "$T/out" "$(printf 'rebuild.offline\t0')" || return 1
    t_line "$T/out" "$(printf 'switch.prune\t0')" || return 1
    t_line "$T/out" "$(printf 'switch.keep_generations\t5')" || return 1
    t_line "$T/out" "$(printf 'switch.on_conflict\task')" || return 1
    t_line "$T/out" "$(printf 'switch.dry_run\t0')" || return 1
    if grep -q '^package	' "$T/out"; then
        printf 'no deberia haber packages\n' >&2
        return 1
    fi
}

t_custom_toml() {
    cat <<'EOF'
repos = [
  "https://github.com/acme/repo",
  "file:///tmp/index.tsv",
]
packages = [
  "foo",
  "bar@2.0",
  "tool",
  "mine",
]
[external]
tool = "github:acme/tool"
[external.deep]
source = "https://example.com/deep.tar.gz"
version = "1.0"
asset = "*linux-x86_64*.tar.gz"
bin = [
  "deep",
  "deepctl",
]
[external.deep.extra]
source = "https://example.com/extra.tar.xz"
[local]
mine = "~/Descargas/mine.AppImage"
[rebuild]
update = false
jobs = 2
verify = true
offline = false
[switch]
prune = false
keep_generations = 3
on_conflict = "replace"
dry_run = false
EOF
}

test_custom_config() {
    T=$(t_sandbox)
    t_custom_toml | t_toml || return 1
    t_belka __dc-dump > "$T/out" || return 1
    t_line "$T/out" "$(printf 'package\tfoo\t-')" || return 1
    t_line "$T/out" "$(printf 'package\tbar\t2.0')" || return 1
    t_line "$T/out" "$(printf 'external\ttool\tgithub:acme/tool\t-\t-\t-')" || return 1
    t_line "$T/out" "$(printf 'external\tdeep\thttps://example.com/deep.tar.gz\t1.0\t*linux-x86_64*.tar.gz\tdeep,deepctl')" || return 1
    t_line "$T/out" "$(printf 'external\tdeep.extra\thttps://example.com/extra.tar.xz\t-\t-\t-')" || return 1
    t_line "$T/out" "$(printf 'local\tmine\t%s/Descargas/mine.AppImage' "$T/home")" || return 1
    t_line "$T/out" "$(printf 'override\ttool')" || return 1
    t_line "$T/out" "$(printf 'override\tmine')" || return 1
    t_line "$T/out" "$(printf 'rebuild.jobs\t2')" || return 1
    t_line "$T/out" "$(printf 'switch.keep_generations\t3')" || return 1
    t_line "$T/out" "$(printf 'switch.on_conflict\treplace')" || return 1
}

test_parser_dotted_simple_key() {
    T=$(t_sandbox)
    printf 'packages = [\n]\n\n[external]\nheroic-games-launcher.librewolf = "https://dl.test/librewolf.AppImage"\nsetuptool+ = "https://dl.test/setuptool.tar.gz"\n' |
        t_toml || return 1
    t_belka __dc-dump > "$T/out" || return 1
    t_line "$T/out" "$(printf 'external\theroic-games-launcher.librewolf\thttps://dl.test/librewolf.AppImage\t-\t-\t-')" || return 1
    t_line "$T/out" "$(printf 'external\tsetuptool+\thttps://dl.test/setuptool.tar.gz\t-\t-\t-')" || return 1
}

test_precedence() {
    T=$(t_sandbox)
    t_custom_toml | t_toml || return 1
    t_belka __dc-dump --update --jobs=8 --no-verify --offline --prune \
        --keep=2 --dry-run > "$T/out" || return 1
    t_line "$T/out" "$(printf 'rebuild.update\t1')" || return 1
    t_line "$T/out" "$(printf 'rebuild.jobs\t8')" || return 1
    t_line "$T/out" "$(printf 'rebuild.verify\t0')" || return 1
    t_line "$T/out" "$(printf 'rebuild.offline\t1')" || return 1
    t_line "$T/out" "$(printf 'switch.prune\t1')" || return 1
    t_line "$T/out" "$(printf 'switch.keep_generations\t2')" || return 1
    t_line "$T/out" "$(printf 'switch.dry_run\t1')" || return 1
}

t_bad_config() {
    _t_desc=$1
    shift
    T=$(t_sandbox)
    printf '%s\n' "$@" > "$T/xdg/belka/belka.toml"
    if t_belka __dc-dump > /dev/null 2> "$T/err"; then
        printf 'se esperaba error: %s\n' "$_t_desc" >&2
        return 1
    fi
    if [ ! -s "$T/err" ]; then
        printf 'error sin mensaje: %s\n' "$_t_desc" >&2
        return 1
    fi
}

test_invalid_configs() {
    t_bad_config 'clave desconocida' 'unknown = "x"' || return 1
    t_bad_config 'parser roto' 'esto no es toml' || return 1
    t_bad_config 'external sin source' '[external.foo]' 'version = "1"' || return 1
    t_bad_config 'external y local' '[external]' 'foo = "github:a/b"' '[local]' 'foo = "/tmp/x"' || return 1
    t_bad_config 'local relativo' '[local]' 'foo = "bar/baz"' || return 1
    t_bad_config 'package duplicado' 'packages = [' '  "foo",' '  "foo",' ']' || return 1
    t_bad_config 'bool invalido' '[rebuild]' 'verify = "yes"' || return 1
    t_bad_config 'jobs cero' '[rebuild]' 'jobs = 0' || return 1
    t_bad_config 'on_conflict invalido' '[switch]' 'on_conflict = "maybe"' || return 1
    t_bad_config 'keep cero' '[switch]' 'keep_generations = 0' || return 1
    t_bad_config 'repo ftp' 'repos = [' '  "ftp://x",' ']' || return 1
    t_bad_config 'repo duplicado' 'repos = [' '  "https://a/x",' '  "https://a/x",' ']' || return 1
    t_bad_config 'version con dos @' 'packages = [' '  "a@1@2",' ']' || return 1
    t_bad_config 'nombre con ruta' 'packages = [' '  "../x",' ']' || return 1
    t_bad_config 'source vacio' '[external]' 'foo = ""' || return 1
    t_bad_config 'clave duplicada' '[rebuild]' 'jobs = 1' '[rebuild]' 'jobs = 2' || return 1
}

test_missing_toml() {
    T=$(t_sandbox)
    if t_belka __dc-dump > /dev/null 2> "$T/err"; then
        printf 'se esperaba error sin belka.toml\n' >&2
        return 1
    fi
    grep -q 'belka.toml' "$T/err"
}

test_flag_errors() {
    T=$(t_sandbox)
    if t_belka __dc-dump --jobs > /dev/null 2>&1; then
        printf '%s\n' '--jobs sin valor deberia fallar' >&2
        return 1
    fi
    if t_belka __dc-dump --jobs 0 > /dev/null 2>&1; then
        printf '%s\n' '--jobs 0 deberia fallar' >&2
        return 1
    fi
    if t_belka __dc-dump --keep abc > /dev/null 2>&1; then
        printf '%s\n' '--keep abc deberia fallar' >&2
        return 1
    fi
    if t_belka __dc-dump --bogus > /dev/null 2>&1; then
        printf 'flag desconocido deberia fallar\n' >&2
        return 1
    fi
    if t_belka __dc-dump foo > /dev/null 2>&1; then
        printf 'argumento extra deberia fallar\n' >&2
        return 1
    fi
}


# --------------------------------------------------------------------------
# 2) Lockfile
# --------------------------------------------------------------------------

test_lock_read_comments() {
    T=$(t_sandbox)
    printf '# generado por belka, no editar\n# otro comentario\nfoo\t1.0\t%s\thttps://x/f\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    t_belka __dc-lock-dump > "$T/out" || return 1
    [ "$(wc -l < "$T/out")" -eq 1 ] || return 1
    t_line "$T/out" "$(printf 'foo\t1.0\t%s\thttps://x/f' "$SHA_A")"
}

test_lock_missing() {
    T=$(t_sandbox)
    t_belka __dc-lock-dump > "$T/out" || return 1
    [ ! -s "$T/out" ]
}

test_lock_field_errors() {
    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/f\nbar\t2.0\thttps://x/b\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    rc=0
    t_belka __dc-lock-dump > /dev/null 2> "$T/err" || rc=$?
    [ "$rc" -ne 0 ] || return 1
    grep -q 'línea 3' "$T/err" || return 1

    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/f\tsobra\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    rc=0
    t_belka __dc-lock-dump > /dev/null 2> "$T/err" || rc=$?
    [ "$rc" -ne 0 ] || return 1
    grep -q 'línea 2' "$T/err" || return 1

    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t\t%s\thttps://x/f\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    rc=0
    t_belka __dc-lock-dump > /dev/null 2> "$T/err" || rc=$?
    [ "$rc" -ne 0 ] || return 1
    grep -q 'campo vacio' "$T/err" || return 1

    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/f\nfoo\t2.0\t%s\thttps://x/f2\n' \
        "$SHA_A" "$SHA_B" > "$T/xdg/belka/belka.lock"
    rc=0
    t_belka __dc-lock-dump > /dev/null 2> "$T/err" || rc=$?
    [ "$rc" -ne 0 ] || return 1
    grep -q 'línea 3' "$T/err" || return 1
}

test_lock_write_sorted_atomic() {
    T=$(t_sandbox)
    printf 'zeta\t1.0\t%s\thttps://x/z\nalpha\t2.0\t%s\thttps://x/a\n' \
        "$SHA_A" "$SHA_B" > "$T/resolved.tsv"
    t_belka __dc-lock-reconcile --write "$T/resolved.tsv" > /dev/null || return 1
    [ "$(sed -n '1p' "$T/xdg/belka/belka.lock")" = '# generado por belka, no editar' ] || return 1
    [ "$(sed -n '2p' "$T/xdg/belka/belka.lock" | cut -f1)" = alpha ] || return 1
    [ "$(sed -n '3p' "$T/xdg/belka/belka.lock" | cut -f1)" = zeta ] || return 1
    [ -z "$(find "$T/xdg/belka" -name '.belka*' -print)" ] || return 1
    [ "$(wc -l < "$T/xdg/belka/belka.lock")" -eq 3 ]
}

test_lock_prune_undeclared() {
    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/f\nbar\t2.0\t%s\thttps://x/b\n' \
        "$SHA_A" "$SHA_B" > "$T/xdg/belka/belka.lock"
    printf 'foo\t1.0\t%s\thttps://x/f\n' "$SHA_A" > "$T/resolved.tsv"
    t_belka __dc-lock-reconcile --write "$T/resolved.tsv" > /dev/null || return 1
    t_belka __dc-lock-dump > "$T/out" || return 1
    [ "$(wc -l < "$T/out")" -eq 1 ] || return 1
    t_line "$T/out" "$(printf 'foo\t1.0\t%s\thttps://x/f' "$SHA_A")" || return 1
    if grep -q '^bar	' "$T/xdg/belka/belka.lock"; then
        printf 'bar deberia haber sido podado\n' >&2
        return 1
    fi
}

test_lock_repin_version() {
    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/f\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    printf 'foo\t2.0\t%s\thttps://x/f\n' "$SHA_B" > "$T/resolved.tsv"
    t_belka __dc-lock-reconcile --write "$T/resolved.tsv" > /dev/null || return 1
    t_line "$T/xdg/belka/belka.lock" "$(printf 'foo\t2.0\t%s\thttps://x/f' "$SHA_B")"
}

test_lock_repin_url() {
    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/viejo\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    printf 'foo\t1.0\t%s\thttps://x/nuevo\n' "$SHA_B" > "$T/resolved.tsv"
    t_belka __dc-lock-reconcile --write "$T/resolved.tsv" > /dev/null || return 1
    t_line "$T/xdg/belka/belka.lock" "$(printf 'foo\t1.0\t%s\thttps://x/nuevo' "$SHA_B")"
}

test_lock_hash_mismatch() {
    T=$(t_sandbox)
    printf '# generado por belka, no editar\nfoo\t1.0\t%s\thttps://x/f\n' \
        "$SHA_A" > "$T/xdg/belka/belka.lock"
    printf 'foo\t1.0\t%s\thttps://x/f\n' "$SHA_B" > "$T/resolved.tsv"
    rc=0
    t_belka __dc-lock-reconcile --write "$T/resolved.tsv" > /dev/null 2> "$T/err" || rc=$?
    [ "$rc" -eq 3 ] || return 1
    grep -q 'foo' "$T/err" || return 1
    grep -q 'aaaaaaaaaaaa' "$T/err" || return 1
    grep -q 'bbbbbbbbbbbb' "$T/err" || return 1
    grep -q 'belka update foo' "$T/err" || return 1
    t_line "$T/xdg/belka/belka.lock" "$(printf 'foo\t1.0\t%s\thttps://x/f' "$SHA_A")"
}

test_local_relative_message() {
    T=$(t_sandbox)
    printf '[local]\nfoo = "relativo/foo.AppImage"\n' > "$T/xdg/belka/belka.toml"
    rc=0
    t_belka __dc-dump > /dev/null 2> "$T/err" || rc=$?
    [ "$rc" -ne 0 ] || return 1
    grep -q 'ruta absoluta' "$T/err" || return 1
    grep -q '~' "$T/err"
}
# --------------------------------------------------------------------------
# 4) Repos y resolucion
# --------------------------------------------------------------------------

test_resolve_file_repo() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "# indice" \
        "$(printf 'foo\t1.0\thttps://x/foo-1.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")" \
        "$(printf 'foo\t2.0\thttps://x/foo-2.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_B")" \
        "$(printf 'bar\t3.0\thttps://x/bar.tgz\t%s\tBar\tbar\tUtility\tN\ttar' "$SHA_C")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar@3.0",\n]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" || return 1
    t_line "$T/out" "$(printf 'foo\t2.0\t%s\thttps://x/foo-2.tgz\trepo\tfile://%s/repo/packages.tsv\tfoo\tUtility\tN\ttar\t-\t-' "$SHA_B" "$T")" ||
        return 1
    t_line "$T/out" "$(printf 'bar\t3.0\t%s\thttps://x/bar.tgz\trepo\tfile://%s/repo/packages.tsv\tbar\tUtility\tN\ttar\t-\t-' "$SHA_C" "$T")" ||
        return 1
    [ "$(wc -l < "$T/out")" -eq 2 ] || return 1

    t_belka __dc-resolve --lock > "$T/lock" || return 1
    t_line "$T/lock" "$(printf 'foo\t2.0\t%s\thttps://x/foo-2.tgz' "$SHA_B")" ||
        return 1
    t_line "$T/lock" "$(printf 'bar\t3.0\t%s\thttps://x/bar.tgz' "$SHA_C")"
}

test_resolve_pin() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'tool\tv2.0\thttps://x/tool-v2.tgz\t%s\tTool\ttool\tUtility\tN\ttar' "$SHA_A")" \
        "$(printf 'tool\t1.0\thttps://x/tool-1.tgz\t%s\tTool\ttool\tUtility\tN\ttar' "$SHA_B")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "tool@2.0",\n]\n'
    } | t_toml || return 1
    t_belka __dc-resolve > "$T/out" || return 1
    t_line "$T/out" "$(printf 'tool\tv2.0\t%s\thttps://x/tool-v2.tgz\trepo\tfile://%s/repo/packages.tsv\ttool\tUtility\tN\ttar\t-\t-' "$SHA_A" "$T")"
}

test_resolve_errors() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "nope",\n]\n'
    } | t_toml || return 1
    if t_belka __dc-resolve > /dev/null 2> "$T/err"; then
        printf 'un paquete inexistente deberia fallar\n' >&2
        return 1
    fi
    grep -q 'nope' "$T/err" || return 1

    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo@9.9",\n]\n'
    } | t_toml || return 1
    if t_belka __dc-resolve > /dev/null 2> "$T/err"; then
        printf 'una version fija inexistente deberia fallar\n' >&2
        return 1
    fi
    grep -q 'foo@9.9' "$T/err" || return 1

    T=$(t_sandbox)
    printf 'repos = [\n  "https://example.com/repo.git",\n]\npackages = [\n  "foo",\n]\n' |
        t_toml || return 1
    if t_belka __dc-resolve > /dev/null 2> "$T/err"; then
        printf 'un repo no-GitHub sin .tsv deberia fallar\n' >&2
        return 1
    fi
    grep -q '\.tsv' "$T/err" || return 1

    T=$(t_sandbox)
    mkdir -p "$T/repo"
    printf 'foo\t1.0\thttps://x/foo.tgz\n' > "$T/repo/packages.tsv"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    if t_belka __dc-resolve > /dev/null 2> "$T/err"; then
        printf 'un indice con pocos campos deberia fallar\n' >&2
        return 1
    fi
    grep -q 'indice invalido' "$T/err" || return 1

    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo.tgz\t\tFoo\tfoo\tUtility\tN\ttar')"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    if t_belka __dc-resolve > /dev/null 2> "$T/err"; then
        printf 'un paquete sin sha256 deberia fallar\n' >&2
        return 1
    fi
    grep -q 'sha256' "$T/err"
}

test_resolve_repo_order() {
    T=$(t_sandbox)
    mkdir -p "$T/repo1" "$T/repo2"
    t_index "$T/repo1/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://x/uno.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    t_index "$T/repo2/packages.tsv" \
        "$(printf 'foo\t2.0\thttps://x/dos.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_B")"
    {
        printf 'repos = [\n  "file://%s/repo1/packages.tsv",\n  "file://%s/repo2/packages.tsv",\n]\n' "$T" "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka __dc-resolve > "$T/out" || return 1
    t_line "$T/out" "$(printf 'foo\t1.0\t%s\thttps://x/uno.tgz\trepo\tfile://%s/repo1/packages.tsv\tfoo\tUtility\tN\ttar\t-\t-' "$SHA_A" "$T")"
}

test_resolve_local() {
    T=$(t_sandbox)
    printf '#!/bin/sh\nexit 0\n' > "$T/app.AppImage"
    printf 'contenido\n' > "$T/tool.tar.gz"
    {
        printf 'packages = [\n  "app",\n  "tool",\n]\n'
        printf '[local]\napp = "%s/app.AppImage"\ntool = "%s/tool.tar.gz"\n' "$T" "$T"
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" || return 1
    _sha_app=$(sha256sum "$T/app.AppImage" | awk '{print $1}')
    _sha_tool=$(sha256sum "$T/tool.tar.gz" | awk '{print $1}')
    _ver_app=local-$(printf '%s' "$_sha_app" | cut -c1-12)
    t_line "$T/out" "$(printf 'app\t%s\t%s\tfile://%s/app.AppImage\tlocal\t%s/app.AppImage\tapp\tUtility\tN\tappimage\t-\t%s/app.AppImage' "$_ver_app" "$_sha_app" "$T" "$T" "$T")" ||
        return 1
    t_line "$T/out" "$(printf 'tool\tlocal-%s\t%s\tfile://%s/tool.tar.gz\tlocal\t%s/tool.tar.gz\ttool\tUtility\tN\ttar\t-\t%s/tool.tar.gz' "$(printf '%s' "$_sha_tool" | cut -c1-12)" "$_sha_tool" "$T" "$T" "$T")" ||
        return 1

    t_belka __dc-resolve --lock > "$T/lock" || return 1
    grep -q "^app$(printf '\t')" "$T/lock" || return 1

    T=$(t_sandbox)
    printf '[local]\nfalta = "%s/no-existe.AppImage"\n' "$T" | t_toml || return 1
    if t_belka __dc-resolve > /dev/null 2> "$T/err"; then
        printf 'un local inexistente deberia fallar\n' >&2
        return 1
    fi
    grep -q 'no existe' "$T/err"
}

test_resolve_local_override() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    printf '#!/bin/sh\nexit 0\n' > "$T/foo.AppImage"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
        printf '[local]\nfoo = "%s/foo.AppImage"\n' "$T"
    } | t_toml || return 1
    t_belka __dc-resolve > "$T/out" || return 1
    [ "$(wc -l < "$T/out")" -eq 1 ] || return 1
    [ "$(cut -f1 "$T/out")" = foo ] || return 1
    [ "$(cut -f5 "$T/out")" = local ]
}

test_resolve_github_route() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/dev.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    t_index "$T/repo/main.tsv" \
        "$(printf 'foo\t9.9\thttps://x/foo-nuevo.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_B")"
    t_url 'https://raw.githubusercontent.com/acme/recipes/dev/idx.tsv' \
        "$T/repo/dev.tsv"
    t_url 'https://raw.githubusercontent.com/acme/recipes/main/packages.tsv' \
        "$T/repo/main.tsv"
    T_INDEX_URL='https://raw.githubusercontent.com/base/own/dev/idx.tsv'
    export T_INDEX_URL
    {
        printf 'repos = [\n  "https://github.com/acme/recipes",\n]\n'
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" || return 1
    t_line "$T/out" "$(printf 'foo\t1.0\t%s\thttps://x/foo.tgz\trepo\thttps://github.com/acme/recipes\tfoo\tUtility\tN\ttar\t-\t-' "$SHA_A")" ||
        return 1
    _route=$(find "$T/cache/dc/repos" -name '*.url' -print | head -n 1)
    [ -n "$_route" ] || return 1
    grep -q 'dev/idx.tsv' "$_route" || return 1

    # Con el indice cacheado y fresco, ya no hace falta la red.
    : > "$T/fakehttp/map"
    t_belka __dc-resolve > "$T/out2" || return 1
    cmp "$T/out" "$T/out2" >/dev/null 2>&1 || return 1
    unset T_INDEX_URL
}

test_resolve_github_master_fallback() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    t_url 'https://raw.githubusercontent.com/acme/recipes/master/packages.tsv' \
        "$T/repo/packages.tsv"
    T_INDEX_URL='https://raw.githubusercontent.com/base/own/dev/idx.tsv'
    export T_INDEX_URL
    {
        printf 'repos = [\n  "github:acme/recipes",\n]\n'
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka __dc-resolve > "$T/out" || return 1
    _route=$(find "$T/cache/dc/repos" -name '*.url' -print | head -n 1)
    grep -q 'master/packages.tsv' "$_route"
    unset T_INDEX_URL
}

test_resolve_update_and_offline() {
    T=$(t_sandbox)
    mkdir -p "$T/repo"
    t_index "$T/repo/v1.tsv" \
        "$(printf 'foo\t1.0\thttps://x/foo1.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    t_index "$T/repo/v2.tsv" \
        "$(printf 'foo\t2.0\thttps://x/foo2.tgz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_B")"
    t_url 'https://raw.githubusercontent.com/acme/recipes/main/packages.tsv' \
        "$T/repo/v1.tsv"
    {
        printf 'repos = [\n  "https://github.com/acme/recipes",\n]\n'
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" || return 1
    [ "$(cut -f2 "$T/out")" = 1.0 ] || return 1

    # Sin --update se usa el cache fresco aunque cambie la red.
    : > "$T/fakehttp/map"
    t_url 'https://raw.githubusercontent.com/acme/recipes/main/packages.tsv' \
        "$T/repo/v2.tsv"
    t_belka __dc-resolve > "$T/out2" || return 1
    [ "$(cut -f2 "$T/out2")" = 1.0 ] || return 1

    # Con --update se refresca y se ve la version nueva.
    t_belka __dc-resolve --update > "$T/out3" || return 1
    [ "$(cut -f2 "$T/out3")" = 2.0 ] || return 1

    # Offline usa el cache aunque la red no este disponible.
    : > "$T/fakehttp/map"
    t_belka __dc-resolve --offline > "$T/out4" || return 1
    [ "$(cut -f2 "$T/out4")" = 2.0 ] || return 1

    T=$(t_sandbox)
    {
        printf 'repos = [\n  "https://github.com/acme/recipes",\n]\n'
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    if t_belka __dc-resolve --offline > /dev/null 2> "$T/err"; then
        printf 'offline sin cache deberia fallar\n' >&2
        return 1
    fi
    grep -q 'offline' "$T/err"
}

# --------------------------------------------------------------------------
# 3) Store y generaciones
# --------------------------------------------------------------------------

test_gen_commit_layout() {
    T=$(t_sandbox)
    target=$T/prefix/store/foo/1.0/tree/bin/foo
    mkdir -p "$(dirname "$target")" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$target"
    chmod +x "$target"
    stage=$(t_gen begin) || return 1
    case $stage in
        "$T/prefix/generations"/.stage.*) ;;
        *)
            printf 'staging fuera de generations: %s\n' "$stage" >&2
            return 1
            ;;
    esac
    [ -d "$stage/bin" ] && [ -d "$stage/applications" ] && [ -d "$stage/meta" ] ||
        return 1
    t_gen add-meta "$stage" zeta 2.0 "$SHA_B" "https://x/z" || return 1
    t_gen add-link "$stage" foo "$target" || return 1
    t_gen add-meta "$stage" foo 1.0 "$SHA_A" "https://x/f" || return 1
    n=$(t_gen commit "$stage") || return 1
    [ "$n" = 1 ] || return 1
    [ "$(cat "$T/prefix/generations/1/meta/generation")" = 1 ] || return 1
    [ -s "$T/prefix/generations/1/meta/created" ] || return 1
    [ "$(readlink "$T/prefix/generations/1/bin/foo")" = \
        '../../../store/foo/1.0/tree/bin/foo' ] || return 1
    [ "$(sed -n '1p' "$T/prefix/generations/1/meta/packages.tsv" | cut -f1)" = foo ] ||
        return 1
    [ "$(sed -n '2p' "$T/prefix/generations/1/meta/packages.tsv" | cut -f1)" = zeta ] ||
        return 1
    [ -z "$(find "$T/prefix/generations" -maxdepth 1 -name '.stage.*' -print)" ]
}

test_gen_activate_wrappers() {
    T=$(t_sandbox)
    n=$(t_make_gen foo) || return 1
    t_gen activate "$n" || return 1
    [ "$(t_gen current)" = "$n" ] || return 1
    [ "$(readlink "$T/prefix/current")" = "generations/$n" ] || return 1
    [ -L "$T/prefix/bin/foo" ] || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ] || return 1
    "$T/prefix/bin/foo" || return 1

    n2=$(t_make_gen bar) || return 1
    t_gen activate "$n2" || return 1
    [ "$(t_gen current)" = "$n2" ] || return 1
    [ -L "$T/prefix/bin/bar" ] || return 1
    [ ! -e "$T/prefix/bin/foo" ] && [ ! -L "$T/prefix/bin/foo" ] || return 1
    [ "$(readlink "$T/prefix/bin/bar")" = ../current/bin/bar ]
}

test_gen_foreign_command() {
    T=$(t_sandbox)
    mkdir -p "$T/prefix/bin" || return 1
    printf '#!/bin/sh\nexit 7\n' > "$T/prefix/bin/foo"
    chmod +x "$T/prefix/bin/foo"
    n=$(t_make_gen foo) || return 1
    t_gen activate "$n" 2> "$T/err" || return 1
    grep -q 'se conserva' "$T/err" || return 1
    [ ! -L "$T/prefix/bin/foo" ] || return 1
    [ "$(cat "$T/prefix/bin/foo")" = '#!/bin/sh
exit 7' ] || return 1

    t_gen activate "$n" replace || return 1
    [ -L "$T/prefix/bin/foo" ] || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ]
}

test_gen_replace_rollback() {
    T=$(t_sandbox)
    mkdir -p "$T/prefix/bin/zzz" || return 1
    printf '#!/bin/sh\nexit 7\n' > "$T/prefix/bin/foo"
    chmod +x "$T/prefix/bin/foo"

    target_foo=$T/prefix/store/foo/1.0/tree/bin/foo
    target_zzz=$T/prefix/store/zzz/1.0/tree/bin/zzz
    mkdir -p "$(dirname "$target_foo")" "$(dirname "$target_zzz")"
    printf 'x\n' > "$target_foo"
    printf 'x\n' > "$target_zzz"
    stage=$(t_gen begin) || return 1
    t_gen add-link "$stage" foo "$target_foo" || return 1
    t_gen add-link "$stage" zzz "$target_zzz" || return 1
    n=$(t_gen commit "$stage") || return 1

    if t_gen activate "$n" replace > /dev/null 2>&1; then
        printf 'activar con un directorio ajeno deberia fallar\n' >&2
        return 1
    fi
    [ ! -L "$T/prefix/bin/foo" ] || return 1
    [ "$(cat "$T/prefix/bin/foo")" = '#!/bin/sh
exit 7' ] || return 1
    [ -d "$T/prefix/bin/zzz" ] || return 1
    [ ! -e "$T/prefix/current" ] && [ ! -L "$T/prefix/current" ] || return 1
    [ -z "$(find "$T/tmp" -maxdepth 1 -name 'gen-activate.*' -print)" ]
}

test_gen_activate_failure_restores() {
    T=$(t_sandbox)
    n1=$(t_make_gen foo) || return 1
    t_gen activate "$n1" || return 1
    [ "$(t_gen current)" = "$n1" ] || return 1
    [ -L "$T/prefix/bin/foo" ] || return 1

    # Un directorio ajeno llamado zzz impide crear ese wrapper.
    mkdir -p "$T/prefix/bin/zzz" || return 1
    target_foo=$T/prefix/store/foo/1.0/tree/bin/foo
    target_zzz=$T/prefix/store/zzz/1.0/tree/bin/zzz
    mkdir -p "$(dirname "$target_zzz")" || return 1
    printf 'x\n' > "$target_zzz"
    stage=$(t_gen begin) || return 1
    t_gen add-link "$stage" foo "$target_foo" || return 1
    t_gen add-link "$stage" zzz "$target_zzz" || return 1
    n2=$(t_gen commit "$stage") || return 1
    [ "$n2" != "$n1" ] || return 1

    if t_gen activate "$n2" replace > /dev/null 2>&1; then
        printf 'la activacion con un directorio ajeno deberia fallar\n' >&2
        return 1
    fi

    # current y los wrappers quedan como estaban antes del intento.
    [ "$(t_gen current)" = "$n1" ] || return 1
    [ "$(readlink "$T/prefix/current")" = "generations/$n1" ] || return 1
    [ -L "$T/prefix/bin/foo" ] || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ] || return 1
    [ -d "$T/prefix/bin/zzz" ] || return 1
    [ -z "$(find "$T/tmp" -maxdepth 1 -name 'gen-activate.*' -print)" ]
}

test_gen_prune() {
    T=$(t_sandbox)
    t_make_gen uno > /dev/null || return 1
    t_make_gen dos > /dev/null || return 1
    t_make_gen tres > /dev/null || return 1
    t_gen activate 3 || return 1
    t_gen prune 1 || return 1
    [ "$(t_gen list)" = 3 ] || return 1

    t_make_gen cuatro > /dev/null || return 1
    t_make_gen cinco > /dev/null || return 1
    t_make_gen seis > /dev/null || return 1
    t_gen activate 4 || return 1
    t_gen prune 1 || return 1
    [ -d "$T/prefix/generations/4" ] || return 1
    [ -d "$T/prefix/generations/6" ] || return 1
    [ ! -d "$T/prefix/generations/5" ] || return 1
    [ "$(t_gen current)" = 4 ]
}

test_gen_previous() {
    T=$(t_sandbox)
    t_make_gen uno > /dev/null || return 1
    t_make_gen dos > /dev/null || return 1
    t_make_gen tres > /dev/null || return 1
    t_gen activate 3 || return 1
    [ "$(t_gen previous)" = 2 ] || return 1
    t_gen activate 2 || return 1
    [ "$(t_gen previous)" = 1 ] || return 1
    t_gen activate 1 || return 1
    if t_gen previous > /dev/null 2>&1; then
        printf 'no deberia haber generacion anterior a la 1\n' >&2
        return 1
    fi
}

test_gen_errors() {
    T=$(t_sandbox)
    if t_gen current > /dev/null 2>&1; then
        printf 'no deberia haber current al inicio\n' >&2
        return 1
    fi
    if t_gen activate 99 > /dev/null 2>&1; then
        printf 'activar una generacion inexistente deberia fallar\n' >&2
        return 1
    fi
    if t_gen prune 0 > /dev/null 2>&1; then
        printf 'prune con keep 0 deberia fallar\n' >&2
        return 1
    fi

    target=$T/prefix/store/dup/1.0/tree/bin/dup
    mkdir -p "$(dirname "$target")"
    printf 'x\n' > "$target"
    stage=$(t_gen begin) || return 1
    t_gen add-link "$stage" dup "$target" || return 1
    t_gen add-meta "$stage" dup 1.0 "$SHA_A" https://x/d || return 1
    t_gen add-meta "$stage" dup 1.0 "$SHA_A" https://x/d || return 1
    if t_gen commit "$stage" > /dev/null 2>&1; then
        printf 'commit con paquetes duplicados deberia fallar\n' >&2
        return 1
    fi
    [ -d "$stage" ]
}

test_gen_origin() {
    T=$(t_sandbox)
    t_gen origin-write foo github github:acme/foo 1.0 "$SHA_A" https://x/f ||
        return 1
    [ -f "$T/state/foo/.origin" ] || return 1
    [ ! -e "$T/prefix/store/foo/.origin" ] || return 1
    t_gen origin-read foo > "$T/origin" || return 1
    t_line "$T/origin" "$(printf 'kind\tgithub')" || return 1
    t_line "$T/origin" "$(printf 'version\t1.0')" || return 1
    t_line "$T/origin" "$(printf 'sha256\t%s' "$SHA_A")" || return 1
    if t_gen origin-read bar > /dev/null 2>&1; then
        printf 'leer un origen inexistente deberia fallar\n' >&2
        return 1
    fi
}

# --------------------------------------------------------------------------
# 5) Rebuild y store
# --------------------------------------------------------------------------

test_rebuild_tar() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo-1.0.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo-1.0.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo-1.0.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo-1.0.tar.gz' "$T/dist/foo-1.0.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka __dc-rebuild > "$T/out" || return 1
    [ "$(cat "$T/out")" = 1 ] || return 1
    [ -x "$T/prefix/store/foo/1.0/tree/bin/foo" ] || return 1
    [ -L "$T/prefix/generations/1/bin/foo" ] || return 1
    [ "$(readlink "$T/prefix/generations/1/bin/foo")" = \
        '../../../store/foo/1.0/tree/bin/foo' ] || return 1
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'foo\t1.0\t%s\thttps://dl.test/foo-1.0.tar.gz' "$_sha")" || return 1
    t_line "$T/state/foo/.origin" "$(printf 'exec\tfoo')" || return 1
    t_line "$T/state/foo/.origin" "$(printf 'type\ttar')" || return 1
    if [ -e "$T/prefix/current" ]; then
        printf 'rebuild no deberia activar la generacion\n' >&2
        return 1
    fi
}

test_rebuild_appimage_local() {
    T=$(t_sandbox)
    printf '#!/bin/sh\nexit 0\n' > "$T/app.AppImage"
    _sha=$(t_sha "$T/app.AppImage")
    _ver=local-$(printf '%s' "$_sha" | cut -c1-12)
    {
        printf 'packages = [\n  "app",\n  "mine",\n]\n'
        printf '[local]\napp = "%s/app.AppImage"\nmine = "%s/app.AppImage"\n' \
            "$T" "$T"
    } | t_toml || return 1

    t_belka __dc-rebuild > "$T/out" || return 1
    [ -x "$T/prefix/store/app/$_ver/tree/app.AppImage" ] || return 1
    [ -L "$T/prefix/generations/1/bin/app" ] || return 1
    [ "$(readlink "$T/prefix/generations/1/bin/app")" = \
        "../../../store/app/$_ver/tree/app.AppImage" ] || return 1
    [ -L "$T/prefix/generations/1/bin/mine" ] || return 1
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'app\t%s\t%s\tfile://%s/app.AppImage' "$_ver" "$_sha" "$T")"
}

test_rebuild_dry_run() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka __dc-rebuild --dry-run > "$T/out" 2> "$T/err" || return 1
    if [ -e "$T/xdg/belka/belka.lock" ]; then
        printf 'dry-run no deberia escribir el lock\n' >&2
        return 1
    fi
    if [ -e "$T/prefix/store" ] || [ -e "$T/prefix/generations" ]; then
        printf 'dry-run no deberia crear store ni generaciones\n' >&2
        return 1
    fi
    grep -q 'dry-run' "$T/out"
}

test_rebuild_update() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo1.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo2.tar.gz" || return 1
    _s1=$(t_sha "$T/dist/foo1.tar.gz")
    _s2=$(t_sha "$T/dist/foo2.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s1")"
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka __dc-rebuild > /dev/null || return 1
    grep -q "^foo$(printf '\t')1.0" "$T/xdg/belka/belka.lock" || return 1

    # Aparece la 2.0; sin --update se conserva la version del lock.
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s2")" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s1")"
    t_url 'https://dl.test/foo2.tar.gz' "$T/dist/foo2.tar.gz"
    t_belka __dc-rebuild > /dev/null || return 1
    grep -q "^foo$(printf '\t')1.0" "$T/xdg/belka/belka.lock" || return 1

    # Con --update se re-resuelve y se instala la 2.0.
    t_belka __dc-rebuild --update > /dev/null || return 1
    grep -q "^foo$(printf '\t')2.0" "$T/xdg/belka/belka.lock" || return 1
    [ -x "$T/prefix/store/foo/2.0/tree/bin/foo" ]
}

test_rebuild_prune_undeclared() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar",\n]\n'
    } | t_toml || return 1
    t_belka __dc-rebuild > /dev/null || return 1
    grep -q "^bar$(printf '\t')" "$T/xdg/belka/belka.lock" || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka __dc-rebuild > /dev/null || return 1
    if grep -q "^bar$(printf '\t')" "$T/xdg/belka/belka.lock"; then
        printf 'el rebuild deberia podar bar del lock\n' >&2
        return 1
    fi
    [ "$(cut -f1 "$T/prefix/generations/2/meta/packages.tsv")" = foo ]
}

test_rebuild_hash_mismatch() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    if t_belka __dc-rebuild > /dev/null 2> "$T/err"; then
        printf 'un sha256 que no coincide deberia fallar\n' >&2
        return 1
    fi
    grep -q 'sha256 no coincide' "$T/err" || return 1
    if [ -e "$T/prefix/store/foo/1.0/tree" ]; then
        printf 'no se deberia crear el tree si falla el sha256\n' >&2
        return 1
    fi
    if [ -e "$T/xdg/belka/belka.lock" ]; then
        printf 'no se deberia fijar el lock si falla la descarga\n' >&2
        return 1
    fi
}

test_rebuild_external() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" tool-2.0 tool "$T/dist/tool.tar.gz" || return 1
    t_tar_pkg "$T/build" hello-3.1 hx "$T/dist/hello-x86.tar.gz" || return 1
    t_tar_pkg "$T/build" hello-3.1-arm hx "$T/dist/hello-arm.tar.gz" || return 1
    cat > "$T/repo/release.json" <<'EOF'
{
  "tag_name": "v3.1",
  "assets": [
    { "name": "hello-3.1-linux-aarch64.tar.gz", "browser_download_url": "https://dl.test/hello-arm.tar.gz" },
    { "name": "hello-3.1-linux-x86_64.tar.gz", "browser_download_url": "https://dl.test/hello-x86.tar.gz" }
  ]
}
EOF
    t_url 'https://api.github.com/repos/acme/hello/releases/latest' "$T/repo/release.json"
    t_url 'https://dl.test/hello-arm.tar.gz' "$T/dist/hello-arm.tar.gz"
    t_url 'https://dl.test/hello-x86.tar.gz' "$T/dist/hello-x86.tar.gz"
    t_url 'https://dl.test/tool.tar.gz' "$T/dist/tool.tar.gz"
    {
        printf '[external.direct]\nsource = "https://dl.test/tool.tar.gz"\nbin = ["tool"]\n'
        printf '[external.hello]\nsource = "github:acme/hello"\nbin = ["hx"]\n'
    } | t_toml || return 1

    t_belka __dc-rebuild > /dev/null || return 1
    _st=$(t_sha "$T/dist/tool.tar.gz")
    _sh=$(t_sha "$T/dist/hello-x86.tar.gz")
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'direct\tdirect\t%s\thttps://dl.test/tool.tar.gz' "$_st")" || return 1
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'hello\tv3.1\t%s\thttps://dl.test/hello-x86.tar.gz' "$_sh")" || return 1
    [ -x "$T/prefix/store/direct/direct/tree/bin/tool" ] || return 1
    [ -x "$T/prefix/store/hello/v3.1/tree/bin/hx" ] || return 1
    [ -L "$T/prefix/generations/1/bin/tool" ] || return 1
    [ -L "$T/prefix/generations/1/bin/hx" ]
}

# Un external con "@" en la version (tags tipo pkgforge) debe resolver y
# guardarse en el store sin rechazar la version.
test_rebuild_external_at_version() {
    T=$(t_sandbox)
    mkdir -p "$T/dist" "$T/build"
    t_tar_pkg "$T/build" obs-1.15.1 obs "$T/dist/obs.tar.gz" || return 1
    t_url 'https://dl.test/obs.tar.gz' "$T/dist/obs.tar.gz"
    {
        printf '[external.obs]\n'
        printf 'source = "https://dl.test/obs.tar.gz"\n'
        printf 'version = "1.15.1@2026-12-02_1796196361"\n'
        printf 'bin = ["obs"]\n'
    } | t_toml || return 1

    t_belka __dc-rebuild > /dev/null || return 1
    _os=$(t_sha "$T/dist/obs.tar.gz")
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'obs\t1.15.1@2026-12-02_1796196361\t%s\thttps://dl.test/obs.tar.gz' "$_os")" || return 1
    [ -d "$T/prefix/store/obs/1.15.1@2026-12-02_1796196361/tree" ] || return 1
    [ -L "$T/prefix/generations/1/bin/obs" ]
}

# Un blob ya presente en el cache imperativo historico
# ($BELKA_CACHE_DIR/<sha>-<archivo>) se reutiliza en vez de re-descargarlo.
test_blob_reuses_legacy_cache() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/build"
    t_tar_pkg "$T/build" tool-1.0 tool "$T/cache/pkg.tar.gz" || return 1
    _sha=$(t_sha "$T/cache/pkg.tar.gz")
    mv "$T/cache/pkg.tar.gz" "$T/cache/$_sha-pkg.tar.gz" || return 1
    t_index "$T/repo/packages.tsv" \
        "$(printf 'tool\t1.0\thttps://dl.test/pkg.tar.gz\t%s' "$_sha")" || return 1
    printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\npackages = [\n  "tool",\n]\n' \
        "$T" | t_toml || return 1

    # Sin t_url: si intenta descargar, falla.
    t_belka __dc-rebuild > /dev/null || return 1
    [ -x "$T/prefix/store/tool/1.0/tree/bin/tool" ]
}

test_rebuild_external_update() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" hello-1.0 hx "$T/dist/h1.tar.gz" || return 1
    t_tar_pkg "$T/build" hello-2.0 hx "$T/dist/h2.tar.gz" || return 1
    cat > "$T/repo/r1.json" <<'EOF'
{
  "tag_name": "v1.0",
  "assets": [
    { "name": "hello-linux-x86_64.tar.gz", "browser_download_url": "https://dl.test/h1.tar.gz" }
  ]
}
EOF
    cat > "$T/repo/r2.json" <<'EOF'
{
  "tag_name": "v2.0",
  "assets": [
    { "name": "hello-linux-x86_64.tar.gz", "browser_download_url": "https://dl.test/h2.tar.gz" }
  ]
}
EOF
    t_url 'https://api.github.com/repos/acme/hello/releases/latest' "$T/repo/r1.json"
    t_url 'https://dl.test/h2.tar.gz' "$T/dist/h2.tar.gz"
    t_url 'https://dl.test/h1.tar.gz' "$T/dist/h1.tar.gz"
    printf '[external.hello]\nsource = "github:acme/hello"\nbin = ["hx"]\n' | t_toml || return 1
    t_belka __dc-rebuild > /dev/null || return 1
    grep -q "^hello$(printf '\t')v1.0" "$T/xdg/belka/belka.lock" || return 1

    # Nuevo release, pero sin --update no se toca lo que ya esta en el lock.
    : > "$T/fakehttp/map"
    t_url 'https://api.github.com/repos/acme/hello/releases/latest' "$T/repo/r2.json"
    t_url 'https://dl.test/h2.tar.gz' "$T/dist/h2.tar.gz"
    t_belka __dc-rebuild > /dev/null || return 1
    grep -q "^hello$(printf '\t')v1.0" "$T/xdg/belka/belka.lock" || return 1

    t_belka __dc-rebuild --update > /dev/null || return 1
    grep -q "^hello$(printf '\t')v2.0" "$T/xdg/belka/belka.lock" || return 1
    [ -x "$T/prefix/store/hello/v2.0/tree/bin/hx" ]
}

test_asset_pick_real_release() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" ripgrep-16.0.0-x86_64-unknown-linux-gnu rg \
        "$T/dist/rg-linux.tar.gz" || return 1
    t_url 'https://api.github.com/repos/BurntSushi/ripgrep/releases/latest' \
        "$ROOT/tests/fixtures/ripgrep-16.0.0.json"
    t_url 'https://github.com/BurntSushi/ripgrep/releases/download/16.0.0/ripgrep-16.0.0-x86_64-unknown-linux-gnu.tar.gz' \
        "$T/dist/rg-linux.tar.gz"
    {
        printf '[external.ripgrep]\n'
        printf 'source = "github:BurntSushi/ripgrep"\n'
        printf 'bin = ["rg"]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'ripgrep-16.0.0-x86_64-unknown-linux-gnu.tar.gz' "$T/out" || return 1
    if grep -q 'apple-darwin\|pc-windows\|unknown-linux-musl\|\.sha256' "$T/out"; then
        printf 'se eligio un asset de otro sistema operativo o no instalable\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_asset_pick_real_tiebreaks() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" nvim-linux-x86_64 nvim \
        "$T/dist/nvim.tar.gz" || return 1
    t_tar_pkg "$T/build" obsidian-1.15.1 obsidian \
        "$T/dist/obsidian.tar.gz" || return 1

    t_url 'https://api.github.com/repos/neovim/neovim/releases/latest' \
        "$ROOT/tests/fixtures/neovim-v0.12.7.json"
    t_url 'https://github.com/neovim/neovim/releases/download/v0.12.7/nvim-linux-x86_64.tar.gz' \
        "$T/dist/nvim.tar.gz"
    {
        printf '[external.nvim]\n'
        printf 'source = "github:neovim/neovim"\n'
        printf 'bin = ["nvim"]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'nvim-linux-x86_64.tar.gz' "$T/out" || return 1
    if grep -q 'nvim-linux-x86_64.appimage' "$T/out"; then
        printf 'neovim: se prefirio AppImage sobre tarball\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1

    : > "$T/fakehttp/map"
    t_url 'https://api.github.com/repos/obsidianmd/obsidian-releases/releases/latest' \
        "$ROOT/tests/fixtures/obsidian-v1.15.1.json"
    t_url 'https://github.com/obsidianmd/obsidian-releases/releases/download/v1.15.1/obsidian-1.15.1.tar.gz' \
        "$T/dist/obsidian.tar.gz"
    {
        printf '[external.obsidian]\n'
        printf 'source = "github:obsidianmd/obsidian-releases"\n'
        printf 'bin = ["obsidian"]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'obsidian-1.15.1.tar.gz' "$T/out" || return 1
    if grep -q 'AppImage' "$T/out"; then
        printf 'obsidian: se prefirio AppImage sobre tarball\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_asset_pick_musl_prefers_musl() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    cat > "$T/fakebin/ldd" <<'EOF'
#!/bin/sh
printf '%s\n' 'musl libc (x86_64)'
EOF
    chmod +x "$T/fakebin/ldd"
    t_tar_pkg "$T/build" ripgrep-16.0.0-x86_64-unknown-linux-musl rg \
        "$T/dist/rg-musl.tar.gz" || return 1
    t_url 'https://api.github.com/repos/BurntSushi/ripgrep/releases/latest' \
        "$ROOT/tests/fixtures/ripgrep-16.0.0.json"
    t_url 'https://github.com/BurntSushi/ripgrep/releases/download/16.0.0/ripgrep-16.0.0-x86_64-unknown-linux-musl.tar.gz' \
        "$T/dist/rg-musl.tar.gz"
    {
        printf '[external.ripgrep]\n'
        printf 'source = "github:BurntSushi/ripgrep"\n'
        printf 'bin = ["rg"]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'ripgrep-16.0.0-x86_64-unknown-linux-musl.tar.gz' "$T/out" || return 1
    if grep -q 'unknown-linux-gnu' "$T/out"; then
        printf 'en musl se prefirio el asset gnu\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_asset_pick_compression_tiebreak() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" tool-1.0-x86_64-linux tool \
        "$T/dist/tool.tar.xz" || return 1
    cat > "$T/repo/release.json" <<'EOF'
{
  "tag_name": "v1.0",
  "assets": [
    { "name": "tool-1.0-x86_64-linux.tar.gz", "browser_download_url": "https://dl.test/tool.tar.gz" },
    { "name": "tool-1.0-x86_64-linux.tar.xz", "browser_download_url": "https://dl.test/tool.tar.xz" }
  ]
}
EOF
    t_url 'https://api.github.com/repos/acme/tool/releases/latest' \
        "$T/repo/release.json"
    t_url 'https://dl.test/tool.tar.xz' "$T/dist/tool.tar.xz"
    {
        printf '[external.tool]\n'
        printf 'source = "github:acme/tool"\n'
        printf 'bin = ["tool"]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'tool-1.0-x86_64-linux.tar.xz' "$T/out" || return 1
    if grep -q 'tool-1.0-x86_64-linux.tar.gz' "$T/out"; then
        printf 'se prefirio tar.gz sobre tar.xz\n' >&2
        return 1
    fi

    # Con mas de un tarball sin gz, el empate sigue y hay que abortar.
    : > "$T/fakehttp/map"
    cat > "$T/repo/release.json" <<'EOF'
{
  "tag_name": "v1.1",
  "assets": [
    { "name": "tool-1.1-x86_64-linux.tar.gz", "browser_download_url": "https://dl.test/tool11.tar.gz" },
    { "name": "tool-1.1-x86_64-linux.tar.xz", "browser_download_url": "https://dl.test/tool11.tar.xz" },
    { "name": "tool-1.1-x86_64-linux.tar.zst", "browser_download_url": "https://dl.test/tool11.tar.zst" }
  ]
}
EOF
    t_url 'https://api.github.com/repos/acme/tool/releases/latest' \
        "$T/repo/release.json"

    if t_belka __dc-resolve > "$T/out" 2> "$T/err"; then
        printf 'se eligio un asset con dos tarballs sin gz empatados\n' >&2
        return 1
    fi
    grep -q 'varios archivos candidatos' "$T/err" || return 1
    grep -q 'tool-1.1-x86_64-linux.tar.xz' "$T/err" || return 1
    grep -q 'tool-1.1-x86_64-linux.tar.zst' "$T/err" || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_asset_pick_tie_still_aborts() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    cat > "$T/repo/release.json" <<'EOF'
{
  "tag_name": "v1.0",
  "assets": [
    { "name": "tool-1.0-x86_64-linux-a.tar.gz", "browser_download_url": "https://dl.test/a.tar.gz" },
    { "name": "tool-1.0-x86_64-linux-b.tar.gz", "browser_download_url": "https://dl.test/b.tar.gz" }
  ]
}
EOF
    t_url 'https://api.github.com/repos/acme/tool/releases/latest' \
        "$T/repo/release.json"
    {
        printf '[external.tool]\n'
        printf 'source = "github:acme/tool"\n'
        printf 'bin = ["tool"]\n'
    } | t_toml || return 1

    if t_belka __dc-resolve > "$T/out" 2> "$T/err"; then
        printf 'se esperaba un empate entre dos tarballs del mismo formato\n' >&2
        return 1
    fi
    grep -q 'varios archivos candidatos' "$T/err" || return 1
    grep -qF 'asset = "tool-1.0-x86_64-linux-a.tar.gz"' "$T/err" || return 1
    grep -qF 'asset = "tool-1.0-x86_64-linux-b.tar.gz"' "$T/err" || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1

    # La linea sugerida sirve tal cual para salir del empate.
    t_tar_pkg "$T/build" tool-a tool "$T/dist/a.tar.gz" || return 1
    t_url 'https://dl.test/a.tar.gz' "$T/dist/a.tar.gz"
    {
        printf '[external.tool]\n'
        printf 'source = "github:acme/tool"\n'
        printf 'asset = "tool-1.0-x86_64-linux-a.tar.gz"\n'
        printf 'bin = ["tool"]\n'
    } | t_toml || return 1
    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'tool-1.0-x86_64-linux-a.tar.gz' "$T/out" || return 1
    if grep -q 'tool-1.0-x86_64-linux-b.tar.gz' "$T/out"; then
        printf 'el asset explicito no se respeto\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_asset_pick_ignores_uninstallable() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" tool-1.0-x86_64-linux tool \
        "$T/dist/tool.tar.gz" || return 1
    cat > "$T/repo/release.json" <<'EOF'
{
  "tag_name": "v1.0",
  "assets": [
    { "name": "tool-1.0-x86_64-linux.rpm", "browser_download_url": "https://dl.test/tool.rpm" },
    { "name": "tool-1.0-x86_64-linux.deb", "browser_download_url": "https://dl.test/tool.deb" },
    { "name": "tool-1.0-x86_64-linux.zip", "browser_download_url": "https://dl.test/tool.zip" },
    { "name": "tool-1.0-x86_64-linux.msi", "browser_download_url": "https://dl.test/tool.msi" },
    { "name": "tool-1.0-x86_64-linux.tar.gz.sha256", "browser_download_url": "https://dl.test/tool.sha256" },
    { "name": "tool-1.0-x86_64-linux.tar.gz.asc", "browser_download_url": "https://dl.test/tool.asc" },
    { "name": "tool-1.0-x86_64-linux.tar.gz.sig", "browser_download_url": "https://dl.test/tool.sig" },
    { "name": "tool-1.0-x86_64-linux.tar.gz.zsync", "browser_download_url": "https://dl.test/tool.zsync" },
    { "name": "tool-1.0-x86_64-linux.tar.gz", "browser_download_url": "https://dl.test/tool.tar.gz" }
  ]
}
EOF
    t_url 'https://api.github.com/repos/acme/tool/releases/latest' \
        "$T/repo/release.json"
    t_url 'https://dl.test/tool.tar.gz' "$T/dist/tool.tar.gz"
    {
        printf '[external.tool]\n'
        printf 'source = "github:acme/tool"\n'
        printf 'bin = ["tool"]\n'
    } | t_toml || return 1

    t_belka __dc-resolve > "$T/out" 2> "$T/err" || return 1
    grep -q 'tool-1.0-x86_64-linux.tar.gz' "$T/out" || return 1
    if grep -qE '\.rpm|\.deb|\.zip|\.msi|\.sha256|\.asc|\.sig|\.zsync' "$T/out"; then
        printf 'se eligio un asset no instalable\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

# --------------------------------------------------------------------------
# 6) diff, switch y rollback
# --------------------------------------------------------------------------

test_diff_no_changes() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    _lock=$(t_sha "$T/xdg/belka/belka.lock")
    _gens=$(t_belka __dc-gen list) || return 1
    t_belka diff > "$T/out" || return 1
    t_line "$T/out" ' * Total: [K] 1' || return 1
    [ "$(t_sha "$T/xdg/belka/belka.lock")" = "$_lock" ] || return 1
    [ "$(t_belka __dc-gen list)" = "$_gens" ] || return 1
    [ "$(readlink "$T/prefix/current")" = generations/1 ]
}

test_diff_changes() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo1.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo2.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _s1=$(t_sha "$T/dist/foo1.tar.gz")
    _s2=$(t_sha "$T/dist/foo2.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s1")" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s2")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo@1.0",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    _lock=$(t_sha "$T/xdg/belka/belka.lock")
    _gens=$(t_belka __dc-gen list) || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo@2.0",\n  "bar",\n]\n'
    } | t_toml || return 1
    t_belka diff > "$T/out" || return 1
    grep -Eq '^\[U\] foo +2\.0 +1\.0 -> 2\.0$' "$T/out" || return 1
    grep -Eq '^\[N\] bar +1\.0$' "$T/out" || return 1
    [ "$(t_sha "$T/xdg/belka/belka.lock")" = "$_lock" ] || return 1
    [ "$(t_belka __dc-gen list)" = "$_gens" ] || return 1
    if [ -e "$T/prefix/store/bar" ]; then
        printf 'diff no deberia descargar paquetes\n' >&2
        return 1
    fi
}

test_diff_prune() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka diff > "$T/out" || return 1
    grep -Eq '^\[K\] bar +1\.0 +no declarado, se conserva$' "$T/out" || return 1
    grep -Eq '^\[R\] bar +lock$' "$T/out" || return 1
    grep -q "^bar$(printf '\t')" "$T/xdg/belka/belka.lock" || return 1

    t_belka diff --prune > "$T/out" || return 1
    grep -Eq '^\[R\] bar +1\.0$' "$T/out" || return 1
    if grep -q 'no declarado, se conserva' "$T/out"; then
        printf 'con --prune no deberia conservarse bar\n' >&2
        return 1
    fi
    grep -q "^bar$(printf '\t')" "$T/xdg/belka/belka.lock" || return 1
}

test_switch_desktop() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build/foo-1.0/bin" \
        "$T/build/foo-1.0/share/applications" \
        "$T/build/foo-1.0/share/icons/hicolor/512x512/apps"
    printf '#!/bin/sh\nexit 0\n' > "$T/build/foo-1.0/bin/foo" || return 1
    chmod +x "$T/build/foo-1.0/bin/foo" || return 1
    printf '[Desktop Entry]\nType=Application\nName=Foo App\nExec=foo\nIcon=foo\n' \
        > "$T/build/foo-1.0/share/applications/foo.desktop" || return 1
    printf '\211PNG\r\n\032\n' \
        > "$T/build/foo-1.0/share/icons/hicolor/512x512/apps/foo.png" || return 1
    tar -czf "$T/dist/foo.tar.gz" -C "$T/build" foo-1.0 || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    _desk=$T/prefix/generations/1/applications/belka-foo.desktop
    [ -f "$_desk" ] || return 1
    t_line "$_desk" "Exec=$T/prefix/bin/foo" || return 1
    t_line "$_desk" "Icon=$T/prefix/current/applications/icons/foo.png" || return 1
    [ -f "$T/prefix/generations/1/applications/icons/foo.png" ] || return 1
    [ -L "$T/xdgdata/applications/belka-foo.desktop" ] || return 1
    [ "$(readlink "$T/xdgdata/applications/belka-foo.desktop")" = "$_desk" ] || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ]
}

test_switch_keeps_previous_desktop() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build/foo-1.0/bin" \
        "$T/build/foo-1.0/share/applications" \
        "$T/build/foo-1.0/share/icons/hicolor/512x512/apps"
    printf '#!/bin/sh\nexit 0\n' > "$T/build/foo-1.0/bin/foo" || return 1
    chmod +x "$T/build/foo-1.0/bin/foo" || return 1
    printf '[Desktop Entry]\nType=Application\nName=Foo App\nExec=foo\nIcon=foo\n' \
        > "$T/build/foo-1.0/share/applications/foo.desktop" || return 1
    printf '\211PNG\r\n\032\n' \
        > "$T/build/foo-1.0/share/icons/hicolor/512x512/apps/foo.png" || return 1
    tar -czf "$T/dist/foo1.tar.gz" -C "$T/build" foo-1.0 || return 1
    _sha1=$(t_sha "$T/dist/foo1.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha1")"
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    _d1=$T/prefix/generations/1/applications/belka-foo.desktop
    [ -f "$_d1" ] || return 1
    [ -L "$T/xdgdata/applications/belka-foo.desktop" ] || return 1

    # La version nueva tiene el binario pero no trae .desktop ni icono.
    mkdir -p "$T/build/foo-2.0/bin"
    printf '#!/bin/sh\nexit 0\n' > "$T/build/foo-2.0/bin/foo" || return 1
    chmod +x "$T/build/foo-2.0/bin/foo" || return 1
    tar -czf "$T/dist/foo2.tar.gz" -C "$T/build" foo-2.0 || return 1
    _sha2=$(t_sha "$T/dist/foo2.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha2")"
    t_url 'https://dl.test/foo2.tar.gz' "$T/dist/foo2.tar.gz"

    t_belka update foo > "$T/upd" 2>&1 || return 1
    t_belka switch > "$T/out" 2> "$T/err" || return 1
    _cur=$(readlink "$T/prefix/current") || return 1
    _d2=$T/prefix/$_cur/applications/belka-foo.desktop
    [ -f "$_d2" ] || return 1
    [ -f "$T/prefix/$_cur/applications/icons/foo.png" ] || return 1
    t_line "$_d2" "Exec=$T/prefix/bin/foo" || return 1
    t_line "$_d2" "Icon=$T/prefix/current/applications/icons/foo.png" || return 1
    [ "$(readlink "$T/xdgdata/applications/belka-foo.desktop")" = "$_d2" ] || return 1
    grep -q 'se conserva el anterior' "$T/err" || return 1
}

test_switch_migration() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    rm -f "$T/prefix/bin/foo"
    mkdir -p "$T/prefix/pkg/foo/1.0/tree/bin"
    ln -s ../pkg/foo/1.0/tree/bin/foo "$T/prefix/bin/foo"
    t_belka switch > /dev/null 2>&1 < /dev/null || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ] || return 1
    [ "$(readlink "$T/prefix/current")" = generations/2 ]
}

test_switch_foreign_conflict() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    rm -f "$T/prefix/bin/foo"
    printf '#!/bin/sh\nexit 0\n' > "$T/prefix/bin/foo"
    chmod +x "$T/prefix/bin/foo"
    t_belka switch > /dev/null 2> "$T/err" < /dev/null || return 1
    grep -q 'no es de Belka; se conserva' "$T/err" || return 1
    [ ! -L "$T/prefix/bin/foo" ] || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
        printf '[switch]\non_conflict = "replace"\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2> "$T/err" < /dev/null || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ]
}

test_upgrade_refreshes_index() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo-1.0.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo-2.0.tar.gz" || return 1
    _s1=$(t_sha "$T/dist/foo-1.0.tar.gz")
    _s2=$(t_sha "$T/dist/foo-2.0.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo-1.0.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s1")"
    t_url 'https://dl.test/index.tsv' "$T/repo/packages.tsv"
    t_url 'https://dl.test/foo-1.0.tar.gz' "$T/dist/foo-1.0.tar.gz"
    t_url 'https://dl.test/foo-2.0.tar.gz' "$T/dist/foo-2.0.tar.gz"
    T_INDEX_URL='https://dl.test/index.tsv'
    export T_INDEX_URL
    t_belka install foo > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }

    # El indice pasa a 2.0 justo despues de instalar 1.0 (cache recien creado).
    # upgrade debe refrescarlo igual, sin esperar a que venza el TTL.
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo-2.0.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s2")"
    t_belka upgrade -n > "$T/out" 2>&1 || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL
    grep -q '\[U\] foo' "$T/out" || {
        printf 'upgrade deberia refrescar el indice y ver foo 2.0\n' >&2
        return 1
    }
}

test_switch_prune() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -L "$T/prefix/bin/bar" ] || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka switch --prune > /dev/null 2>&1 || return 1
    [ ! -e "$T/prefix/bin/bar" ] && [ ! -L "$T/prefix/bin/bar" ] || return 1
    [ ! -e "$T/state/bar" ] || {
        printf 'switch --prune deberia borrar el estado de bar\n' >&2
        return 1
    }
    [ "$(cut -f1 "$T/prefix/generations/2/meta/packages.tsv")" = foo ] || return 1
    if grep -q "^bar$(printf '\t')" "$T/xdg/belka/belka.lock"; then
        printf 'switch --prune deberia podar bar del lock\n' >&2
        return 1
    fi
    [ "$(readlink "$T/prefix/current")" = generations/2 ]
}

test_switch_prune_imported_uninstalls() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka install foo > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka install bar > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka import > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL
    # Quitar bar del toml y podar: debe desinstalarlo del todo.
    sed -i '/"bar",/d' "$T/xdg/belka/belka.toml" || return 1
    printf '\n[switch]\nprune = true\n' >> "$T/xdg/belka/belka.toml" || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ ! -e "$T/state/bar" ] || {
        printf 'switch --prune deberia borrar el estado del paquete importado\n' >&2
        return 1
    }
    [ ! -e "$T/prefix/pkg/tar/bar" ] || {
        printf 'switch --prune deberia borrar los archivos del paquete importado\n' >&2
        return 1
    }
    [ ! -e "$T/xdgdata/applications/belka-bar.desktop" ] || {
        printf 'switch --prune deberia borrar el .desktop del paquete importado\n' >&2
        return 1
    }
    [ -L "$T/prefix/bin/foo" ] || return 1
    [ -f "$T/state/foo/manifest" ] || return 1
}

test_install_remove_sync_toml() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    # install con toml: declara y aplica.
    t_belka install bar > /dev/null 2>&1 || return 1
    grep -q '  "bar",' "$T/xdg/belka/belka.toml" || {
        printf 'install deberia agregar bar a belka.toml\n' >&2
        return 1
    }
    [ -L "$T/prefix/bin/bar" ] || return 1
    [ -L "$T/prefix/bin/foo" ] || return 1

    # remove con toml: quita la declaracion, desinstala y conserva el resto.
    t_belka remove bar > /dev/null 2>&1 || return 1
    if grep -q '  "bar",' "$T/xdg/belka/belka.toml"; then
        printf 'remove deberia quitar bar de belka.toml\n' >&2
        return 1
    fi
    [ ! -e "$T/state/bar" ] || {
        printf 'remove deberia borrar el estado de bar\n' >&2
        return 1
    }
    [ ! -e "$T/prefix/bin/bar" ] && [ ! -L "$T/prefix/bin/bar" ] || return 1
    [ -L "$T/prefix/bin/foo" ] || return 1
    [ -e "$T/state/foo" ] || return 1
}

test_switch_generation_prune() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
        printf '[switch]\nkeep_generations = 2\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ "$(t_belka __dc-gen list)" = "$(printf '2\n3')" ] || return 1
    [ "$(readlink "$T/prefix/current")" = generations/3 ]
}

test_switch_dry_run() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    t_belka switch --dry-run > "$T/out" 2> /dev/null || return 1
    grep -Eq '^\[N\] foo +1\.0$' "$T/out" || return 1
    if [ -e "$T/xdg/belka/belka.lock" ]; then
        printf 'switch --dry-run no deberia escribir el lock\n' >&2
        return 1
    fi
    if [ -e "$T/prefix/store" ] || [ -e "$T/prefix/generations" ] ||
       [ -e "$T/prefix/current" ]; then
        printf 'switch --dry-run no deberia crear store ni generaciones\n' >&2
        return 1
    fi

    t_belka -n switch > "$T/out" 2> /dev/null || return 1
    grep -Eq '^\[N\] foo +1\.0$' "$T/out" || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1
}

test_rollback_generation() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo1.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo2.tar.gz" || return 1
    _s1=$(t_sha "$T/dist/foo1.tar.gz")
    _s2=$(t_sha "$T/dist/foo2.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s1")" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s2")"
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    t_url 'https://dl.test/foo2.tar.gz' "$T/dist/foo2.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo@1.0",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo@2.0",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ "$(readlink "$T/prefix/current")" = generations/2 ] || return 1
    _lock=$(t_sha "$T/xdg/belka/belka.lock")

    t_belka rollback > /dev/null 2> "$T/err" || return 1
    [ "$(readlink "$T/prefix/current")" = generations/1 ] || return 1
    grep -q 'belka.toml no cambió' "$T/err" || return 1
    [ "$(t_sha "$T/xdg/belka/belka.lock")" = "$_lock" ] || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ] || return 1
    grep -q "^foo$(printf '\t')2.0" "$T/xdg/belka/belka.lock"
}

# --------------------------------------------------------------------------
# 7) add, rm e import declarativos
# --------------------------------------------------------------------------

test_add_declarative() {
    T=$(t_sandbox)
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n\n' "$T"
        printf 'packages = [\n  # "ejemplo",\n]\n'
    } | t_toml || return 1

    t_belka add foo > /dev/null 2>&1 || return 1
    grep -qx '  "foo",' "$T/xdg/belka/belka.toml" || return 1
    t_belka add foo > /dev/null 2>&1 || return 1
    [ "$(grep -c '^  "foo",$' "$T/xdg/belka/belka.toml")" -eq 1 ] || return 1
    t_belka add bar@2.0 > /dev/null 2>&1 || return 1
    grep -qx '  "bar@2.0",' "$T/xdg/belka/belka.toml" || return 1
    t_belka add 'nope@1@2' > /dev/null 2>&1 && return 1
    if [ -e "$T/prefix/store" ] || [ -e "$T/prefix/generations" ]; then
        printf 'add no deberia instalar nada\n' >&2
        return 1
    fi
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^package$(printf '\t')foo" "$T/out" || return 1
    grep -q "^package$(printf '\t')bar$(printf '\t')2.0" "$T/out" || return 1

    t_belka rm foo > /dev/null 2>&1 || return 1
    if grep -qx '  "foo",' "$T/xdg/belka/belka.toml"; then
        printf 'rm no quito foo\n' >&2
        return 1
    fi
    grep -qx '  "bar@2.0",' "$T/xdg/belka/belka.toml" || return 1
    t_belka rm noexiste > /dev/null 2>&1 || return 1
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    if grep -q "^package$(printf '\t')foo" "$T/out"; then
        printf 'foo deberia estar fuera del toml\n' >&2
        return 1
    fi
    grep -q "^package$(printf '\t')bar$(printf '\t')2.0" "$T/out"
}

test_add_rm_single_line_rejected() {
    T=$(t_sandbox)
    printf 'repos = [ "file://%s/repo/packages.tsv" ]\npackages = [ "foo", "bar" ]\n' \
        "$T" | t_toml || return 1
    cp "$T/xdg/belka/belka.toml" "$T/before" || return 1

    if t_belka add baz > /dev/null 2>&1; then
        printf 'add deberia rechazar una lista en una sola linea\n' >&2
        return 1
    fi
    cmp -s "$T/before" "$T/xdg/belka/belka.toml" || {
        printf 'add no deberia tocar el archivo\n' >&2
        return 1
    }
    if t_belka rm foo > /dev/null 2>&1; then
        printf 'rm deberia rechazar una lista en una sola linea\n' >&2
        return 1
    fi
    cmp -s "$T/before" "$T/xdg/belka/belka.toml" || {
        printf 'rm no deberia tocar el archivo\n' >&2
        return 1
    }
    return 0
}

test_rm_external_local() {
    T=$(t_sandbox)
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n\n' "$T"
        printf 'packages = [ ]\n\n'
        printf '[external]\nfoo = "github:acme/foo"\nbar = "https://x/bar.tar.gz"\n\n'
        printf '[external.hello]\nsource = "github:acme/hello"\nversion = "1.0"\n\n'
        printf '[local]\nbaz = "/tmp/baz.tar.gz"\n'
    } | t_toml || return 1

    t_belka rm foo > /dev/null 2>&1 || return 1
    if grep -q '^foo = ' "$T/xdg/belka/belka.toml"; then
        printf 'rm no quito external foo\n' >&2
        return 1
    fi
    t_belka rm hello > /dev/null 2>&1 || return 1
    if grep -q '^\[external\.hello\]' "$T/xdg/belka/belka.toml"; then
        printf 'rm no quito la subtabla external.hello\n' >&2
        return 1
    fi
    t_belka rm baz > /dev/null 2>&1 || return 1
    if grep -q '^baz = ' "$T/xdg/belka/belka.toml"; then
        printf 'rm no quito local baz\n' >&2
        return 1
    fi
    grep -q '^bar = ' "$T/xdg/belka/belka.toml" || return 1
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^external$(printf '\t')bar" "$T/out"
}

test_add_then_switch() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo1.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo2.tar.gz" || return 1
    _s1=$(t_sha "$T/dist/foo1.tar.gz")
    _s2=$(t_sha "$T/dist/foo2.tar.gz")
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s1")" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_s2")"
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    t_url 'https://dl.test/foo2.tar.gz' "$T/dist/foo2.tar.gz"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n\n' "$T"
        printf 'packages = [ ]\n'
    } | t_toml || return 1

    t_belka add 'foo@1.0' > /dev/null 2>&1 || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/foo" ] || return 1
    grep -q "^foo$(printf '\t')1.0" "$T/xdg/belka/belka.lock" || return 1
    [ "$(readlink "$T/prefix/bin/foo")" = ../current/bin/foo ] || return 1

    t_belka rm foo > /dev/null 2>&1 || return 1
    t_belka switch --prune > /dev/null 2>&1 || return 1
    [ ! -e "$T/prefix/bin/foo" ] && [ ! -L "$T/prefix/bin/foo" ] || return 1
    if grep -q "^foo$(printf '\t')" "$T/xdg/belka/belka.lock"; then
        printf 'switch --prune deberia quitar foo del lock\n' >&2
        return 1
    fi
    return 0
}

test_add_without_toml_is_imperative() {
    T=$(t_sandbox)
    if t_belka add foo > /dev/null 2>&1; then
        printf 'add sin belka.toml deberia intentar instalar (y fallar sin red)\n' >&2
        return 1
    fi
    if [ -e "$T/xdg/belka/belka.toml" ]; then
        printf 'add sin belka.toml no deberia crear el archivo\n' >&2
        return 1
    fi
    return 0
}

test_update_declarative() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo1.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo2.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar1.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-2.0 bar "$T/dist/bar2.tar.gz" || return 1
    _f1=$(t_sha "$T/dist/foo1.tar.gz")
    _f2=$(t_sha "$T/dist/foo2.tar.gz")
    _b1=$(t_sha "$T/dist/bar1.tar.gz")
    _b2=$(t_sha "$T/dist/bar2.tar.gz")
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    t_url 'https://dl.test/foo2.tar.gz' "$T/dist/foo2.tar.gz"
    t_url 'https://dl.test/bar1.tar.gz' "$T/dist/bar1.tar.gz"
    t_url 'https://dl.test/bar2.tar.gz' "$T/dist/bar2.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_f1")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar1.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_b1")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    _cur=$(readlink "$T/prefix/current") || return 1

    # Aparecen versiones nuevas.
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_f1")" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_f2")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar1.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_b1")" \
        "$(printf 'bar\t2.0\thttps://dl.test/bar2.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_b2")"

    t_belka update foo > /dev/null 2>&1 || return 1
    grep -q "^foo$(printf '\t')2.0" "$T/xdg/belka/belka.lock" || return 1
    grep -q "^bar$(printf '\t')1.0" "$T/xdg/belka/belka.lock" || return 1
    [ "$(readlink "$T/prefix/current")" = "$_cur" ] || return 1

    t_belka update > /dev/null 2>&1 || return 1
    grep -q "^foo$(printf '\t')2.0" "$T/xdg/belka/belka.lock" || return 1
    grep -q "^bar$(printf '\t')2.0" "$T/xdg/belka/belka.lock" || return 1
    [ "$(readlink "$T/prefix/current")" = "$_cur" ] || return 1

    if t_belka update nope > /dev/null 2>&1; then
        printf 'update de un paquete no declarado deberia fallar\n' >&2
        return 1
    fi

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/foo" ] || return 1
    [ -x "$T/prefix/current/bin/bar" ]
}

test_import_external_ordering() {
    T=$(t_sandbox)
    mkdir -p "$T/state/aaa-detail" "$T/state/zzz-simple"
    printf 'kind\texternal\nsource\tgithub:acme/aaa\nversion\tv1.0\nsha256\t%s\nurl\thttps://dl.test/aaa.tar.gz\nexec\taaa\n' \
        "$SHA_A" > "$T/state/aaa-detail/.origin" || return 1
    printf 'name=zzz-simple\nversion=1.0\nurl=https://dl.example/zzz.tar.gz\nsha256=%s\ntarball=zzz.tar.gz\ntype=tar\n' \
        "$SHA_B" > "$T/state/zzz-simple/manifest" || return 1

    t_belka import > /dev/null 2>&1 || return 1
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^external$(printf '\t')aaa-detail$(printf '\t')" "$T/out" || return 1
    grep -q "^external$(printf '\t')zzz-simple$(printf '\t')https://dl.example/zzz.tar.gz" "$T/out" || return 1
    if grep -q "^external$(printf '\t')aaa-detail.zzz-simple" "$T/out"; then
        printf 'zzz-simple quedo anidado dentro de aaa-detail\n' >&2
        return 1
    fi
}

test_import_local_path() {
    T=$(t_sandbox)
    mkdir -p "$T/state/mytool" "$T/state/filetool" "$T/dl"
    printf '#!/bin/sh\nexit 0\n' > "$T/dl/mytool.tar.gz" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$T/dl/filetool.tar.gz" || return 1
    _sha1=$(t_sha "$T/dl/mytool.tar.gz")
    _sha2=$(t_sha "$T/dl/filetool.tar.gz")
    printf 'name=mytool\nversion=local\nurl=%s\nsha256=%s\ntarball=mytool.tar.gz\ntype=tar\n' \
        "$T/dl/mytool.tar.gz" "$_sha1" > "$T/state/mytool/manifest" || return 1
    printf 'name=filetool\nversion=local\nurl=file://%s\nsha256=%s\ntarball=filetool.tar.gz\ntype=tar\n' \
        "$T/dl/filetool.tar.gz" "$_sha2" > "$T/state/filetool/manifest" || return 1

    t_belka import > /dev/null 2>&1 || return 1
    _toml=$T/xdg/belka/belka.toml
    grep -q '^local = \[$' "$_toml" || return 1
    t_line "$_toml" '  "mytool",' || return 1
    t_line "$_toml" '  "filetool",' || return 1
    if grep -q "^\[local\]$" "$_toml"; then
        printf 'import no deberia usar la tabla [local] si pudo guardar los archivos\n' >&2
        return 1
    fi
    if grep -q '^mytool = ' "$_toml"; then
        printf 'import no deberia declarar rutas para mytool\n' >&2
        return 1
    fi
    [ -f "$T/prefix/pkg/local/tar/mytool/mytool.tar.gz" ] || return 1
    [ -f "$T/prefix/pkg/local/tar/filetool/filetool.tar.gz" ] || return 1
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^local$(printf '\t')mytool$(printf '\t')" "$T/out" || return 1
    grep -q "^local$(printf '\t')filetool$(printf '\t')" "$T/out" || return 1
    if grep -q "^external$(printf '\t')mytool" "$T/out"; then
        printf 'mytool deberia figurar en [local], no en [external]\n' >&2
        return 1
    fi
}

test_import_local_missing_cache() {
    T=$(t_sandbox)
    mkdir -p "$T/state/mytool" "$T/dl" "$T/cache/dc/blobs"
    printf '#!/bin/sh\nexit 0\n' > "$T/dl/mytool.tar.gz" || return 1
    _sha=$(t_sha "$T/dl/mytool.tar.gz")
    cp "$T/dl/mytool.tar.gz" "$T/cache/dc/blobs/$_sha-mytool.tar.gz" || return 1
    printf 'name=mytool\nversion=local\nurl=%s\nsha256=%s\ntarball=mytool.tar.gz\ntype=tar\n' \
        "$T/dl/mytool.tar.gz" "$_sha" > "$T/state/mytool/manifest" || return 1
    rm -f "$T/dl/mytool.tar.gz"

    t_belka import > /dev/null 2>&1 || return 1
    _toml=$T/xdg/belka/belka.toml
    grep -q '^local = \[$' "$_toml" || return 1
    t_line "$_toml" '  "mytool",' || return 1
    _stored=$T/prefix/pkg/local/tar/mytool/mytool.tar.gz
    [ -f "$_stored" ] || return 1
    [ "$(t_sha "$_stored")" = "$_sha" ] || return 1
}

test_local_missing_uses_store() {
    T=$(t_sandbox)
    mkdir -p "$T/build/tool-1.0/bin"
    printf '#!/bin/sh\nexit 0\n' > "$T/build/tool-1.0/bin/tool" || return 1
    chmod +x "$T/build/tool-1.0/bin/tool" || return 1
    tar -czf "$T/tool-1.0.tar.gz" -C "$T/build" tool-1.0 || return 1
    {
        printf 'packages = [\n  "tool",\n]\n'
        printf '[local]\ntool = "%s"\n' "$T/tool-1.0.tar.gz"
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/tool" ] || return 1
    rm -f "$T/tool-1.0.tar.gz"

    t_belka diff > "$T/out" 2> "$T/err" || return 1
    t_line "$T/out" ' * Total: [K] 1' || return 1
    grep -q 'se usa la copia guardada' "$T/err" || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/tool" ] || return 1
}

test_local_missing_uses_cache() {
    T=$(t_sandbox)
    mkdir -p "$T/build/tool-1.0/bin"
    printf '#!/bin/sh\nexit 0\n' > "$T/build/tool-1.0/bin/tool" || return 1
    chmod +x "$T/build/tool-1.0/bin/tool" || return 1
    tar -czf "$T/tool-1.0.tar.gz" -C "$T/build" tool-1.0 || return 1
    {
        printf 'packages = [\n  "tool",\n]\n'
        printf '[local]\ntool = "%s"\n' "$T/tool-1.0.tar.gz"
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    rm -f "$T/tool-1.0.tar.gz"
    rm -rf "$T/prefix/store/tool"

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/tool" ] || return 1
    [ -d "$T/prefix/store/tool" ] || return 1
}

test_import_generation() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/state/foo" "$T/state/hello" "$T/state/localx" \
        "$T/prefix/bin" "$T/prefix/pkg/foo/1.0/tree/bin"
    printf '#!/bin/sh\nexit 0\n' > "$T/prefix/pkg/foo/1.0/tree/bin/foo" || return 1
    chmod +x "$T/prefix/pkg/foo/1.0/tree/bin/foo" || return 1
    ln -s ../pkg/foo/1.0/tree/bin/foo "$T/prefix/bin/foo" || return 1
    printf 'kind\trepo\nsource\tfile://%s/repo/packages.tsv\nversion\t1.0\nsha256\t%s\nurl\thttps://dl.test/foo.tar.gz\n' \
        "$T" "$SHA_A" > "$T/state/foo/.origin" || return 1
    printf 'kind\texternal\nsource\tgithub:acme/hello\nversion\tv2.0\nsha256\t%s\nurl\thttps://dl.test/hello.tar.gz\nexec\thx\n' \
        "$SHA_B" > "$T/state/hello/.origin" || return 1
    printf 'name=localx\nversion=local-abc\nurl=file:///tmp/localx.tar.gz\nsha256=%s\n' \
        "$SHA_C" > "$T/state/localx/manifest" || return 1

    t_belka import -n > "$T/out" 2>/dev/null || return 1
    if [ -e "$T/xdg/belka/belka.toml" ]; then
        printf 'import -n no deberia escribir\n' >&2
        return 1
    fi
    grep -q '"foo",' "$T/out" || return 1

    t_belka import > /dev/null 2>&1 || return 1
    _toml=$T/xdg/belka/belka.toml
    [ -f "$_toml" ] || return 1
    grep -q '  "foo",' "$_toml" || return 1
    grep -q "file://$T/repo/packages.tsv" "$_toml" || return 1
    grep -qx '\[external.hello\]' "$_toml" || return 1
    t_line "$_toml" 'source = "github:acme/hello"' || return 1
    t_line "$_toml" 'version = "v2.0"' || return 1
    t_line "$_toml" 'bin = [ "hx" ]' || return 1
    grep -q '^localx = "/tmp/localx.tar.gz"' "$_toml" || return 1

    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^package$(printf '\t')foo$(printf '\t')-" "$T/out" || return 1
    grep -q "^external$(printf '\t')hello" "$T/out" || return 1
    grep -q "^local$(printf '\t')localx" "$T/out" || return 1

    if t_belka import > /dev/null 2>&1; then
        printf 'import deberia negarse a sobrescribir sin --force\n' >&2
        return 1
    fi
    t_belka import --force > /dev/null 2>&1 || return 1
    grep -q '  "foo",' "$_toml"
}

# Un paquete instalado por nombre (sin .origin, solo manifest) y presente en el
# indice del repo debe importarse como package, no como external.
test_import_repo_membership() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/state/foo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$SHA_A")" || return 1
    t_url 'https://idx.test/packages.tsv' "$T/repo/packages.tsv"
    T_INDEX_URL='https://idx.test/packages.tsv'
    export T_INDEX_URL
    printf 'name=foo\nversion=1.0\nurl=https://dl.test/foo.tar.gz\nsha256=%s\ntarball=foo.tar.gz\ntype=tar\n' \
        "$SHA_A" > "$T/state/foo/manifest" || return 1

    t_belka import > /dev/null 2>&1 || {
        unset T_INDEX_URL
        return 1
    }
    unset T_INDEX_URL
    _toml=$T/xdg/belka/belka.toml
    t_line "$_toml" '  "foo",' || return 1
    if grep -q '^\[external\]' "$_toml"; then
        printf 'foo es del repo: no deberia ir a [external]\n' >&2
        return 1
    fi
    if grep -q '^local = \[' "$_toml"; then
        printf 'foo es del repo: no deberia ir a local\n' >&2
        return 1
    fi
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^package$(printf '\t')foo$(printf '\t')" "$T/out" || return 1
}

# Tras importar un local, se guarda en el almacen y se referencia por nombre;
# el paquete sigue funcionando aunque se borre el archivo original.
test_import_local_store_by_name() {
    T=$(t_sandbox)
    mkdir -p "$T/build/mytool/bin" "$T/state/mytool" "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'otro\t9.9\thttps://dl.test/otro.tar.gz\t%s\tOtro\totro\tUtility\tN\ttar' "$SHA_B")"
    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    printf '#!/bin/sh\nexit 0\n' > "$T/build/mytool/bin/mytool" || return 1
    chmod +x "$T/build/mytool/bin/mytool" || return 1
    tar -czf "$T/mytool.tar.gz" -C "$T/build" mytool || return 1
    _sha=$(t_sha "$T/mytool.tar.gz")
    printf 'name=mytool\nversion=local\nurl=%s\nsha256=%s\ntarball=mytool.tar.gz\ntype=tar\n' \
        "$T/mytool.tar.gz" "$_sha" > "$T/state/mytool/manifest" || return 1

    t_belka import > /dev/null 2>&1 || {
        unset T_INDEX_URL
        return 1
    }
    unset T_INDEX_URL
    _toml=$T/xdg/belka/belka.toml
    grep -q '^local = \[$' "$_toml" || return 1
    t_line "$_toml" '  "mytool",' || return 1
    [ -f "$T/prefix/pkg/local/tar/mytool/mytool.tar.gz" ] || return 1

    rm -f "$T/mytool.tar.gz" || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/mytool" ] || return 1
}

# Si solo queda el arbol extraido en pkg/<tipo>/<nombre>/, import lo copia
# como directorio y luego switch lo instala sin el tar original.
test_import_local_dir_tree() {
    T=$(t_sandbox)
    mkdir -p "$T/prefix/pkg/tar/dirtool/bin" "$T/state/dirtool" "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'otro\t9.9\thttps://dl.test/otro.tar.gz\t%s\tOtro\totro\tUtility\tN\ttar' "$SHA_B")"
    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    printf '#!/bin/sh\nexit 0\n' > "$T/prefix/pkg/tar/dirtool/bin/dirtool" || return 1
    chmod +x "$T/prefix/pkg/tar/dirtool/bin/dirtool" || return 1
    printf 'name=dirtool\nversion=local\nurl=/noexiste/dirtool.tar.gz\nsha256=%s\ntarball=dirtool.tar.gz\ntype=tar\n' \
        "$SHA_A" > "$T/state/dirtool/manifest" || return 1

    t_belka import > /dev/null 2>&1 || {
        unset T_INDEX_URL
        return 1
    }
    unset T_INDEX_URL
    _toml=$T/xdg/belka/belka.toml
    grep -q '^local = \[$' "$_toml" || return 1
    t_line "$_toml" '  "dirtool",' || return 1
    [ -x "$T/prefix/pkg/local/tar/dirtool/tree/bin/dirtool" ] || return 1

    rm -rf "$T/prefix/pkg/tar/dirtool" || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/dirtool" ] || return 1
}

# Los nombres imperativos con espacios se sanean al importar y se guardan con
# un nombre valido (se prefiere el nombre del ejecutable).
test_import_sanitize_name() {
    T=$(t_sandbox)
    mkdir -p "$T/prefix/pkg/tar/Antigravity IDE/bin" "$T/state/Antigravity IDE" \
        "$T/prefix/bin" "$T/repo"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'otro\t9.9\thttps://dl.test/otro.tar.gz\t%s\tOtro\totro\tUtility\tN\ttar' "$SHA_B")" \
        "$(printf 'antigravity-ide\t2.9.0\thttps://dl.test/antigravity.AppImage\t%s\tAntigravity\tantigravity-ide\tDevelopment\tN\tappimage' "$SHA_B")"
    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    printf '#!/bin/sh\nexit 0\n' > "$T/prefix/pkg/tar/Antigravity IDE/bin/antigravity-ide" || return 1
    chmod +x "$T/prefix/pkg/tar/Antigravity IDE/bin/antigravity-ide" || return 1
    ln -s "../pkg/tar/Antigravity IDE/bin/antigravity-ide" \
        "$T/prefix/bin/antigravity-ide" || return 1
    printf 'name=Antigravity IDE\nversion=local\nurl=%s/Descargas/Antigravity IDE.tar.gz\nsha256=%s\n' \
        "$T" "$SHA_A" > "$T/state/Antigravity IDE/manifest" || return 1

    t_belka import > /dev/null 2>&1 || {
        unset T_INDEX_URL
        return 1
    }
    unset T_INDEX_URL
    _toml=$T/xdg/belka/belka.toml
    grep -q '^local = \[$' "$_toml" || return 1
    t_line "$_toml" '  "antigravity-ide",' || return 1
    if grep -q 'Antigravity IDE' "$_toml"; then
        printf 'el nombre con espacios deberia sanearse\n' >&2
        return 1
    fi
    [ -x "$T/prefix/pkg/local/tar/antigravity-ide/tree/bin/antigravity-ide" ] || return 1

    rm -rf "$T/prefix/pkg/tar/Antigravity IDE" "$T/prefix/bin/antigravity-ide" || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/antigravity-ide" ] || return 1
}

test_import_manifest_bin_field() {
    T=$(t_sandbox)
    mkdir -p "$T/build/exttool-1.0/bin" "$T/dist"
    printf '#!/bin/sh\necho alpha\n' > "$T/build/exttool-1.0/bin/alpha" || return 1
    printf '#!/bin/sh\necho custom\n' > "$T/build/exttool-1.0/bin/customname" || return 1
    chmod +x "$T/build/exttool-1.0/bin/alpha" "$T/build/exttool-1.0/bin/customname" || return 1
    tar -czf "$T/dist/exttool.tar.gz" -C "$T/build" exttool-1.0 || return 1
    t_url 'https://dl.test/exttool.tar.gz' "$T/dist/exttool.tar.gz"

    # Instala imperativamente con -e customname; manifest debe guardar bin=customname.
    t_belka install -e customname 'https://dl.test/exttool.tar.gz' > /dev/null 2>&1 || return 1
    t_line "$T/state/exttool/manifest" 'bin=customname' || return 1

    # Aun si bin/ fue alterado/borrado, import recupera exec desde manifest (bin=).
    rm -f "$T/prefix/bin/customname" "$T/prefix/bin/exttool"
    t_belka import > /dev/null 2>&1 || return 1
    t_belka __dc-dump > "$T/out" 2>&1 || return 1
    grep -q "^external$(printf '\t')exttool$(printf '\t')https://dl.test/exttool.tar.gz$(printf '\t')-$(printf '\t')-$(printf '\t')customname$" "$T/out" || return 1
}

test_rebuild_exec_mismatch_pick_tree_bin() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build/artcraft-launcher-0.20.7/bin" "$T/build/other-1.0/bin"
    printf '#!/bin/sh\necho craft-ok\n' > "$T/build/artcraft-launcher-0.20.7/bin/artcraft-launcher" || return 1
    printf '#!/bin/sh\necho mcp\n' > "$T/build/artcraft-launcher-0.20.7/bin/craft-ai-mcp" || return 1
    chmod +x "$T/build/artcraft-launcher-0.20.7/bin/artcraft-launcher" \
        "$T/build/artcraft-launcher-0.20.7/bin/craft-ai-mcp" || return 1
    tar -czf "$T/dist/artcraft.tar.gz" -C "$T/build" artcraft-launcher-0.20.7 || return 1

    printf '#!/bin/sh\necho other-ok\n' > "$T/build/other-1.0/bin/other-bin" || return 1
    chmod +x "$T/build/other-1.0/bin/other-bin" || return 1
    tar -czf "$T/dist/other.tar.gz" -C "$T/build" other-1.0 || return 1

    printf '#!/bin/sh\necho app-ok\n' > "$T/dist/demo.AppImage" || return 1
    chmod +x "$T/dist/demo.AppImage" || return 1

    _sha_c=$(t_sha "$T/dist/artcraft.tar.gz")
    _sha_o=$(t_sha "$T/dist/other.tar.gz")
    _sha_a=$(t_sha "$T/dist/demo.AppImage")
    t_url 'https://dl.test/artcraft.tar.gz' "$T/dist/artcraft.tar.gz"
    t_url 'https://dl.test/other.tar.gz' "$T/dist/other.tar.gz"
    t_url 'https://dl.test/demo.AppImage' "$T/dist/demo.AppImage"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'craft-launcher\t0.20.7\thttps://dl.test/artcraft.tar.gz\t%s\tCraft\tcraft-launcher\tUtility\tN\ttar' "$_sha_c")" \
        "$(printf 'other\t1.0\thttps://dl.test/other.tar.gz\t%s\tOther\tother\tUtility\tN\ttar' "$_sha_o")" \
        "$(printf 'demoapp\t1.0\thttps://dl.test/demo.AppImage\t%s\tDemo\tdemoapp\tUtility\tN\tappimage' "$_sha_a")"

    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka install craft-launcher > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka install -e other-bin other > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka install demoapp > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }

    # import -> diff -> rebuild -> switch sin errores pese a exec != binario real.
    t_belka import > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL

    t_belka diff > /dev/null 2>&1 || return 1
    t_belka rebuild > /dev/null 2> "$T/err" || return 1
    grep -q 'artcraft-launcher' "$T/err" || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    [ "$("$T/prefix/bin/craft-launcher")" = "craft-ok" ] || return 1
    [ "$("$T/prefix/bin/demoapp")" = "app-ok" ] || return 1
}

test_rebuild_broken_pkg_continues_and_uses_ui_err() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build/good-1.0/bin" "$T/build/broken-1.0/share"
    printf '#!/bin/sh\necho good\n' > "$T/build/good-1.0/bin/goodpkg" || return 1
    chmod +x "$T/build/good-1.0/bin/goodpkg" || return 1
    tar -czf "$T/dist/good.tar.gz" -C "$T/build" good-1.0 || return 1

    # brokenpkg no tiene ningun ejecutable.
    printf 'solo datos\n' > "$T/build/broken-1.0/share/readme.txt" || return 1
    tar -czf "$T/dist/broken.tar.gz" -C "$T/build" broken-1.0 || return 1

    _sg=$(t_sha "$T/dist/good.tar.gz")
    _sb=$(t_sha "$T/dist/broken.tar.gz")
    t_url 'https://dl.test/good.tar.gz' "$T/dist/good.tar.gz"
    t_url 'https://dl.test/broken.tar.gz' "$T/dist/broken.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'brokenpkg\t1.0\thttps://dl.test/broken.tar.gz\t%s\tBroken\tbrokenpkg\tUtility\tN\ttar' "$_sb")" \
        "$(printf 'goodpkg\t1.0\thttps://dl.test/good.tar.gz\t%s\tGood\tgoodpkg\tUtility\tN\ttar' "$_sg")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "brokenpkg",\n  "goodpkg",\n]\n'
    } | t_toml || return 1

    if t_belka rebuild > "$T/out" 2> "$T/err"; then
        printf 'rebuild con un paquete roto debe devolver error\n' >&2
        return 1
    fi
    # Formato ui_err de belka-ui.sh (" * ...") y conteo final.
    grep -q ' \* brokenpkg: no se encontro el comando brokenpkg ni ningun ejecutable en el store' "$T/err" || return 1
    grep -q ' \* no se pudieron preparar 1 paquete(s): brokenpkg (generacion incompleta)' "$T/err" || return 1
    # El paquete sano si se preparo en la generacion.
    [ -x "$T/prefix/generations/1/bin/goodpkg" ] || return 1
    t_line "$T/prefix/generations/1/meta/packages.tsv" \
        "$(printf 'goodpkg\t1.0\t%s\thttps://dl.test/good.tar.gz' "$_sg")" || return 1
    if grep -q "^brokenpkg$(printf '\t')" "$T/prefix/generations/1/meta/packages.tsv"; then
        printf 'brokenpkg no deberia quedar en meta/packages.tsv\n' >&2
        return 1
    fi
}

test_update_lock_only_no_downloads_and_repin() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo1.tar.gz" || return 1
    t_tar_pkg "$T/build" foo-2.0 foo "$T/dist/foo2.tar.gz" || return 1
    t_tar_pkg "$T/build" ext-1.0 exttool "$T/dist/ext1.tar.gz" || return 1
    _f1=$(t_sha "$T/dist/foo1.tar.gz")
    _f2=$(t_sha "$T/dist/foo2.tar.gz")
    _e1=$(t_sha "$T/dist/ext1.tar.gz")
    t_url 'https://dl.test/foo1.tar.gz' "$T/dist/foo1.tar.gz"
    t_url 'https://dl.test/foo2.tar.gz' "$T/dist/foo2.tar.gz"
    t_url 'https://dl.test/exttool.tar.gz' "$T/dist/ext1.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_f1")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
        printf '[external]\nexttool = "https://dl.test/exttool.tar.gz"\n'
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    _cur=$(readlink "$T/prefix/current") || return 1

    # Limpia blobs y publica foo 2.0: update solo debe refrescar belka.lock sin descargar nada.
    rm -rf "$T/cache/dc/blobs"
    mkdir -p "$T/cache/dc/blobs"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo1.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_f1")" \
        "$(printf 'foo\t2.0\thttps://dl.test/foo2.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_f2")"

    t_belka update > "$T/upd.out" 2>&1 || return 1
    grep -q "^foo$(printf '\t')2.0$(printf '\t')$_f2" "$T/xdg/belka/belka.lock" || return 1
    grep -q "^exttool$(printf '\t')direct$(printf '\t')$_e1" "$T/xdg/belka/belka.lock" || return 1
    [ "$(readlink "$T/prefix/current")" = "$_cur" ] || return 1
    [ ! -e "$T/prefix/generations/2" ] || return 1
    if find "$T/cache/dc/blobs" -type f | grep -q .; then
        printf 'belka update no deberia descargar blobs en cache\n' >&2
        return 1
    fi

    # Cambio de hash upstream para exttool (misma URL y version): update <nombre> lo re-fija.
    t_tar_pkg "$T/build" ext-1.0-new exttool "$T/dist/ext2.tar.gz" || return 1
    printf '#!/bin/sh\necho changed\n' > "$T/build/ext-1.0-new/bin/exttool" || return 1
    chmod +x "$T/build/ext-1.0-new/bin/exttool" || return 1
    tar -czf "$T/dist/ext2.tar.gz" -C "$T/build" ext-1.0-new || return 1
    _e2=$(t_sha "$T/dist/ext2.tar.gz")
    cat > "$T/fakehttp/map" <<EOF
https://dl.test/foo1.tar.gz	$T/dist/foo1.tar.gz
https://dl.test/foo2.tar.gz	$T/dist/foo2.tar.gz
https://dl.test/exttool.tar.gz	$T/dist/ext2.tar.gz
EOF

    t_belka update exttool > /dev/null 2>&1 || return 1
    grep -q "^exttool$(printf '\t')direct$(printf '\t')$_e2" "$T/xdg/belka/belka.lock" || return 1
}

test_ui_color_and_pipe() {
    T=$(t_sandbox)
    _esc=$(printf '\033')

    # Sin escapes por pipe (BELKA_COLOR=auto en pipe aunque TERM sea color).
    T_COLOR=auto env TERM=xterm-256color "$BELKA_SH" "$BELKA_BIN" --help | cat > "$T/pipe.out" || return 1
    if grep -F "${_esc}[" "$T/pipe.out" >/dev/null 2>&1; then
        printf 'no deberia haber escapes ANSI por pipe\n' >&2
        return 1
    fi

    # Con BELKA_COLOR=always hay \033[ en stdout y stderr.
    T_COLOR=always t_belka --help > "$T/always.out" || return 1
    grep -F "${_esc}[" "$T/always.out" >/dev/null 2>&1 || return 1
    T_COLOR=always t_belka h > /dev/null 2> "$T/always.err" || :
    grep -F "${_esc}[" "$T/always.err" >/dev/null 2>&1 || return 1

    # --color=always gana sobre BELKA_COLOR=never, y --color=never sobre always.
    T_COLOR=never t_belka --color=always --help > "$T/cli_always.out" || return 1
    grep -F "${_esc}[" "$T/cli_always.out" >/dev/null 2>&1 || return 1
    T_COLOR=always t_belka --color=never --help > "$T/cli_never.out" || return 1
    if grep -F "${_esc}[" "$T/cli_never.out" >/dev/null 2>&1; then
        printf '--color=never deberia apagar el color\n' >&2
        return 1
    fi

    # En PTY real, TERM=xterm-256color emite color y NO_COLOR / TERM=dumb lo apagan.
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$BELKA_SH" "$BELKA_BIN" "$T" <<'PY' || return 1
import os, pty, sys

sh_bin, belka_bin, tdir = sys.argv[1:4]

def run_pty(extra_env):
    env = {"PATH": os.environ["PATH"], "HOME": os.path.join(tdir, "home"),
           "TMPDIR": os.path.join(tdir, "tmp"), "TERM": "xterm-256color"}
    env.update(extra_env)
    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe(sh_bin, [sh_bin, belka_bin, "--help"], env)
    chunks = []
    while True:
        try:
            data = os.read(fd, 4096)
            if not data:
                break
            chunks.append(data)
        except OSError:
            break
    os.close(fd)
    os.waitpid(pid, 0)
    return b"".join(chunks)

with_color = run_pty({})
no_color = run_pty({"NO_COLOR": "1"})
dumb = run_pty({"TERM": "dumb"})
assert b"\x1b[" in with_color, "PTY deberia emitir color"
assert b"\x1b[" not in no_color, "NO_COLOR deberia apagar el color en PTY"
assert b"\x1b[" not in dumb, "TERM=dumb deberia apagar el color en PTY"
PY
    fi
}

test_list_declarative_only() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -f "$T/state/foo/.origin" ] || return 1
    [ ! -f "$T/state/foo/manifest" ] || return 1

    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka list > "$T/out" 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka list -j > "$T/outj" 2>&1 || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL
    grep -q 'foo' "$T/out" || {
        printf 'list deberia incluir paquetes solo declarativos (.origin)\n' >&2
        return 1
    }
    grep -q '"name":"foo"' "$T/outj" || {
        printf 'list -j deberia incluir paquetes solo declarativos (.origin)\n' >&2
        return 1
    }
}

test_info_verify_declarative() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sha")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -f "$T/state/foo/.origin" ] || return 1
    [ ! -f "$T/state/foo/manifest" ] || return 1

    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka info foo > "$T/info.out" 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka info -j foo > "$T/info.json" 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka verify foo > "$T/ver.out" 2>&1 || { unset T_INDEX_URL; return 1; }
    t_belka verify -j foo > "$T/ver.json" 2>&1 || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL

    grep -q 'instalado:.*1\.0' "$T/info.out" || {
        printf 'info deberia leer .origin de un paquete declarativo\n' >&2
        return 1
    }
    grep -q '"installed":true' "$T/info.json" || return 1
    grep -q 'verificado' "$T/ver.out" || {
        printf 'verify deberia verificar un paquete declarativo\n' >&2
        return 1
    }
    grep -q '"ok":true' "$T/ver.json" || return 1
}

test_moz_launcher_declarative() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_moz "$T/build" moz mozapp "$T/dist/moz.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/moz.tar.gz")
    t_url 'https://dl.test/moz.tar.gz' "$T/dist/moz.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'moz\t1.0\thttps://dl.test/moz.tar.gz\t%s\tTestFox\tmozapp\tUtility\tN\ttar' "$_sha")"
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "moz",\n]\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -L "$T/prefix/bin/mozapp" ] || return 1
    _gen=$(readlink "$T/prefix/current")
    [ -f "$T/prefix/$_gen/bin/mozapp" ] || return 1
    [ ! -L "$T/prefix/$_gen/bin/mozapp" ] || {
        printf 'el lanzador Mozilla no deberia ser un symlink\n' >&2
        return 1
    }
    [ "$("$T/prefix/bin/mozapp")" = 1 ] || {
        printf 'el lanzador deberia activar MOZ_LEGACY_PROFILES\n' >&2
        return 1
    }
    [ "$(MOZ_LEGACY_PROFILES=0 "$T/prefix/bin/mozapp")" = 0 ] || {
        printf 'el lanzador deberia respetar MOZ_LEGACY_PROFILES del usuario\n' >&2
        return 1
    }
}

test_moz_launcher_imperative() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_moz "$T/build" moz mozapp "$T/dist/moz.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/moz.tar.gz")
    t_url 'https://dl.test/moz.tar.gz' "$T/dist/moz.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'moz\t1.0\thttps://dl.test/moz.tar.gz\t%s\tTestFox\tmozapp\tUtility\tN\ttar' "$_sha")"
    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka install moz > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    [ -f "$T/prefix/bin/mozapp" ] && [ ! -L "$T/prefix/bin/mozapp" ] || {
        unset T_INDEX_URL
        printf 'install imperativo deberia crear un lanzador regular\n' >&2
        return 1
    }
    [ "$("$T/prefix/bin/mozapp")" = 1 ] || { unset T_INDEX_URL; return 1; }

    # Escribir el lanzador sobre un symlink no debe truncar su destino.
    printf 'ORIGINAL\n' > "$T/sentinel" || { unset T_INDEX_URL; return 1; }
    grep -v '^bin/mozapp$' "$T/state/moz/files" > "$T/state/moz/files.new" ||
        { unset T_INDEX_URL; return 1; }
    mv "$T/state/moz/files.new" "$T/state/moz/files" || {
        unset T_INDEX_URL
        return 1
    }
    rm -f "$T/prefix/bin/mozapp"
    ln -s "$T/sentinel" "$T/prefix/bin/mozapp" || { unset T_INDEX_URL; return 1; }
    t_belka install -f moz > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    [ "$(cat "$T/sentinel")" = ORIGINAL ] || {
        unset T_INDEX_URL
        printf 'el lanzador no debe sobrescribir el destino del symlink\n' >&2
        return 1
    }
    [ -f "$T/prefix/bin/mozapp" ] && [ ! -L "$T/prefix/bin/mozapp" ] ||
        { unset T_INDEX_URL; return 1; }
    [ "$("$T/prefix/bin/mozapp")" = 1 ] || { unset T_INDEX_URL; return 1; }

    # Un switch posterior debe reconocer el lanzador como propio y reemplazarlo.
    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "moz",\n]\n'
    } | t_toml || { unset T_INDEX_URL; return 1; }
    t_belka switch > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    [ -L "$T/prefix/bin/mozapp" ] || {
        unset T_INDEX_URL
        printf 'switch deberia reemplazar el lanzador imperativo sin conflicto\n' >&2
        return 1
    }
    [ "$("$T/prefix/bin/mozapp")" = 1 ] || { unset T_INDEX_URL; return 1; }
    t_belka remove moz > /dev/null 2>&1 || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL
    [ ! -e "$T/prefix/bin/mozapp" ] && [ ! -L "$T/prefix/bin/mozapp" ] || {
        printf 'remove deberia borrar el lanzador y su enlace\n' >&2
        return 1
    }
}

test_install_plain_tar() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build/umu"
    {
        printf '#!/bin/sh\n'
        printf 'printf "umu\\n"\n'
    } > "$T/build/umu/umu-run" || return 1
    chmod +x "$T/build/umu/umu-run" || return 1
    ln -s umu-run "$T/build/umu/umu_run.py" || return 1
    tar -cf "$T/dist/umu-launcher-1.4.4-zipapp.tar" -C "$T/build" umu ||
        return 1
    _sha=$(t_sha "$T/dist/umu-launcher-1.4.4-zipapp.tar")
    t_url 'https://dl.test/umu-launcher-1.4.4-zipapp.tar' \
        "$T/dist/umu-launcher-1.4.4-zipapp.tar"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'umu-launcher\t1.4.4\thttps://dl.test/umu-launcher-1.4.4-zipapp.tar\t%s\tUMU\tumu-run\tUtility\tN\ttar' "$_sha")"
    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka install umu-launcher > /dev/null 2>&1 || {
        unset T_INDEX_URL
        return 1
    }
    unset T_INDEX_URL
    [ -x "$T/prefix/bin/umu-run" ] || {
        printf 'install deberia extraer un tar sin comprimir\n' >&2
        return 1
    }
    [ "$("$T/prefix/bin/umu-run")" = umu ] || return 1
}

test_ui_streams_quiet_and_json() {
    T=$(t_sandbox)
    _esc=$(printf '\033')
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    _sha=$(t_sha "$T/dist/foo.tar.gz")
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo desc\tfoo\tUtility\tN\ttar' "$_sha")"

    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL

    # ui_warn y ui_err van a stderr, no a stdout.
    t_belka search nope > "$T/warn.out" 2> "$T/warn.err" || { unset T_INDEX_URL; return 1; }
    [ ! -s "$T/warn.out" ] || { unset T_INDEX_URL; return 1; }
    grep -q '^ \* ' "$T/warn.err" || { unset T_INDEX_URL; return 1; }
    if t_belka info nope > "$T/err.out" 2> "$T/err.err"; then
        unset T_INDEX_URL; return 1
    fi
    [ ! -s "$T/err.out" ] || { unset T_INDEX_URL; return 1; }
    grep -q '^ \* ' "$T/err.err" || { unset T_INDEX_URL; return 1; }

    # -q silencia ui_step y ui_info pero no los errores.
    t_belka -q install foo > "$T/q.out" 2> "$T/q.err" || { unset T_INDEX_URL; return 1; }
    if grep -qE '^(>>>| \* )' "$T/q.out"; then
        printf -- '-q deberia silenciar ui_step/ui_info\n' >&2
        unset T_INDEX_URL; return 1
    fi
    if t_belka -q install missingpkg > "$T/qe.out" 2> "$T/qe.err"; then
        unset T_INDEX_URL; return 1
    fi
    grep -q '^ \* ' "$T/qe.err" || { unset T_INDEX_URL; return 1; }

    # JSON sin escapes aunque BELKA_COLOR=always.
    T_COLOR=always t_belka list -j > "$T/jl.out" 2> "$T/jl.err" || { unset T_INDEX_URL; return 1; }
    T_COLOR=always t_belka search -j foo > "$T/js.out" 2> "$T/js.err" || { unset T_INDEX_URL; return 1; }
    T_COLOR=always t_belka info -j foo > "$T/ji.out" 2> "$T/ji.err" || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL
    for _jf in "$T/jl.out" "$T/js.out" "$T/ji.out"; do
        if grep -F "${_esc}[" "$_jf" >/dev/null 2>&1; then
            printf 'JSON no debe tener escapes ANSI: %s\n' "$_jf" >&2
            return 1
        fi
    done
    grep -q '"installed":\[' "$T/jl.out" || return 1
    grep -q '"results":\[' "$T/js.out" || return 1
    grep -q '"name":"foo"' "$T/ji.out" || return 1
}

test_ui_shared_column_format() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-2.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo desc\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t2.0\thttps://dl.test/bar.tar.gz\t%s\tBar desc\tbar\tUtility\tN\ttar' "$_sb")"

    T_INDEX_URL="file://$T/repo/packages.tsv"
    export T_INDEX_URL
    t_belka install foo > "$T/inst.out" || { unset T_INDEX_URL; return 1; }
    t_belka install -f foo > "$T/reinst.out" || { unset T_INDEX_URL; return 1; }
    t_belka list > "$T/list.out" || { unset T_INDEX_URL; return 1; }
    t_belka search desc > "$T/search.out" || { unset T_INDEX_URL; return 1; }
    unset T_INDEX_URL

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar",\n]\n'
    } | t_toml || return 1
    t_belka -v diff > "$T/diff.out" || return 1

    # Reinstall con -f muestra [U] y "reinstalado"; search marca foo con [K] y bar vacio; -v diff trae ESTADOS.
    grep -Eq '^\[U\] foo +1\.0 +reinstalado$' "$T/reinst.out" || return 1
    grep -Eq '^\[K\] foo +1\.0 +Foo desc$' "$T/search.out" || return 1
    grep -Eq '^    bar +2\.0 +Bar desc$' "$T/search.out" || return 1
    grep -q '^ESTADOS$' "$T/diff.out" || return 1

    # Las 4 salidas (install, list, search, diff) alinean nombre en col 5 (20 chars) y version en col 26.
    for _pair in \
        "$T/inst.out:foo:1.0" \
        "$T/list.out:foo:1.0" \
        "$T/search.out:foo:1.0" \
        "$T/diff.out:bar:2.0"; do
        _f=${_pair%%:*}
        _r=${_pair#*:}
        _pkg=${_r%%:*}
        _ver=${_r#*:}
        _line=$(grep -E "^(\[[NURK]\]|   ) $_pkg " "$_f" | head -n 1)
        [ -n "$_line" ] || { printf 'falta linea de %s en %s\n' "$_pkg" "$_f" >&2; return 1; }
        awk -v line="$_line" -v pkg="$_pkg" -v ver="$_ver" 'BEGIN {
            if (substr(line, 5, length(pkg)) != pkg) exit 1
            if (substr(line, 25, 1) != " ") exit 1
            if (substr(line, 26, length(ver)) != ver) exit 1
        }' || { printf 'alineacion distinta en %s: [%s]\n' "$_f" "$_line" >&2; return 1; }
    done
}

test_unknown_subcommand_and_help() {
    T=$(t_sandbox)
    _rc=0
    t_belka h > "$T/h.out" 2> "$T/h.err" || _rc=$?
    [ "$_rc" -eq 2 ] || { printf 'belka h debio devolver 2, dio %s\n' "$_rc" >&2; return 1; }
    [ ! -s "$T/h.out" ] || return 1
    t_line "$T/h.err" ' * subcomando desconocido: h' || return 1
    t_line "$T/h.err" 'Quizás quisiste: belka help' || return 1
    t_line "$T/h.err" 'Probá: belka --help' || return 1
    if grep -q 'PAQUETES' "$T/h.err"; then
        printf 'subcomando desconocido no debe volcar ayuda completa\n' >&2
        return 1
    fi

    t_belka help > "$T/help.out" || return 1
    t_belka --help > "$T/flaghelp.out" || return 1
    cmp -s "$T/help.out" "$T/flaghelp.out" || return 1
    t_line "$T/help.out" 'PAQUETES' || return 1
    t_line "$T/help.out" 'CONFIGURACIÓN DECLARATIVA (belka.toml)' || return 1
    t_line "$T/help.out" 'OPCIONES' || return 1
    t_line "$T/help.out" 'ENTORNO' || return 1
    t_line "$T/help.out" 'ESTADOS' || return 1
    [ "$(grep -c 'update \[nombre\] \[archivo\]' "$T/help.out")" -eq 1 ] || return 1
    [ "$(grep -c 'rollback \[nombre\]' "$T/help.out")" -eq 1 ] || return 1
}

test_switch_without_prefix_env_preserves_keep_count() {
    T=$(t_sandbox)
    mkdir -p "$T/repo" "$T/dist" "$T/build"
    t_tar_pkg "$T/build" foo-1.0 foo "$T/dist/foo.tar.gz" || return 1
    t_tar_pkg "$T/build" bar-1.0 bar "$T/dist/bar.tar.gz" || return 1
    _sf=$(t_sha "$T/dist/foo.tar.gz")
    _sb=$(t_sha "$T/dist/bar.tar.gz")
    t_url 'https://dl.test/foo.tar.gz' "$T/dist/foo.tar.gz"
    t_url 'https://dl.test/bar.tar.gz' "$T/dist/bar.tar.gz"
    t_index "$T/repo/packages.tsv" \
        "$(printf 'foo\t1.0\thttps://dl.test/foo.tar.gz\t%s\tFoo\tfoo\tUtility\tN\ttar' "$_sf")" \
        "$(printf 'bar\t1.0\thttps://dl.test/bar.tar.gz\t%s\tBar\tbar\tUtility\tN\ttar' "$_sb")"

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n]\n'
    } | t_toml || return 1

    _run_noprefix() {
        env -i PATH="$T/fakebin:$PATH" HOME="$T/home" \
            XDG_CONFIG_HOME="$T/xdg" XDG_DATA_HOME="$T/xdgdata" \
            XDG_CACHE_HOME="$T/cache" TMPDIR="$T/tmp" \
            FAKEHTTP_DIR="$T/fakehttp" BELKA_COLOR=never \
            "$BELKA_SH" "$BELKA_BIN" "$@"
    }

    _run_noprefix switch > "$T/s1.out" || return 1
    grep -Eq '^\[N\] foo +1\.0$' "$T/s1.out" || return 1

    {
        printf 'repos = [\n  "file://%s/repo/packages.tsv",\n]\n' "$T"
        printf 'packages = [\n  "foo",\n  "bar",\n]\n'
    } | t_toml || return 1

    _run_noprefix switch > "$T/s2.out" || return 1
    grep -Eq '^\[N\] bar +1\.0$' "$T/s2.out" || return 1
    if grep -Eq '^\[N\] foo' "$T/s2.out"; then
        printf 'foo no deberia volver a mostrarse como [N] en el segundo switch\n' >&2
        return 1
    fi
    grep -q 'Total: \[N\] 1  \[K\] 1' "$T/s2.out" || return 1
}

# Un tarball con un symlink absoluto debe rechazarse en external y local.
test_reject_absolute_symlink() {
    T=$(t_sandbox)
    mkdir -p "$T/dist" "$T/build/evil-1.0/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$T/build/evil-1.0/bin/evil" || return 1
    chmod +x "$T/build/evil-1.0/bin/evil" || return 1
    ln -s /etc/passwd "$T/build/evil-1.0/bin/passwd" || return 1
    tar -czf "$T/dist/evil.tar.gz" -C "$T/build" evil-1.0 || return 1
    t_url 'https://dl.test/evil.tar.gz' "$T/dist/evil.tar.gz"

    printf '[external.direct]\nsource = "https://dl.test/evil.tar.gz"\nbin = ["evil"]\n' |
        t_toml || return 1
    _rc=0
    t_belka __dc-rebuild > /dev/null 2> "$T/ext.err" || _rc=$?
    [ "$_rc" -ne 0 ] || {
        printf 'external con symlink absoluto deberia rechazarse\n' >&2
        return 1
    }
    grep -q 'enlaces inseguros' "$T/ext.err" || return 1

    T=$(t_sandbox)
    mkdir -p "$T/dist" "$T/build/evil-1.0/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$T/build/evil-1.0/bin/evil" || return 1
    chmod +x "$T/build/evil-1.0/bin/evil" || return 1
    ln -s /etc/passwd "$T/build/evil-1.0/bin/passwd" || return 1
    tar -czf "$T/dist/evil.tar.gz" -C "$T/build" evil-1.0 || return 1
    printf '[local]\nevil = "%s/dist/evil.tar.gz"\n' "$T" | t_toml || return 1
    _rc=0
    t_belka __dc-rebuild > /dev/null 2> "$T/loc.err" || _rc=$?
    [ "$_rc" -ne 0 ] || {
        printf 'local con symlink absoluto deberia rechazarse\n' >&2
        return 1
    }
    grep -q 'enlaces inseguros' "$T/loc.err" || return 1
}

# --------------------------------------------------------------------------

t_run test_parser_template
t_run test_embedded_parser
t_run test_embedded_template
t_run test_defaults
t_run test_custom_config
t_run test_parser_dotted_simple_key
t_run test_precedence
t_run test_invalid_configs
t_run test_missing_toml
t_run test_flag_errors
t_run test_lock_read_comments
t_run test_lock_missing
t_run test_lock_field_errors
t_run test_lock_write_sorted_atomic
t_run test_lock_prune_undeclared
t_run test_lock_repin_version
t_run test_lock_repin_url
t_run test_lock_hash_mismatch
t_run test_local_relative_message
t_run test_resolve_file_repo
t_run test_resolve_pin
t_run test_resolve_errors
t_run test_resolve_repo_order
t_run test_resolve_local
t_run test_resolve_local_override
t_run test_resolve_github_route
t_run test_resolve_github_master_fallback
t_run test_resolve_update_and_offline
t_run test_gen_commit_layout
t_run test_gen_activate_wrappers
t_run test_gen_foreign_command
t_run test_gen_replace_rollback
t_run test_gen_activate_failure_restores
t_run test_gen_prune
t_run test_gen_previous
t_run test_gen_errors
t_run test_gen_origin
t_run test_reject_absolute_symlink
# --------------------------------------------------------------------------
# 12) Paquetes de Arch ([arch], etapa A)
# --------------------------------------------------------------------------

test_arch_wrapper_gate() {
    T=$(t_sandbox)
    _dc=$T/dc
    _tree=$T/prefix/store/pkg/1.0/tree
    _deptree=$T/prefix/store/dep/1.0/tree
    mkdir -p "$_dc" "$_tree/usr/bin" "$_deptree/usr/lib" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_tree/usr/bin/pkg" || return 1
    printf 'lib\n' > "$_deptree/usr/lib/libdep.so" || return 1
    printf 'dep\tpkg\n' > "$_dc/arch.edges.tsv" || return 1
    printf 'pkg\t1.0\t%s\thttps://x/pkg\ttar\trepo\tdep\tUtility\tN\ttar\t-\t-\n' \
        "$SHA_A" > "$_dc/resolved.tsv" || return 1
    printf 'dep\t1.0\t%s\thttps://x/dep\ttar\trepo\t-\tUtility\tN\ttar\t-\t-\n' \
        "$SHA_A" >> "$_dc/resolved.tsv" || return 1
    T_DC_DIR=$_dc
    _stage=$(t_gen begin) || return 1
    t_gen add-link "$_stage" pkg "$_tree/usr/bin/pkg" || return 1
    # Un paquete que no es de [arch] no debe envolverse aunque haya aristas.
    [ -L "$_stage/bin/pkg" ] || return 1

    # El mismo paquete declarado como arch sí se envuelve con dependencias.
    printf 'pkg\t1.0\t%s\thttps://x/pkg\tarch\tarch:extra\tpkg\tUtility\tN\tarch\t-\t-\n' \
        "$SHA_A" > "$_dc/resolved.tsv" || return 1
    printf 'dep\t1.0\t%s\thttps://x/dep\tarch\tarch:extra\tdep\tUtility\tN\tarch\t-\t-\n' \
        "$SHA_A" >> "$_dc/resolved.tsv" || return 1
    _stage=$(t_gen begin) || return 1
    t_gen add-link "$_stage" pkg "$_tree/usr/bin/pkg" || return 1
    [ -f "$_stage/bin/pkg" ] && [ ! -L "$_stage/bin/pkg" ] || return 1
    t_line "$_stage/bin/pkg" \
        "LD_LIBRARY_PATH='$_deptree/usr/lib'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
    T_DC_DIR=''
}

test_arch_wrapper_env() {
    t_arch_can || return 0
    T=$(t_sandbox)

    _rsrc=$T/mirror/.build/envapp
    mkdir -p "$_rsrc/usr/share/glib-2.0/schemas" \
        "$_rsrc/usr/lib/qt6/plugins" "$_rsrc/usr/lib/qt/plugins" \
        "$_rsrc/usr/lib/qt5/plugins" "$_rsrc/usr/lib/girepository-1.0" ||
        return 1
    printf 'x\n' > "$_rsrc/usr/share/glib-2.0/schemas/README" ||
        return 1
    T_ARCH_DEPENDS='glibc,envdep' \
        t_arch_pkg "$T/mirror" extra envapp 1.0-1 envapp || return 1

    _dsrc=$T/mirror/.build/envdep
    mkdir -p "$_dsrc/usr/share/glib-2.0/schemas" \
        "$_dsrc/usr/lib/qt6/plugins" || return 1
    printf 'x\n' > "$_dsrc/usr/share/glib-2.0/schemas/README" ||
        return 1
    t_arch_lib "$T/mirror" extra envdep 1.0-1 'libenvdep.so' glibc ||
        return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "envapp",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    _root=$T/prefix/store/envapp/1.0-1/tree
    _dep=$T/prefix/store/envdep/1.0-1/tree
    _wrap=$T/prefix/current/bin/envapp
    [ -f "$_wrap" ] && [ ! -L "$_wrap" ] || return 1
    t_line "$_wrap" "LD_LIBRARY_PATH='$_dep/usr/lib'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
    grep -q "XDG_DATA_DIRS=.*$_root/usr/share:$_dep/usr/share" "$_wrap" ||
        return 1
    grep -q '${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}' "$_wrap" || return 1
    t_line "$_wrap" \
        "GSETTINGS_SCHEMA_DIR='$_root/usr/share/glib-2.0/schemas:$_dep/usr/share/glib-2.0/schemas'\${GSETTINGS_SCHEMA_DIR:+:\$GSETTINGS_SCHEMA_DIR}" ||
        return 1
    t_line "$_wrap" \
        "QT_PLUGIN_PATH='$_root/usr/lib/qt6/plugins:$_root/usr/lib/qt/plugins:$_root/usr/lib/qt5/plugins:$_dep/usr/lib/qt6/plugins'\${QT_PLUGIN_PATH:+:\$QT_PLUGIN_PATH}" ||
        return 1
    t_line "$_wrap" \
        "GI_TYPELIB_PATH='$_root/usr/lib/girepository-1.0'\${GI_TYPELIB_PATH:+:\$GI_TYPELIB_PATH}" ||
        return 1
    t_line "$_wrap" 'export GSETTINGS_SCHEMA_DIR' || return 1
    t_line "$_wrap" 'export QT_PLUGIN_PATH' || return 1
    t_line "$_wrap" 'export GI_TYPELIB_PATH' || return 1
}

test_arch_wrapper_own_libs_rpath() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/rpathapp
    mkdir -p "$_src/usr/bin" "$_src/usr/lib/rpathapp" \
        "$_src/usr/lib/gedit" "$_src/opt/rpathapp/plugins" \
        "$_src/usr/share/applications" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/rpathapp" || return 1
    chmod +x "$_src/usr/bin/rpathapp" || return 1
    printf 'lib\n' > "$_src/usr/lib/librpathapp.so" || return 1
    printf 'lib\n' > "$_src/usr/lib/rpathapp/librp.so" || return 1
    printf 'lib\n' > "$_src/usr/lib/gedit/libgedit-rp.so" || return 1
    printf 'plugin\n' > "$_src/opt/rpathapp/plugins/plugin.so" || return 1
    printf '[Desktop Entry]\nType=Application\nName=rpathapp\nExec=/usr/bin/rpathapp\n' \
        > "$_src/usr/share/applications/rpathapp.desktop" || return 1
    T_ARCH_PUBLISH_DEPENDS='glibc,librdep.so' \
        t_arch_publish "$T/mirror" extra rpathapp 1.0-1 "$_src" || return 1
    t_arch_lib "$T/mirror" extra rdep 2.0-1 'librdep.so' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "rpathapp",\n]\n' | t_toml || return 1

    T_READELF_RUNPATH='/usr/lib/gedit:/opt/rpathapp/plugins:/etc/ignored:/opt/absent' \
    T_READELF_RPATH='/usr/lib/rpathapp' \
        t_belka switch > /dev/null 2> "$T/err" || return 1
    _wrap=$T/prefix/current/bin/rpathapp
    [ -f "$_wrap" ] && [ ! -L "$_wrap" ] || return 1
    _tree=$T/prefix/store/rpathapp/1.0-1/tree
    _dep=$T/prefix/store/rdep/2.0-1/tree
    _libs="$_tree/usr/lib:$_tree/usr/lib/rpathapp:$_tree/usr/lib/gedit:$_tree/opt/rpathapp/plugins:$_dep/usr/lib"
    t_line "$_wrap" \
        "LD_LIBRARY_PATH='$_libs'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
    if grep -qF '/etc/ignored' "$_wrap" ||
       grep -qF "$_tree/opt/absent" "$_wrap"; then
        printf 'RPATH/RUNPATH fuera de /usr o /opt o inexistente no debe exportarse\n' >&2
        return 1
    fi
}

test_arch_xdg_data_fallback() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra xdgapp 1.0-1 xdgapp || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "xdgapp",\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2> "$T/err" || return 1
    _wrap=$T/prefix/current/bin/xdgapp
    _tree=$T/prefix/store/xdgapp/1.0-1/tree
    [ -f "$_wrap" ] && [ ! -L "$_wrap" ] || return 1
    grep -q "XDG_DATA_DIRS=.*$_tree/usr/share:/usr/local/share:/usr/share" \
        "$_wrap" || return 1
    printf '#!/bin/sh\nprintf "%%s\\n" "${XDG_DATA_DIRS-}"\n' \
        > "$_tree/usr/bin/xdgapp" || return 1
    chmod +x "$_tree/usr/bin/xdgapp" || return 1
    _out=$(env -u XDG_DATA_DIRS "$_wrap") || return 1
    case $_out in
        *"$_tree/usr/share:/usr/local/share:/usr/share") ;;
        *)
            printf 'sin XDG_DATA_DIRS debe incluir la base: %s\n' "$_out" >&2
            return 1
            ;;
    esac
    _out=$(env XDG_DATA_DIRS= "$_wrap") || return 1
    case $_out in
        *"$_tree/usr/share:/usr/local/share:/usr/share") ;;
        *)
            printf 'con XDG_DATA_DIRS vacía debe incluir la base: %s\n' "$_out" >&2
            return 1
            ;;
    esac
    _out=$(env XDG_DATA_DIRS=/personal/share "$_wrap") || return 1
    case $_out in
        *":/personal/share") ;;
        *)
            printf 'con XDG_DATA_DIRS definida debe conservarla: %s\n' "$_out" >&2
            return 1
            ;;
    esac
    case $_out in
        *:/usr/local/share:/usr/share*)
            printf 'no debe forzar la base si XDG_DATA_DIRS ya está definida: %s\n' \
                "$_out" >&2
            return 1
            ;;
    esac
}

test_arch_cache_generation() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/cachepkg
    mkdir -p "$_src/usr/share/glib-2.0/schemas" \
        "$_src/usr/share/mime/packages" || return 1
    printf '<schemalist/>\n' > \
        "$_src/usr/share/glib-2.0/schemas/org.test.cache.gschema.xml" ||
        return 1
    printf '<mime-info/>\n' > "$_src/usr/share/mime/packages/test.xml" ||
        return 1
    t_arch_pkg "$T/mirror" extra cachepkg 1.0-1 cachepkg || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "cachepkg",\n]\n' | t_toml || return 1
    t_arch_cache_stubs "$T/fakebin" "$T/tools.log" || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    _cache=$T/prefix/generations/1/arch-cache/cachepkg
    [ -f "$_cache/glib-2.0/schemas/gschemas.compiled" ] || return 1
    [ -f "$_cache/mime/mime.cache" ] || return 1
    [ -f "$_cache/mime/packages/test.xml" ] || return 1
    [ -f "$_cache/applications/mimeinfo.cache" ] || return 1
    [ -f "$_cache/applications/cachepkg.desktop" ] || return 1
    for _tool in glib-compile-schemas update-mime-database \
        update-desktop-database; do
        [ "$(grep -c "^$_tool " "$T/tools.log" 2>/dev/null)" -eq 1 ] ||
            return 1
    done
    if grep -q 'gtk-update-icon-cache' "$T/tools.log"; then
        printf 'no se debe usar gtk-update-icon-cache\n' >&2
        return 1
    fi
    _wrap=$T/prefix/generations/1/bin/cachepkg
    _tree=$T/prefix/store/cachepkg/1.0-1/tree
    t_line "$_wrap" \
        "GSETTINGS_SCHEMA_DIR='$T/prefix/current/arch-cache/cachepkg/glib-2.0/schemas'\${GSETTINGS_SCHEMA_DIR:+:\$GSETTINGS_SCHEMA_DIR}" ||
        return 1
    t_line "$_wrap" \
        "    XDG_DATA_DIRS='$T/prefix/current/arch-cache/cachepkg:$_tree/usr/share'\${XDG_DATA_DIRS:+:\$XDG_DATA_DIRS}" ||
        return 1
    t_line "$_wrap" \
        "    XDG_DATA_DIRS='$T/prefix/current/arch-cache/cachepkg:$_tree/usr/share:/usr/local/share:/usr/share'" ||
        return 1
    if grep -q 'glib-compile-schemas\|update-mime-database\|update-desktop-database' \
        "$_wrap"; then
        printf 'el wrapper no debe ejecutar herramientas de caché\n' >&2
        return 1
    fi
}

test_arch_cache_rebuild_dry_run() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/cachedry
    mkdir -p "$_src/usr/share/glib-2.0/schemas" || return 1
    printf '<schemalist/>\n' > \
        "$_src/usr/share/glib-2.0/schemas/org.test.dry.gschema.xml" ||
        return 1
    t_arch_pkg "$T/mirror" extra cachedry 1.0-1 cachedry || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "cachedry",\n]\n' | t_toml || return 1
    t_arch_cache_stubs "$T/fakebin" "$T/tools.log" || return 1

    t_belka rebuild --dry-run > /dev/null 2> "$T/err" || return 1
    if [ -e "$T/prefix/generations" ] || [ -s "$T/tools.log" ]; then
        printf 'dry-run no debe crear generaciones ni caché\n' >&2
        return 1
    fi
    t_belka rebuild > /dev/null 2> "$T/err" || return 1
    _cache=$T/prefix/generations/1/arch-cache/cachedry
    [ -f "$_cache/glib-2.0/schemas/gschemas.compiled" ] || return 1
    [ -f "$_cache/applications/mimeinfo.cache" ] || return 1
    [ ! -e "$T/prefix/current" ] || return 1
}

test_arch_cache_rollback() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/cacheroll
    mkdir -p "$_src/usr/share/glib-2.0/schemas" || return 1
    printf '<schemalist/>\n' > \
        "$_src/usr/share/glib-2.0/schemas/org.test.roll.gschema.xml" ||
        return 1
    t_arch_pkg "$T/mirror" extra cacheroll 1.0-1 cacheroll || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "cacheroll",\n]\n' | t_toml || return 1
    t_arch_cache_stubs "$T/fakebin" "$T/tools.log" || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -f "$T/prefix/generations/1/arch-cache/cacheroll/glib-2.0/schemas/gschemas.compiled" ] ||
        return 1

    t_arch_pkg "$T/mirror" extra cacheroll 2.0-1 cacheroll || return 1
    rm -rf "$T/mirror/.db/extra/cacheroll-1.0-1" || return 1
    t_arch_db "$T/mirror" extra || return 1
    t_belka update > /dev/null 2>&1 || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ "$(readlink "$T/prefix/current")" = generations/2 ] || return 1
    [ -f "$T/prefix/generations/2/arch-cache/cacheroll/glib-2.0/schemas/gschemas.compiled" ] ||
        return 1

    t_belka rollback > /dev/null 2>&1 || return 1
    [ "$(readlink "$T/prefix/current")" = generations/1 ] || return 1
    [ "$(cd "$T/prefix/current/arch-cache" && pwd -P)" = \
        "$(cd "$T/prefix/generations/1/arch-cache" && pwd -P)" ] || return 1
    [ -f "$T/prefix/current/arch-cache/cacheroll/glib-2.0/schemas/gschemas.compiled" ]
}

test_arch_cache_tool_failure() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/cachefail
    mkdir -p "$_src/usr/share/glib-2.0/schemas" || return 1
    printf '<schemalist/>\n' > \
        "$_src/usr/share/glib-2.0/schemas/org.test.fail.gschema.xml" ||
        return 1
    t_arch_pkg "$T/mirror" extra cachefail 1.0-1 cachefail || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "cachefail",\n]\n' | t_toml || return 1
    cat > "$T/fakebin/glib-compile-schemas" <<'EOF'
#!/bin/sh
exit 1
EOF
    chmod +x "$T/fakebin/glib-compile-schemas" || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    grep -q 'glib-compile-schemas falló' "$T/err" || return 1
    if [ -e "$T/prefix/generations/1/arch-cache/cachefail/glib-2.0" ]; then
        printf 'no debe quedar una caché de esquemas fallida\n' >&2
        return 1
    fi
    _tree=$T/prefix/store/cachefail/1.0-1/tree
    t_line "$T/prefix/generations/1/bin/cachefail" \
        "GSETTINGS_SCHEMA_DIR='$_tree/usr/share/glib-2.0/schemas'\${GSETTINGS_SCHEMA_DIR:+:\$GSETTINGS_SCHEMA_DIR}" ||
        return 1
}

test_arch_cache_tools_missing() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/cachemiss
    mkdir -p "$_src/usr/share/glib-2.0/schemas" \
        "$_src/usr/share/mime/packages" || return 1
    printf '<schemalist/>\n' > \
        "$_src/usr/share/glib-2.0/schemas/org.test.miss.gschema.xml" ||
        return 1
    printf '<mime-info/>\n' > "$_src/usr/share/mime/packages/miss.xml" ||
        return 1
    t_arch_pkg "$T/mirror" extra cachemiss 1.0-1 cachemiss || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "cachemiss",\n]\n' | t_toml || return 1
    t_arch_path_without_cache_tools "$T/path" || return 1

    T_PATH="$T/fakebin:$T/path" t_belka switch > /dev/null 2> "$T/err" ||
        return 1
    for _tool in glib-compile-schemas update-mime-database \
        update-desktop-database; do
        grep -q "no se encontró '$_tool'" "$T/err" || return 1
    done
    if [ -e "$T/prefix/generations/1/arch-cache" ]; then
        printf 'sin herramientas no debe quedar arch-cache\n' >&2
        return 1
    fi
    _wrap=$T/prefix/generations/1/bin/cachemiss
    _tree=$T/prefix/store/cachemiss/1.0-1/tree
    t_line "$_wrap" \
        "GSETTINGS_SCHEMA_DIR='$_tree/usr/share/glib-2.0/schemas'\${GSETTINGS_SCHEMA_DIR:+:\$GSETTINGS_SCHEMA_DIR}" ||
        return 1
    t_line "$_wrap" \
        "    XDG_DATA_DIRS='$_tree/usr/share'\${XDG_DATA_DIRS:+:\$XDG_DATA_DIRS}" ||
        return 1
}

test_arch_switch_basic() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1.0-1 foo bar || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "extra/foo",\n]\n' | t_toml || return 1

    t_belka switch > "$T/out" 2> "$T/err" || return 1
    _tree=$T/prefix/store/foo/1.0-1/tree
    [ -x "$_tree/usr/bin/foo" ] || return 1
    [ ! -e "$_tree/bin" ] || return 1
    [ ! -e "$_tree/.PKGINFO" ] || return 1
    [ -f "$T/prefix/generations/1/bin/bar" ] &&
        [ ! -L "$T/prefix/generations/1/bin/bar" ] || return 1
    grep -q "XDG_DATA_DIRS=.*$_tree/usr/share" \
        "$T/prefix/generations/1/bin/bar" || return 1
    grep -q '${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}' \
        "$T/prefix/generations/1/bin/bar" || return 1
    if grep -q '^LD_LIBRARY_PATH=\|^GSETTINGS_SCHEMA_DIR=\|^QT_PLUGIN_PATH=\|^GI_TYPELIB_PATH=' \
        "$T/prefix/generations/1/bin/bar"; then
        printf 'el wrapper no debe exportar variables sin directorios\n' >&2
        return 1
    fi
    [ -L "$T/prefix/bin/foo" ] || return 1
    _sha=$(t_sha "$T/mirror/extra/os/x86_64/foo-1.0-1-x86_64.pkg.tar.zst")
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'foo\t1.0-1\t%s\tfile://%s/mirror/extra/os/x86_64/foo-1.0-1-x86_64.pkg.tar.zst' "$_sha" "$T")" || return 1
    t_line "$T/state/foo/.origin" "$(printf 'kind\tarch')" || return 1
    t_line "$T/state/foo/.origin" "$(printf 'source\tarch:extra')" || return 1
    _desk=$T/prefix/generations/1/applications/belka-foo.desktop
    [ -f "$_desk" ] || return 1
    t_line "$_desk" "Exec=$T/prefix/bin/foo" || return 1
    t_line "$_desk" "Name=foo" || return 1
}

test_arch_fixed_version() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1.0-1 foo || return 1
    t_arch_pkg "$T/mirror" extra foo 2.0-1 foo || return 1
    t_arch_db "$T/mirror" extra || return 1
    {
        printf '[arch]\npackages = [\n  "extra/foo",\n]\n'
        printf '[arch.foo]\nversion = "1.0-1"\n'
    } | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -d "$T/prefix/store/foo/1.0-1/tree" ] || return 1
    if [ -e "$T/prefix/store/foo/2.0-1" ]; then
        printf 'no deberia instalarse la 2.0-1\n' >&2
        return 1
    fi

    {
        printf '[arch]\npackages = [\n  "extra/foo",\n]\n'
        printf '[arch.foo]\nversion = "9.9-1"\n'
    } | t_toml || return 1
    if t_belka __dc-rebuild > /dev/null 2> "$T/err"; then
        printf 'una version inexistente deberia fallar\n' >&2
        return 1
    fi
    grep -q 'no está en los repos de Arch' "$T/err"
}

test_arch_repo_auto() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra dummy 1.0-1 dummy || return 1
    t_arch_pkg "$T/mirror" core foo 1.0-1 foo || return 1
    t_arch_db "$T/mirror" extra || return 1
    t_arch_db "$T/mirror" core || return 1
    printf '[arch]\npackages = [\n  "foo",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -d "$T/prefix/store/foo/1.0-1/tree" ] || return 1
    t_line "$T/state/foo/.origin" "$(printf 'source\tarch:core')" || return 1
}

test_arch_unsupported_machine() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1.0-1 foo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "foo",\n]\n' | t_toml || return 1

    if T_UNAME_M=aarch64 t_belka switch > /dev/null 2> "$T/err"; then
        printf 'aarch64 deberia rechazarse\n' >&2
        return 1
    fi
    grep -q 'solo están disponibles para x86_64' "$T/err" || return 1
    [ ! -e "$T/prefix/store/foo" ]
}

test_arch_hash_mismatch() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1.0-1 foo || return 1
    _desc=$T/mirror/.db/extra/foo-1.0-1/desc
    _real=$(sed -n '/^%SHA256SUM%$/{n;p;}' "$_desc")
    sed "s/^$_real$/$SHA_A/" "$_desc" > "$_desc.tmp" && mv "$_desc.tmp" "$_desc" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "foo",\n]\n' | t_toml || return 1

    if t_belka __dc-rebuild > /dev/null 2> "$T/err"; then
        printf 'un sha256 que no coincide deberia fallar\n' >&2
        return 1
    fi
    grep -q 'sha256 no coincide' "$T/err" || return 1
    if [ -e "$T/prefix/store/foo/1.0-1/tree" ] || [ -e "$T/xdg/belka/belka.lock" ]; then
        printf 'no se deberia crear store ni lock si falla el sha\n' >&2
        return 1
    fi
}

test_arch_epoch() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra zlib 1:1.4-1 zlib || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "zlib",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/store/zlib/1_c1.4-1/tree/usr/bin/zlib" ] || return 1
    if find "$T/prefix" | grep -q ':'; then
        printf 'las rutas del store no pueden tener dos puntos\n' >&2
        return 1
    fi
    t_line "$T/xdg/belka/belka.lock" \
        "$(printf 'zlib\t1:1.4-1\t%s\tfile://%s/mirror/extra/os/x86_64/zlib-1:1.4-1-x86_64.pkg.tar.zst' "$(t_sha "$T/mirror/extra/os/x86_64/zlib-1:1.4-1-x86_64.pkg.tar.zst")" "$T")" || return 1
    t_line "$T/state/zlib/.origin" "$(printf 'version\t1:1.4-1')" || return 1

    # El lock reutiliza la version con epoch sin volver a normalizarla.
    t_belka __dc-rebuild > /dev/null 2>&1 || return 1
    [ "$(readlink "$T/prefix/current")" = generations/1 ] || return 1
}

test_arch_install_script_not_executed() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/inst
    mkdir -p "$_src/usr/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/inst" || return 1
    chmod +x "$_src/usr/bin/inst" || return 1
    printf '#!/bin/sh\ntouch "%s/marker"\n' "$T" > "$_src/.INSTALL" || return 1
    chmod +x "$_src/.INSTALL" || return 1
    mkdir -p "$T/mirror/extra/os/x86_64" || return 1
    tar -cf "$_src.tar" -C "$_src" . || return 1
    zstd -q -f "$_src.tar" \
        -o "$T/mirror/extra/os/x86_64/inst-1.0-1-x86_64.pkg.tar.zst" || return 1
    _sha=$(t_sha "$T/mirror/extra/os/x86_64/inst-1.0-1-x86_64.pkg.tar.zst")
    mkdir -p "$T/mirror/.db/extra/inst-1.0-1" || return 1
    {
        printf '%%FILENAME%%\ninst-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\ninst\n\n%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$_sha"
    } > "$T/mirror/.db/extra/inst-1.0-1/desc" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "inst",\n]\n' | t_toml || return 1

    t_belka __dc-rebuild > /dev/null 2> "$T/err" || return 1
    grep -q 'no ejecuta scripts de instalación' "$T/err" || return 1
    if [ -e "$T/marker" ]; then
        printf '.INSTALL no se debe ejecutar\n' >&2
        return 1
    fi
    [ ! -e "$T/prefix/store/inst/1.0-1/tree/.INSTALL" ]
}

test_arch_warnings_user_local() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/badpkg
    mkdir -p "$_src/usr/bin" "$_src/usr/lib/systemd/system" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/badpkg" || return 1
    chmod 4755 "$_src/usr/bin/badpkg" || return 1
    printf '[Unit]\nDescription=test\n' \
        > "$_src/usr/lib/systemd/system/badpkg.service" || return 1
    cat > "$_src/.INSTALL" <<'EOF'
post_install() {
    ldconfig
    update-mime-database usr/share/mime
    gtk-update-icon-cache -q usr/share/icons/hicolor
}
EOF
    chmod +x "$_src/.INSTALL" || return 1
    t_arch_publish "$T/mirror" extra badpkg 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "badpkg",\n]\n' | t_toml || return 1

    t_belka switch > "$T/out" 2> "$T/err" || return 1
    [ -d "$T/prefix/store/badpkg/1.0-1/tree" ] || return 1
    [ ! -e "$T/prefix/store/badpkg/1.0-1/tree/.INSTALL" ] || return 1
    _wf=$T/prefix/generations/1/meta/arch.warnings.tsv
    [ -f "$_wf" ] || return 1
    for _pat in 'setuid' 'unidades systemd' 'ldconfig' \
        'update-mime-database' 'gtk-update-icon-cache'; do
        grep -q "$_pat" "$_wf" || return 1
        grep -q "probablemente no funcione user-local:.*$_pat" "$T/err" ||
            return 1
    done
    if awk -F'\t' 'NF != 3 { bad = 1 } END { exit(bad ? 1 : 0) }' "$_wf"; then
        :
    else
        printf 'arch.warnings.tsv debe tener 3 columnas por linea\n' >&2
        return 1
    fi

    t_belka info badpkg > "$T/iout" 2> "$T/ierr" || return 1
    grep -q 'probablemente no funcione user-local:.*setuid' "$T/ierr" ||
        return 1
    t_belka info -j badpkg > "$T/ijson" 2> "$T/ijerr" || return 1
    grep -q '"warnings":\[".*setuid' "$T/ijson" || return 1

    # Un segundo switch reutiliza el store (no reextrae) y conserva avisos.
    t_belka switch > /dev/null 2> "$T/err2" || return 1
    _wf2=$T/prefix/generations/2/meta/arch.warnings.tsv
    [ -f "$_wf2" ] || return 1
    grep -q 'setuid' "$_wf2" || return 1
    grep -q 'probablemente no funcione user-local:.*setuid' "$T/err2" ||
        return 1
}

test_arch_warning_fixed_usr_share() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/fixshare
    mkdir -p "$_src/usr/bin" || return 1
    {
        printf '#!/bin/sh\n'
        printf 'cat /usr/share/fixshare/data.txt\n'
    } > "$_src/usr/bin/fixshare" || return 1
    chmod +x "$_src/usr/bin/fixshare" || return 1
    t_arch_publish "$T/mirror" extra fixshare 1.0-1 "$_src" || return 1
    _src=$T/mirror/.build/cleanapp
    mkdir -p "$_src/usr/bin" || return 1
    {
        printf '#!/bin/sh\n'
        printf 'cat /usr/share/otroapp/data.txt\n'
    } > "$_src/usr/bin/cleanapp" || return 1
    chmod +x "$_src/usr/bin/cleanapp" || return 1
    t_arch_publish "$T/mirror" extra cleanapp 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    {
        printf '[arch]\npackages = [\n  "fixshare",\n  "cleanapp",\n]\n'
    } | t_toml || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    _wf=$T/prefix/generations/1/meta/arch.warnings.tsv
    [ -f "$_wf" ] || return 1
    grep -qxF "$(printf 'fixshare\t1.0-1\tpuede usar rutas fijas en /usr/share; podría no funcionar fuera de Arch')" \
        "$_wf" || return 1
    if grep -q '^cleanapp' "$_wf"; then
        printf 'no debe avisar si la ruta no es la del paquete\n' >&2
        return 1
    fi
    grep -q 'fixshare: puede usar rutas fijas en /usr/share; podría no funcionar fuera de Arch' \
        "$T/err" || return 1
}

test_arch_unsafe_symlink_rejected() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/evil
    mkdir -p "$_src/usr/bin" || return 1
    ln -s ../../../../etc/passwd "$_src/usr/bin/evil" || return 1
    mkdir -p "$T/mirror/extra/os/x86_64" || return 1
    tar -cf "$_src.tar" -C "$_src" . || return 1
    zstd -q -f "$_src.tar" \
        -o "$T/mirror/extra/os/x86_64/evil-1.0-1-x86_64.pkg.tar.zst" || return 1
    _sha=$(t_sha "$T/mirror/extra/os/x86_64/evil-1.0-1-x86_64.pkg.tar.zst")
    mkdir -p "$T/mirror/.db/extra/evil-1.0-1" || return 1
    {
        printf '%%FILENAME%%\nevil-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\nevil\n\n%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$_sha"
    } > "$T/mirror/.db/extra/evil-1.0-1/desc" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "evil",\n]\n' | t_toml || return 1

    if t_belka __dc-rebuild > /dev/null 2> "$T/err"; then
        printf 'un enlace que escapa del paquete deberia rechazarse\n' >&2
        return 1
    fi
    grep -q 'enlaces inseguros' "$T/err" || return 1
    [ ! -e "$T/prefix/store/evil/1.0-1/tree" ]
}

test_arch_abs_symlink_internal() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/links
    mkdir -p "$_src/usr/lib" "$_src/usr/bin" || return 1
    printf 'lib\n' > "$_src/usr/lib/libfoo.so.1" || return 1
    ln -s /usr/lib/libfoo.so.1 "$_src/usr/lib/libfoo.so" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/links" || return 1
    chmod +x "$_src/usr/bin/links" || return 1
    t_arch_publish "$T/mirror" extra links 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "links",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    _tree=$T/prefix/store/links/1.0-1/tree
    [ "$(readlink "$_tree/usr/lib/libfoo.so")" = libfoo.so.1 ] || return 1
    [ -f "$_tree/usr/lib/libfoo.so" ] || return 1
    if [ -n "$(t_abs_links "$T/prefix")" ]; then
        printf 'quedaron enlaces absolutos en el store\n' >&2
        return 1
    fi
}

test_arch_abs_symlink_outside() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/alias
    mkdir -p "$_src/usr/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/alias" || return 1
    chmod +x "$_src/usr/bin/alias" || return 1
    ln -s /usr/bin/sh "$_src/usr/bin/shlink" || return 1
    t_arch_publish "$T/mirror" extra alias 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "alias",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    grep -q 'enlace absoluto sin destino' "$T/err" || return 1
    _tree=$T/prefix/store/alias/1.0-1/tree
    [ ! -e "$_tree/usr/bin/shlink" ] || [ ! -L "$_tree/usr/bin/shlink" ] || return 1
    [ -x "$T/prefix/current/bin/alias" ] || return 1
    [ -z "$(t_abs_links "$T/prefix")" ]
}

test_arch_link_traversal() {
    t_arch_can || return 0
    T=$(t_sandbox)
    # Relativo que escapa: se rechaza al inspeccionar el tar.
    _src=$T/mirror/.build/evilrel
    mkdir -p "$_src/usr/share" "$_src/usr/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/evilrel" || return 1
    chmod +x "$_src/usr/bin/evilrel" || return 1
    ln -s ../../../../etc "$_src/usr/share/esc" || return 1
    t_arch_publish "$T/mirror" extra evilrel 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "evilrel",\n]\n' | t_toml || return 1
    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'un enlace relativo que escapa deberia rechazarse\n' >&2
        return 1
    fi
    grep -q 'enlaces inseguros' "$T/err" || return 1

    # Absoluto a un directorio + archivo "a traves": no se escribe afuera.
    T=$(t_sandbox)
    _out=$T/outside
    mkdir -p "$_out" "$T/evil/a/usr/bin" "$T/evil/a/usr/share" \
        "$T/evil/b/usr/share/x" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$T/evil/a/usr/bin/evilabs" || return 1
    chmod +x "$T/evil/a/usr/bin/evilabs" || return 1
    ln -s "$_out" "$T/evil/a/usr/share/x" || return 1
    printf 'pwn\n' > "$T/evil/b/usr/share/x/pwn" || return 1
    mkdir -p "$T/mirror/extra/os/x86_64" || return 1
    tar -cf "$T/evil.tar" -C "$T/evil/a" . || return 1
    tar -rf "$T/evil.tar" -C "$T/evil/b" usr/share/x/pwn || return 1
    zstd -q -f "$T/evil.tar" \
        -o "$T/mirror/extra/os/x86_64/evilabs-1.0-1-x86_64.pkg.tar.zst" ||
        return 1
    _sha=$(t_sha "$T/mirror/extra/os/x86_64/evilabs-1.0-1-x86_64.pkg.tar.zst")
    mkdir -p "$T/mirror/.db/extra/evilabs-1.0-1" || return 1
    {
        printf '%%FILENAME%%\nevilabs-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\nevilabs\n\n%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$_sha"
    } > "$T/mirror/.db/extra/evilabs-1.0-1/desc" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "evilabs",\n]\n' | t_toml || return 1
    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'extraer a traves de un enlace absoluto deberia fallar\n' >&2
        return 1
    fi
    [ ! -e "$_out/pwn" ] || {
        printf 'se escribio fuera del arbol\n' >&2
        return 1
    }
    [ ! -e "$T/prefix/store/evilabs/1.0-1/tree" ]
}

test_arch_desktop_symlink_skipped() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/desklink
    _app=$_src/usr/share/applications
    _ico=$_src/usr/share/icons/hicolor/48x48/apps
    mkdir -p "$_src/usr/bin" "$_app" "$_ico" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/desklink" || return 1
    chmod +x "$_src/usr/bin/desklink" || return 1
    ln -s /etc/passwd "$_app/desklink.desktop" || return 1
    ln -s /etc/passwd "$_ico/desklink.png" || return 1
    t_arch_publish "$T/mirror" extra desklink 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "desklink",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    grep -q 'enlace absoluto sin destino' "$T/err" || return 1
    _tree=$T/prefix/store/desklink/1.0-1/tree
    if [ -e "$_tree/usr/share/applications/desklink.desktop" ] ||
       [ -L "$_tree/usr/share/applications/desklink.desktop" ]; then
        printf 'el .desktop externo no debe quedar en el store\n' >&2
        return 1
    fi
    [ ! -e "$T/prefix/current/applications/belka-desklink.desktop" ] || return 1
    if grep -R '^root:' "$T/prefix/generations" 2>/dev/null | grep -q .; then
        printf 'se copio contenido de /etc/passwd\n' >&2
        return 1
    fi
}

test_arch_gpg_auto_warns_once() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra aone 1.0-1 aone || return 1
    t_arch_pkg "$T/mirror" extra atwo 1.0-1 atwo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "aone",\n  "atwo",\n]\n' | t_toml || return 1

    # Sin llavero de Arch, auto avisa una sola vez y sigue con el sha256.
    t_belka switch > /dev/null 2> "$T/err" || return 1
    [ "$(grep -c 'no hay llavero de Arch' "$T/err")" -eq 1 ] || return 1
    [ -x "$T/prefix/current/bin/aone" ] || return 1
    [ -x "$T/prefix/current/bin/atwo" ]
}

test_arch_gpg_require_and_off() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra gv 1.0-1 gv || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "gv",\n]\n' | t_toml || return 1

    # =1 exige firma: sin .sig en el mirror falla y no deja lock ni store.
    if T_ARCH_VERIFY=1 t_belka switch > /dev/null 2> "$T/err"; then
        printf 'con BELKA_ARCH_VERIFY=1 deberia exigir la firma\n' >&2
        return 1
    fi
    grep -q 'no se pudo descargar la firma' "$T/err" || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1
    [ ! -e "$T/prefix/store/gv/1.0-1/tree" ] || return 1

    # =0 desactiva la verificacion y no avisa.
    T_ARCH_VERIFY=0 t_belka switch > /dev/null 2> "$T/err" || return 1
    if grep -q 'no hay llavero de Arch' "$T/err"; then
        printf 'con BELKA_ARCH_VERIFY=0 no deberia avisar\n' >&2
        return 1
    fi
    [ -x "$T/prefix/current/bin/gv" ]
}

test_arch_preflight_missing_lib() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1.0-1 foo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "foo",\n]\n' | t_toml || return 1

    if T_READELF_NEEDED='libbelka-missing.so' T_LDD_TRAP="$T/ldd-called" \
        t_belka __dc-rebuild --no-deps > /dev/null 2> "$T/err"; then
        printf 'con librerias faltantes y --no-deps rebuild deberia fallar\n' >&2
        return 1
    fi
    grep -q 'faltan librerías' "$T/err" || return 1
    if [ -e "$T/xdg/belka/belka.lock" ]; then
        printf 'no se deberia fijar el lock si falta una libreria\n' >&2
        return 1
    fi
    # El chequeo no puede usar ldd: ejecutaria el interprete del binario.
    if [ -e "$T/ldd-called" ]; then
        printf 'el preflight no debe ejecutar ldd\n' >&2
        return 1
    fi

    # --no-preflight omite la comprobacion y el paquete se instala.
    T_READELF_NEEDED='libbelka-missing.so' \
        t_belka __dc-rebuild --no-preflight > /dev/null 2>&1 || return 1
    [ -d "$T/prefix/store/foo/1.0-1/tree" ]
}

test_arch_preflight_glibc() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra gfoo 1.0-1 gfoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "gfoo",\n]\n' | t_toml || return 1

    _rc=0
    T_READELF_GLIBC=99.0 t_belka __dc-rebuild > /dev/null 2> "$T/err" ||
        _rc=$?
    if [ "$_rc" -ne 4 ]; then
        printf 'glibc insuficiente debe devolver BELKA_EX_INSTALL (4), dio %s\n' \
            "$_rc" >&2
        return 1
    fi
    grep -q 'requiere glibc >= 99.0' "$T/err" || return 1
    grep -q 'actualizá el sistema' "$T/err" || return 1
    grep -q 'AppImage/tarball' "$T/err" || return 1
    if grep -qi -e bubblewrap -e bwrap -e sandbox "$T/err"; then
        printf 'el error de glibc no debe sugerir bubblewrap/sandbox\n' >&2
        return 1
    fi
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_arch_add_rm() {
    T=$(t_sandbox)
    {
        printf '# comentario\npackages = [\n  "jq@1.7-1",\n]\n'
        printf '\n[arch]\n# mi seccion\npackages = [\n  # "ripgrep",\n]\n'
    } | t_toml || return 1
    _orig=$(t_sha "$T/xdg/belka/belka.toml")

    t_belka add --arch fd > /dev/null 2>&1 || return 1
    grep -qxF '  "fd",' "$T/xdg/belka/belka.toml" || return 1
    grep -q '^# comentario' "$T/xdg/belka/belka.toml" || return 1
    grep -q '^# mi seccion' "$T/xdg/belka/belka.toml" || return 1
    if [ "$(t_sha "$T/xdg/belka/belka.toml")" = "$_orig" ]; then
        printf 'add --arch deberia modificar el toml\n' >&2
        return 1
    fi

    t_belka rm --arch fd > /dev/null 2>&1 || return 1
    if grep -q '"fd"' "$T/xdg/belka/belka.toml"; then
        printf 'rm --arch deberia quitar fd\n' >&2
        return 1
    fi
    grep -qxF '  # "ripgrep",' "$T/xdg/belka/belka.toml" || return 1

    # Si [arch] existe pero sin packages, la lista se inserta al abrir seccion.
    {
        printf '[arch]\n# comentario\n\n[arch.ripgrep]\nversion = "14.1.1-1"\n'
    } | t_toml || return 1
    t_belka add --arch fd > /dev/null 2>&1 || return 1
    _sec=$(sed -n '/^\[arch\]$/,/^\[arch\.ripgrep\]$/p' \
        "$T/xdg/belka/belka.toml")
    [ -n "$_sec" ] || return 1
    printf '%s\n' "$_sec" | grep -qxF '  "fd",' || return 1
    # La lista no puede quedar dentro de [arch.ripgrep].
    printf '%s\n' "$_sec" | grep -q '^packages = \[' || return 1

    # repo/paquete y rm sin --arch (delega en [arch]).
    printf '[arch]\npackages = [\n  "extra/fd",\n]\n' | t_toml || return 1
    t_belka add --arch extra/ripgrep > /dev/null 2>&1 || return 1
    grep -qxF '  "extra/ripgrep",' "$T/xdg/belka/belka.toml" || return 1
    t_belka rm --arch extra/fd > /dev/null 2>&1 || return 1
    if grep -q 'extra/fd' "$T/xdg/belka/belka.toml"; then
        printf 'rm --arch extra/fd deberia quitarlo\n' >&2
        return 1
    fi
    t_belka rm ripgrep > /dev/null 2>&1 || return 1
    if grep -q 'ripgrep' "$T/xdg/belka/belka.toml"; then
        printf 'rm sin --arch deberia quitar la entrada [arch]\n' >&2
        return 1
    fi
    if t_belka add --arch aur/fd > /dev/null 2> "$T/err"; then
        printf 'un repo desconocido deberia rechazarse\n' >&2
        return 1
    fi
    grep -q 'repo de Arch invalido' "$T/err"
}

test_arch_name_collision() {
    T=$(t_sandbox)
    {
        printf 'packages = [\n  "jq@1.7-1",\n]\n'
        printf '\n[arch]\npackages = [\n  "jq",\n]\n'
    } | t_toml || return 1
    if t_belka __dc-dump > /dev/null 2> "$T/err"; then
        printf 'un nombre repetido entre packages y [arch] deberia fallar\n' >&2
        return 1
    fi
    grep -q 'está en \[arch\] y en packages' "$T/err"
}

test_arch_offline_reuse() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1.0-1 foo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "foo",\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    # Sin mirror, el lock y el store alcanzan para preparar otra generacion.
    rm -rf "$T/mirror"
    t_belka __dc-rebuild --offline > "$T/out" 2> "$T/err" || return 1
    [ "$(cat "$T/out")" = 2 ] || return 1
}

test_arch_no_bins() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/nobin
    mkdir -p "$_src/usr/share/doc/nobin" || return 1
    printf 'sin binarios\n' > "$_src/usr/share/doc/nobin/README" || return 1
    mkdir -p "$T/mirror/extra/os/x86_64" || return 1
    tar -cf "$_src.tar" -C "$_src" . || return 1
    zstd -q -f "$_src.tar" \
        -o "$T/mirror/extra/os/x86_64/nobin-1.0-1-x86_64.pkg.tar.zst" || return 1
    _sha=$(t_sha "$T/mirror/extra/os/x86_64/nobin-1.0-1-x86_64.pkg.tar.zst")
    mkdir -p "$T/mirror/.db/extra/nobin-1.0-1" || return 1
    {
        printf '%%FILENAME%%\nnobin-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\nnobin\n\n%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$_sha"
    } > "$T/mirror/.db/extra/nobin-1.0-1/desc" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "nobin",\n]\n' | t_toml || return 1

    if t_belka __dc-rebuild > /dev/null 2> "$T/err"; then
        printf 'un paquete sin ejecutables deberia fallar\n' >&2
        return 1
    fi
    grep -q 'no tiene ejecutables en usr/bin' "$T/err" || return 1
    [ -d "$T/prefix/store/nobin/1.0-1/tree/usr/share/doc/nobin" ]
}

# --- Etapa B: dependencias de [arch] ----------------------------------------

test_arch_deps_system_skipped() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libsys.so=1-64' \
        t_arch_pkg "$T/mirror" extra sysfoo 1.0-1 sysfoo || return 1
    t_arch_lib "$T/mirror" extra libsys 1.0-1 'libsys.so=1-64' \
        'libsub.so=1-64' || return 1
    t_arch_lib "$T/mirror" extra libsub 1.0-1 'libsub.so=1-64' glibc ||
        return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sysfoo",\n]\n' | t_toml || return 1

    T_LDCONFIG='libsys.so' t_belka switch > /dev/null 2>&1 || return 1
    [ -e "$T/prefix/current/bin/sysfoo" ] || return 1
    # Lo que ya tiene el sistema no se instala y no se sigue su arbol.
    if [ -d "$T/prefix/store/libsys" ] || [ -d "$T/prefix/store/libsub" ]; then
        printf 'no se debe instalar una dependencia que ya esta en el sistema\n' >&2
        return 1
    fi
    if grep -q '^libsys' "$T/xdg/belka/belka.lock"; then
        printf 'el lock no debe incluir dependencias del sistema\n' >&2
        return 1
    fi
    # Sin dependencias instaladas no hay LD_LIBRARY_PATH, pero el wrapper
    # exporta el entorno del paquete (su usr/share).
    [ -f "$T/prefix/current/bin/sysfoo" ] &&
        [ ! -L "$T/prefix/current/bin/sysfoo" ] || return 1
    if grep -q '^LD_LIBRARY_PATH=' "$T/prefix/current/bin/sysfoo"; then
        printf 'no debe exportar LD_LIBRARY_PATH sin deps instaladas\n' >&2
        return 1
    fi
}

test_arch_deps_versioned_provides() {
    t_arch_can || return 0
    # El sistema tiene libnettlish.so.8; el provide de Arch es 9-64. No alcanza.
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,nettlish' \
        t_arch_pkg "$T/mirror" extra vfoo 1.0-1 vfoo || return 1
    t_arch_lib "$T/mirror" extra nettlish 9.0-1 'libnettlish.so=9-64' \
        glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "vfoo",\n]\n' | t_toml || return 1
    T_LDCONFIG='libnettlish.so.8' t_belka switch > /dev/null 2>&1 || return 1
    [ -f "$T/prefix/store/nettlish/9.0-1/tree/usr/lib/libnettlish.so" ] ||
        return 1
    grep -q "^nettlish$(printf '\t')9.0-1" "$T/xdg/belka/belka.lock" ||
        return 1

    # Con el soname ABI exacto (.so.9) el sistema si satisface el provide.
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,nettlish' \
        t_arch_pkg "$T/mirror" extra vfoo 1.0-1 vfoo || return 1
    t_arch_lib "$T/mirror" extra nettlish 9.0-1 'libnettlish.so=9-64' \
        glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "vfoo",\n]\n' | t_toml || return 1
    T_LDCONFIG='libnettlish.so.9' t_belka switch > /dev/null 2>&1 || return 1
    if [ -d "$T/prefix/store/nettlish" ]; then
        printf 'el provides .so.9 no debe instalarse si el sistema lo tiene\n' >&2
        return 1
    fi
    [ -f "$T/prefix/current/bin/vfoo" ] &&
        [ ! -L "$T/prefix/current/bin/vfoo" ] || return 1
    if grep -q '^LD_LIBRARY_PATH=' "$T/prefix/current/bin/vfoo"; then
        printf 'no debe exportar LD_LIBRARY_PATH sin deps instaladas\n' >&2
        return 1
    fi
}

test_arch_deps_install_and_wrapper() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libbelkadep.so=1-64' \
        t_arch_pkg "$T/mirror" extra dfoo 1.0-1 dfoo || return 1
    t_arch_lib "$T/mirror" extra belkadep 2.0-1 \
        'libbelkadep.so=1-64' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "dfoo",\n]\n' | t_toml || return 1

    t_belka switch > "$T/out" 2> "$T/err" || return 1
    _dep_tree=$T/prefix/store/belkadep/2.0-1/tree
    [ -f "$_dep_tree/usr/lib/libbelkadep.so" ] || return 1
    grep -q "^belkadep$(printf '\t')2.0-1$(printf '\t')" \
        "$T/xdg/belka/belka.lock" || return 1
    grep -q 'dep de dfoo' "$T/out" || return 1
    [ -x "$T/prefix/current/bin/dfoo" ] || return 1
    if [ -L "$T/prefix/current/bin/dfoo" ]; then
        printf 'con dependencias el lanzador debe ser un wrapper\n' >&2
        return 1
    fi
    _link=$T/prefix/current/bin/dfoo
    _libdir=$_dep_tree/usr/lib
    _target=$T/prefix/store/dfoo/1.0-1/tree/usr/bin/dfoo
    [ "$(sed -n '1p' "$_link")" = '#!/bin/sh' ] || return 1
    t_line "$_link" "LD_LIBRARY_PATH='$_libdir'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
    [ "$(sed -n '3p' "$_link")" = 'export LD_LIBRARY_PATH' ] || return 1
    t_line "$_link" "exec '$_target' \"\$@\"" || return 1
}

test_arch_deps_chain() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,liba.so' \
        t_arch_pkg "$T/mirror" extra cfoo 1.0-1 cfoo || return 1
    t_arch_lib "$T/mirror" extra liba 1.1-1 'liba.so' 'libb.so' || return 1
    t_arch_lib "$T/mirror" extra libb 2.2-1 'libb.so' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "cfoo",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -f "$T/prefix/store/liba/1.1-1/tree/usr/lib/liba.so" ] || return 1
    [ -f "$T/prefix/store/libb/2.2-1/tree/usr/lib/libb.so" ] || return 1
    _dirs="$T/prefix/store/liba/1.1-1/tree/usr/lib:$T/prefix/store/libb/2.2-1/tree/usr/lib"
    _link=$T/prefix/current/bin/cfoo
    t_line "$_link" "LD_LIBRARY_PATH='$_dirs'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
}

test_arch_deps_exclusion_abort() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libGL.so.1' \
        t_arch_pkg "$T/mirror" extra xfoo 1.0-1 xfoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "xfoo",\n]\n' | t_toml || return 1

    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'una dependencia de exclusion faltante deberia abortar\n' >&2
        return 1
    fi
    grep -q 'lista de exclusión' "$T/err" || return 1
    grep -q 'es del sistema' "$T/err" || return 1
    grep -q '\[arch\] exclude' "$T/err" || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1
    [ ! -d "$T/prefix/store/xfoo" ]
}

test_arch_exclude_exact_names() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,gtksourceview4,qt6ct' \
        t_arch_pkg "$T/mirror" extra srcapp 1.0-1 srcapp || return 1
    t_arch_lib "$T/mirror" extra gtksourceview4 4.8.2-1 \
        'libgtksourceview-4.so=4-64' glibc || return 1
    t_arch_lib "$T/mirror" extra qt6ct 0.9-1 \
        'libqt6ct-common.so=0-64' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "srcapp",\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2> "$T/err" || return 1
    [ -f "$T/prefix/store/gtksourceview4/4.8.2-1/tree/usr/lib/libgtksourceview-4.so" ] ||
        return 1
    [ -f "$T/prefix/store/qt6ct/0.9-1/tree/usr/lib/libqt6ct-common.so" ] ||
        return 1

    # gtk3 sigue en la lista de exclusión y el error es accionable.
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,gtk3' \
        t_arch_pkg "$T/mirror" extra gtkapp 1.0-1 gtkapp || return 1
    t_arch_lib "$T/mirror" extra gtk3 3.24.52-1 \
        'libgtk-3.so=0-64' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "gtkapp",\n]\n' | t_toml || return 1
    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'gtk3 debe seguir en la lista de exclusión\n' >&2
        return 1
    fi
    grep -q 'gtk3' "$T/err" || return 1
    grep -q 'está en la lista de exclusión de \[arch\] (es del sistema)' \
        "$T/err" || return 1
    grep -q 'instalá gtk3 en el sistema' "$T/err" || return 1
    grep -q '\[arch\] exclude' "$T/err" || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_arch_deps_exclude_config() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libcustom.so.1' \
        t_arch_pkg "$T/mirror" extra yfoo 1.0-1 yfoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    {
        printf '[arch]\npackages = [\n  "yfoo",\n]\n'
        printf 'exclude = "   libcustom*    otromas  "\n'
    } | t_toml || return 1

    # El glob configurado entra en la lista de exclusión: falta y aborta.
    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'un glob de [arch] exclude deberia abortar si falta\n' >&2
        return 1
    fi
    grep -q 'libcustom.so.1' "$T/err" || return 1
    grep -q 'lista de exclusión' "$T/err" || return 1
    grep -q 'es del sistema' "$T/err" || return 1
    grep -q 'instalá' "$T/err" || return 1
    grep -q '\[arch\] exclude' "$T/err" || return 1

    # El parser expone la clave normalizada (espacios múltiples colapsados).
    t_belka __dc-dump | grep -qxF 'arch.exclude	libcustom* otromas' || return 1
}

test_arch_deps_limit_abort() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,liba.so,libb.so' \
        t_arch_pkg "$T/mirror" extra lfoo 1.0-1 lfoo || return 1
    t_arch_lib "$T/mirror" extra liba 1.0-1 'liba.so' glibc || return 1
    t_arch_lib "$T/mirror" extra libb 1.0-1 'libb.so' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "lfoo",\n]\n' | t_toml || return 1

    if T_ARCH_DEPS_MAX=1 t_belka switch > /dev/null 2> "$T/err"; then
        printf 'exceder el limite de dependencias deberia abortar\n' >&2
        return 1
    fi
    grep -q 'más de 1 dependencias' "$T/err" || return 1
    grep -q 'se traería:' "$T/err" || return 1
    # Aborta antes de descargar nada.
    [ ! -d "$T/prefix/store" ] || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_arch_deps_unresolved_warn_and_strict() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,belkaunres' \
        t_arch_pkg "$T/mirror" extra ufoo 1.0-1 ufoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "ufoo",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    grep -q 'Belka no instala intérpretes ni programas de Arch: belkaunres' \
        "$T/err" || return 1
    [ -f "$T/prefix/current/bin/ufoo" ] &&
        [ ! -L "$T/prefix/current/bin/ufoo" ] || return 1
    if grep -q '^LD_LIBRARY_PATH=' "$T/prefix/current/bin/ufoo"; then
        printf 'no debe exportar LD_LIBRARY_PATH sin deps instaladas\n' >&2
        return 1
    fi

    printf '[arch]\npackages = [\n  "ufoo",\n]\n[arch.ufoo]\ndeps = "strict"\n' |
        t_toml || return 1
    if t_belka switch > /dev/null 2> "$T/err2"; then
        printf 'con deps strict una dependencia no resuelta deberia abortar\n' >&2
        return 1
    fi
    grep -q 'dependencia no resuelta: belkaunres' "$T/err2" || return 1
}

test_arch_deps_prefer_system_false() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libsys.so' \
        t_arch_pkg "$T/mirror" extra pfoo 1.0-1 pfoo || return 1
    t_arch_lib "$T/mirror" extra pkgsys 3.0-1 'libsys.so' glibc || return 1
    t_arch_db "$T/mirror" extra || return 1
    {
        printf '[arch]\npackages = [\n  "pfoo",\n]\n'
        printf 'prefer_system = false\n'
    } | t_toml || return 1

    # Aunque el sistema tenga el soname, con false se instala desde Arch.
    T_LDCONFIG='libsys.so' t_belka switch > /dev/null 2>&1 || return 1
    [ -f "$T/prefix/store/pkgsys/3.0-1/tree/usr/lib/libsys.so" ] || return 1
    grep -q "^pkgsys$(printf '\t')3.0-1" "$T/xdg/belka/belka.lock" || return 1
    _link=$T/prefix/current/bin/pfoo
    [ -f "$_link" ] && [ ! -L "$_link" ] || return 1
    t_line "$_link" \
        "LD_LIBRARY_PATH='$T/prefix/store/pkgsys/3.0-1/tree/usr/lib'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
}

test_arch_deps_rm_orphan() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libbelkadep.so' \
        t_arch_pkg "$T/mirror" extra ofoo 1.0-1 ofoo || return 1
    t_arch_lib "$T/mirror" extra belkadep 2.0-1 'libbelkadep.so' glibc ||
        return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "ofoo",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    grep -q "^belkadep$(printf '\t')" "$T/xdg/belka/belka.lock" || return 1

    # Al quitar el unico paquete que la usaba, la dependencia sale de la
    # generacion y del lock; el store lo limpiara 'belka gc' (pendiente).
    printf '[arch]\npackages = [\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    if grep -q "^belkadep$(printf '\t')" "$T/xdg/belka/belka.lock"; then
        printf 'la dependencia huerfana debe salir del lock\n' >&2
        return 1
    fi
    [ ! -e "$T/prefix/current/bin/ofoo" ] || return 1
    [ -d "$T/prefix/store/belkadep/2.0-1/tree" ]
}

test_arch_deps_no_deps() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libbelkadep.so' \
        t_arch_pkg "$T/mirror" extra nfoo 1.0-1 nfoo || return 1
    t_arch_lib "$T/mirror" extra belkadep 2.0-1 'libbelkadep.so' glibc ||
        return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "nfoo",\n]\n' | t_toml || return 1

    t_belka switch --no-deps > /dev/null 2>&1 || return 1
    if [ -d "$T/prefix/store/belkadep" ]; then
        printf '%s\n' '--no-deps no debe instalar dependencias' >&2
        return 1
    fi
    if grep -q '^belkadep' "$T/xdg/belka/belka.lock"; then
        printf '%s\n' '--no-deps no debe fijar dependencias en el lock' >&2
        return 1
    fi
    [ -f "$T/prefix/current/bin/nfoo" ] &&
        [ ! -L "$T/prefix/current/bin/nfoo" ] || return 1
    if grep -q '^LD_LIBRARY_PATH=' "$T/prefix/current/bin/nfoo"; then
        printf '%s\n' '--no-deps no debe exportar LD_LIBRARY_PATH' >&2
        return 1
    fi
}

test_arch_update_diff_rollback() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra upd 1.0-1 upd || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "upd",\n]\n' | t_toml || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/upd" ] || return 1
    awk -F'\t' '$1 == "upd" { exit($2 == "1.0-1" ? 0 : 1) }' \
        "$T/xdg/belka/belka.lock" || return 1

    # El repo reemplaza la 1.0-1 por la 2.0-1.
    t_arch_pkg "$T/mirror" extra upd 2.0-1 upd || return 1
    rm -rf "$T/mirror/.db/extra/upd-1.0-1" || return 1
    t_arch_db "$T/mirror" extra || return 1

    t_belka update > "$T/out" 2>&1 || return 1
    grep -q 'upd' "$T/out" || return 1
    grep -q '1.0-1 -> 2.0-1' "$T/out" || return 1
    awk -F'\t' '$1 == "upd" { exit($2 == "2.0-1" ? 0 : 1) }' \
        "$T/xdg/belka/belka.lock" || return 1
    # update <nombre> tambien acepta paquetes de [arch].
    t_belka update upd > /dev/null 2>&1 || return 1

    t_belka diff > "$T/dout" 2>&1 || return 1
    grep -q '\[U\]' "$T/dout" || return 1
    grep -q '1.0-1 -> 2.0-1' "$T/dout" || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/store/upd/2.0-1/tree/usr/bin/upd" ] || return 1
    [ "$(readlink "$T/prefix/current")" = generations/2 ] || return 1

    t_belka rollback > /dev/null 2>&1 || return 1
    [ "$(readlink "$T/prefix/current")" = generations/1 ] || return 1
    [ -x "$T/prefix/current/bin/upd" ]
}

test_arch_rollback_epoch() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra foo 1:1.0-1 foo || return 1
    t_arch_db "$T/mirror" extra || return 1
    {
        printf '[arch]\npackages = [\n  "foo",\n]\n'
        printf '[arch.foo]\nversion = "1:1.0-1"\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1

    # El repo pasa a publicar solo la version nueva.
    t_arch_pkg "$T/mirror" extra foo 1:2.0-1 foo || return 1
    rm -rf "$T/mirror/.db/extra/foo-1:1.0-1"
    t_arch_db "$T/mirror" extra || return 1

    {
        printf '[arch]\npackages = [\n  "foo",\n]\n'
        printf '[arch.foo]\nversion = "1:2.0-1"\n'
    } | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    [ -d "$T/prefix/store/foo/1_c2.0-1/tree" ] || return 1
    [ "$(readlink "$T/prefix/current")" = generations/2 ] || return 1

    t_belka rollback > /dev/null 2>&1 || return 1
    [ "$(readlink "$T/prefix/current")" = generations/1 ] || return 1
    _wrap=$T/prefix/generations/1/bin/foo
    [ -f "$_wrap" ] && [ ! -L "$_wrap" ] || return 1
    t_line "$_wrap" \
        "exec '$T/prefix/store/foo/1_c1.0-1/tree/usr/bin/foo' \"\$@\""
}

test_arch_lock_stale_package() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra oldfoo 1.0-1 oldfoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "oldfoo",\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    _lock=$T/xdg/belka/belka.lock
    cp "$_lock" "$T/lock.orig" || return 1
    _gen=$(readlink "$T/prefix/current") || return 1

    # El repo reemplaza la version pineada por otra.
    t_arch_pkg "$T/mirror" extra oldfoo 2.0-1 oldfoo || return 1
    rm -rf "$T/mirror/.db/extra/oldfoo-1.0-1" || return 1
    t_arch_db "$T/mirror" extra || return 1

    # Borrar el cache no puede cambiar el resultado de diff.
    _rc1=0
    t_belka diff > "$T/d1o" 2> "$T/d1e" || _rc1=$?
    [ "$_rc1" -ne 0 ] || return 1
    rm -rf "$T/cache" || return 1
    _rc2=0
    t_belka diff > "$T/d2o" 2> "$T/d2e" || _rc2=$?
    [ "$_rc1" -eq "$_rc2" ] || return 1
    cmp -s "$T/d1e" "$T/d2e" || return 1

    for _wipe in 0 1; do
        if [ "$_wipe" -eq 1 ]; then rm -rf "$T/cache"; fi
        if t_belka switch > "$T/out" 2> "$T/err"; then
            printf 'un lock vencido deberia abortar (wipe=%s)\n' "$_wipe" >&2
            return 1
        fi
        grep -q 'solo conservan la versión actual' "$T/err" || return 1
        grep -q 'belka update oldfoo' "$T/err" || return 1
        cmp -s "$_lock" "$T/lock.orig" || {
            printf 'el lock no debe cambiar si el switch aborta\n' >&2
            return 1
        }
        [ "$(readlink "$T/prefix/current")" = "$_gen" ] || return 1
        [ -d "$T/prefix/store/oldfoo/1.0-1/tree" ] || return 1
        [ ! -e "$T/prefix/store/oldfoo/2.0-1" ] || return 1
    done
}

test_arch_lock_stale_sha() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra shafoo 1.0-1 shafoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "shafoo",\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    _lock=$T/xdg/belka/belka.lock
    cp "$_lock" "$T/lock.orig" || return 1

    # Misma version, contenido distinto: el sha del indice cambia.
    mkdir -p "$T/mirror/.build/shafoo/usr/share/shafoo" || return 1
    printf 'republicado\n' > "$T/mirror/.build/shafoo/usr/share/shafoo/nota" ||
        return 1
    t_arch_pkg "$T/mirror" extra shafoo 1.0-1 shafoo || return 1
    t_arch_db "$T/mirror" extra || return 1

    for _wipe in 0 1; do
        if [ "$_wipe" -eq 1 ]; then rm -rf "$T/cache"; fi
        if t_belka switch > "$T/out" 2> "$T/err"; then
            printf 'un sha cambiado deberia abortar (wipe=%s)\n' "$_wipe" >&2
            return 1
        fi
        grep -q 'sha256 del índice cambió' "$T/err" || return 1
        grep -q 'belka update shafoo' "$T/err" || return 1
        cmp -s "$_lock" "$T/lock.orig" || return 1
    done
}

test_arch_lock_stale_dep() {
    t_arch_can || return 0
    T=$(t_sandbox)
    T_ARCH_DEPENDS='glibc,libstale' \
        t_arch_pkg "$T/mirror" extra depfoo 1.0-1 depfoo || return 1
    t_arch_lib "$T/mirror" extra libstale 1.0-1 'libstale.so=1-64' glibc ||
        return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "depfoo",\n]\n' | t_toml || return 1
    t_belka switch > /dev/null 2>&1 || return 1
    grep -q "^libstale$(printf '\t')1.0-1" "$T/xdg/belka/belka.lock" ||
        return 1
    _lock=$T/xdg/belka/belka.lock
    cp "$_lock" "$T/lock.orig" || return 1
    _gen=$(readlink "$T/prefix/current") || return 1

    # La dependencia pineada desaparece del indice.
    t_arch_lib "$T/mirror" extra libstale 2.0-1 'libstale.so=2-64' glibc ||
        return 1
    rm -rf "$T/mirror/.db/extra/libstale-1.0-1" || return 1
    t_arch_db "$T/mirror" extra || return 1

    for _wipe in 0 1; do
        if [ "$_wipe" -eq 1 ]; then rm -rf "$T/cache"; fi
        if t_belka switch > "$T/out" 2> "$T/err"; then
            printf 'una dependencia vencida deberia abortar (wipe=%s)\n' \
                "$_wipe" >&2
            return 1
        fi
        grep -q 'solo conservan la versión actual' "$T/err" || return 1
        # El hint apunta al paquete declarado, no a la dependencia.
        grep -q 'belka update depfoo' "$T/err" || return 1
        cmp -s "$_lock" "$T/lock.orig" || return 1
        [ "$(readlink "$T/prefix/current")" = "$_gen" ] || return 1
        [ ! -e "$T/prefix/store/libstale/2.0-1" ] || return 1
    done
}

test_arch_hostile_index() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra hostok 1.0-1 hostok || return 1
    t_arch_lib "$T/mirror" extra libok 1.0-1 'libok.so' glibc || return 1

    # Paquete real cuyas dependencias traen comilla, espacio, $(...) y ';'.
    _src=$T/mirror/.build/hostdep
    mkdir -p "$_src/usr/bin" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/hostdep" || return 1
    chmod +x "$_src/usr/bin/hostdep" || return 1
    t_arch_publish "$T/mirror" extra hostdep 1.0-1 "$_src" || return 1
    _desc=$T/mirror/.db/extra/hostdep-1.0-1/desc
    {
        printf '%%DEPENDS%%\n%s\n\n' 'libok.so'
        printf '%%DEPENDS%%\n%s\n\n' "libx'; touch $T/pwn-dep; echo '"
        printf '%%DEPENDS%%\n%s\n\n' '$(touch $T/pwn-dep2)'
        printf '%%DEPENDS%%\n%s\n\n' 'liby so'
        printf '%%DEPENDS%%\n%s\n\n' 'libz;rm -rf /'
        printf '%%PROVIDES%%\n%s\n\n' 'libp.so=$(touch $T/pwn-pro)'
    } >> "$_desc" || return 1

    # Entradas con nombre, version o archivo hostiles: fila completa descartada.
    mkdir -p "$T/mirror/.db/extra/badname-1.0-1" || return 1
    {
        printf '%%FILENAME%%\nbadname-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\n%s\n\n' "badname'; touch $T/pwn-name; echo '"
        printf '%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$SHA_A"
        printf '%%DEPENDS%%\nglibc\n\n'
    } > "$T/mirror/.db/extra/badname-1.0-1/desc" || return 1
    mkdir -p "$T/mirror/.db/extra/badver-1.0-1" || return 1
    {
        printf '%%FILENAME%%\nbadver-1.0-1-x86_64.pkg.tar.zst\n\n'
        printf '%%NAME%%\nbadver\n\n'
        printf '%%VERSION%%\n1.0/../../x\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$SHA_A"
    } > "$T/mirror/.db/extra/badver-1.0-1/desc" || return 1
    mkdir -p "$T/mirror/.db/extra/badfn-1.0-1" || return 1
    _badfn='../$(touch '"$T"'/pwn-fn)-x86_64.pkg.tar.zst'
    {
        printf '%%FILENAME%%\n%s\n\n' "$_badfn"
        printf '%%NAME%%\nbadfn\n\n'
        printf '%%VERSION%%\n1.0-1\n\n'
        printf '%%SHA256SUM%%\n%s\n\n' "$SHA_A"
    } > "$T/mirror/.db/extra/badfn-1.0-1/desc" || return 1
    t_arch_db "$T/mirror" extra || return 1

    printf '[arch]\npackages = [\n  "hostok",\n  "hostdep",\n]\n' | t_toml ||
        return 1
    t_belka switch > "$T/out" 2> "$T/err" || return 1

    # Las dependencias hostiles nunca llegaron al indice ni al lanzador.
    if grep -q 'touch' "$T/cache/dc/arch/extra.tsv"; then
        printf 'el indice conserva datos hostiles\n' >&2
        return 1
    fi
    _link=$T/prefix/current/bin/hostdep
    [ -f "$_link" ] && [ ! -L "$_link" ] || return 1
    t_line "$_link" \
        "LD_LIBRARY_PATH='$T/prefix/store/libok/1.0-1/tree/usr/lib'\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}" ||
        return 1
    if grep -q "touch\|rm -rf\|pwn" "$_link"; then
        printf 'el lanzador conserva datos hostiles\n' >&2
        return 1
    fi
    [ -z "$(find "$T" -maxdepth 1 -name 'pwn-*' 2>/dev/null)" ] || return 1
    [ -z "$(find "$T/prefix" "$T/state" -name '*pwn*' 2>/dev/null)" ] ||
        return 1
    if grep -q "touch\|rm -rf" "$T/xdg/belka/belka.lock"; then
        printf 'el lock conserva datos hostiles\n' >&2
        return 1
    fi
    [ "$(ls "$T/prefix/store")" = "$(printf 'hostdep\nhostok\nlibok')" ] ||
        return 1

    # Las filas descartadas no existen para el resolvedor.
    for _bad in badname badver badfn; do
        printf '[arch]\npackages = [\n  "%s",\n]\n' "$_bad" | t_toml ||
            return 1
        if t_belka switch > /dev/null 2> "$T/err"; then
            printf 'la entrada hostil %s no deberia existir\n' "$_bad" >&2
            return 1
        fi
        grep -q 'no está en los repos oficiales de Arch' "$T/err" ||
            return 1
    done
    [ -z "$(find "$T" -maxdepth 1 -name 'pwn-*' 2>/dev/null)" ]
}

test_arch_size_info() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sizefoo 1.0-1 sizefoo || return 1
    {
        printf '%%CSIZE%%\n%s\n\n' 1048576
        printf '%%ISIZE%%\n%s\n\n' 2097152
    } >> "$T/mirror/.db/extra/sizefoo-1.0-1/desc" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sizefoo",\n]\n' | t_toml || return 1

    t_belka switch > "$T/out" 2> "$T/err" || return 1
    grep -q 'Descarga: 1.0 MB, instalado: 2.0 MB' "$T/out" || return 1

    # Con el store ya armado no se anuncia descarga.
    t_belka switch > "$T/out2" 2>&1 || return 1
    if grep -q 'Descarga:' "$T/out2"; then
        printf 'no deberia anunciar descarga sin descargar\n' >&2
        return 1
    fi
}

test_arch_db_retry() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra retfoo 1.0-1 retfoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "retfoo",\n]\n' | t_toml || return 1

    # cp que falla una vez para los .db y despues anda (el mirror es file://).
    {
        printf '#!/bin/sh\n'
        printf '_d=$(dirname "$0")\n'
        printf 'case "$*" in\n'
        printf '    *os/x86_64/*.db*)\n'
        printf '        [ -f "$_d/once" ] || { : > "$_d/once"; exit 1; }\n'
        printf '        ;;\n'
        printf 'esac\n'
        printf 'exec /bin/cp "$@"\n'
    } > "$T/fakebin/cp" || return 1
    chmod +x "$T/fakebin/cp" || return 1

    _t0=$(date +%s)
    t_belka switch > /dev/null 2> "$T/err" || return 1
    _t1=$(date +%s)
    [ $((_t1 - _t0)) -ge 2 ] || return 1
    [ -x "$T/prefix/current/bin/retfoo" ] || return 1

    # Si el .db nunca aparece, el mensaje sugiere reintentar o cambiar de mirror.
    rm -rf "$T/cache/dc/arch" "$T/fakebin/once" || return 1
    printf '#!/bin/sh\nexit 1\n' > "$T/fakebin/cp" || return 1
    chmod +x "$T/fakebin/cp" || return 1
    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'sin .db deberia fallar\n' >&2
        return 1
    fi
    grep -q 'el mirror puede estar sincronizando' "$T/err" || return 1
    grep -q 'BELKA_ARCH_MIRROR' "$T/err"
}

test_arch_download_hint() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra lostfoo 1.0-1 lostfoo || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "lostfoo",\n]\n' | t_toml || return 1
    rm -f "$T/mirror/extra/os/x86_64/lostfoo-1.0-1-x86_64.pkg.tar.zst" ||
        return 1

    if t_belka switch > /dev/null 2> "$T/err"; then
        printf 'un paquete ausente deberia fallar\n' >&2
        return 1
    fi
    grep -q 'el mirror puede estar sincronizando' "$T/err" || return 1
    grep -q 'BELKA_ARCH_MIRROR' "$T/err" || return 1
    [ ! -d "$T/prefix/store/lostfoo/1.0-1/tree" ] || return 1
    # Sin estado a medias: ni origen ni lock.
    [ ! -e "$T/state/lostfoo" ] || return 1
    [ ! -e "$T/xdg/belka/belka.lock" ]
}

test_arch_index_old_cache() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra oldcache 1.0-1 oldcache || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "oldcache",\n]\n' | t_toml || return 1

    # Cache de formato anterior (6 columnas, sin tamanos): se re-parsea el .db.
    mkdir -p "$T/cache/dc/arch" || return 1
    {
        printf 'oldcache\t1.0-1\toldcache-1.0-1-x86_64.pkg.tar.zst\t%s\tglibc\t\n' \
            "$SHA_A"
        printf 'coreplaceholder\t1.0-1\tx\t%s\t\t\n' "$SHA_A"
    } > "$T/cache/dc/arch/extra.tsv" || return 1
    cp "$T/cache/dc/arch/extra.tsv" "$T/cache/dc/arch/core.tsv" || return 1

    t_belka switch > /dev/null 2>&1 || return 1
    [ -x "$T/prefix/current/bin/oldcache" ] || return 1
    [ "$(awk -F'\t' '$1 == "oldcache" { print NF }' \
        "$T/cache/dc/arch/extra.tsv")" = 8 ] || return 1
}

test_arch_sym_defined_ok() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sok 1.0-1 sok || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sok",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libfake.so\n' > "$T/readelf/sok.needed" || return 1
    {
        printf 'U\tfake_init\n'
        printf 'U\tfake_other\n'
        printf 'UV\tfake_vers\tLIBFAKE_1\t2\n'
    } > "$T/readelf/sok.dynsyms" || return 1
    printf 'libfake.so\tLIBFAKE_1\t2\n' > "$T/readelf/sok.verneed" || return 1
    printf 'fake\n' > "$T/syslib/libfake.so" || return 1
    {
        printf 'D\tfake_init\n'
        printf 'DV\tfake_other\tLIBFAKE_1\n'
        printf 'DV\tfake_vers\tLIBFAKE_1\n'
    } > "$T/readelf/libfake.so.dynsyms" || return 1
    printf 'LIBFAKE_1\n' > "$T/readelf/libfake.so.verdef" || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    [ -x "$T/prefix/current/bin/sok" ] || return 1
    if grep -q 'no ofrece' "$T/err"; then
        printf 'todo definido no debe reportar faltantes\n' >&2
        return 1
    fi
}

test_arch_sym_missing_system_lib() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sb 1.0-1 sb || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sb",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libgtk-4.so.1\n' > "$T/readelf/sb.needed" || return 1
    {
        printf 'U\tgtk_old_symbol\n'
        printf 'U\tgtk_enum_list_item_get_value\n'
        printf 'U\tgtk_new_thing\n'
        printf 'U\tgtk_other_thing\n'
    } > "$T/readelf/sb.dynsyms" || return 1
    printf 'fake\n' > "$T/syslib/libgtk-4.so.1" || return 1
    printf 'D\tgtk_old_symbol\n' \
        > "$T/readelf/libgtk-4.so.1.dynsyms" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    if [ "$_rc" -ne 4 ]; then
        printf 'faltante de simbolo debe dar 4, dio %s\n' "$_rc" >&2
        return 1
    fi
    t_line "$T/err" ' * sb: la biblioteca del sistema libgtk-4.so.1 no ofrece 3 símbolos que el programa necesita (por ejemplo gtk_enum_list_item_get_value, gtk_new_thing, gtk_other_thing).' ||
        return 1
    t_line "$T/err" ' * Es probable que el sistema tenga una versión más vieja que la de Arch. Actualizá el sistema o instalá el programa desde otra fuente ([external] con su AppImage o tarball).' ||
        return 1
    t_line "$T/err" ' * Si creés que es un falso positivo, repetí con --no-preflight.' ||
        return 1
    if [ -e "$T/xdg/belka/belka.lock" ] || [ -e "$T/prefix/current" ]; then
        printf 'no se debe fijar lock ni activar si faltan simbolos\n' >&2
        return 1
    fi
}

test_arch_sym_missing_system_file() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sm 1.0-1 sm || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sm",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    {
        printf 'libadwaita-1.so.0\n'
        printf 'libgtk-4.so.1\n'
    } > "$T/readelf/sm.needed" || return 1
    {
        printf 'UV\tadw_dialog_new\tLIBADWAITA_1_0\t2\n'
        printf 'U\tgtk_old_thing\n'
        printf 'U\tgtk_more_missing\n'
        printf 'U\tgtk_new_missing\n'
    } > "$T/readelf/sm.dynsyms" || return 1
    printf 'libadwaita-1.so.0\tLIBADWAITA_1_0\t2\n' \
        > "$T/readelf/sm.verneed" || return 1
    printf 'fake\n' > "$T/syslib/libgtk-4.so.1" || return 1
    printf 'D\tgtk_old_thing\n' \
        > "$T/readelf/libgtk-4.so.1.dynsyms" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    if [ "$_rc" -ne 4 ]; then
        printf 'libreria ausente debe dar 4, dio %s\n' "$_rc" >&2
        return 1
    fi
    t_line "$T/err" ' * sm: falta libadwaita-1.so.0 en el sistema; es parte del toolkit y se toma del sistema.' ||
        return 1
    grep -q ' * sm: la biblioteca del sistema libgtk-4.so.1 no ofrece 2 símbolos que el programa necesita' "$T/err" ||
        return 1
    if grep -q 'libadwaita-1.so.0 no ofrece' "$T/err"; then
        printf 'una libreria ausente no debe reportarse como incompleta\n' >&2
        return 1
    fi
    t_line "$T/err" ' * Si creés que es un falso positivo, repetí con --no-preflight.' ||
        return 1
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1
}

test_arch_sym_weak_ignored() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sw 1.0-1 sw || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sw",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libweak.so\n' > "$T/readelf/sw.needed" || return 1
    {
        printf 'U\tweak_ok\n'
        printf 'UW\tweak_missing\n'
    } > "$T/readelf/sw.dynsyms" || return 1
    printf 'libweak.so\tWEAK_VER\t2\tWEAK\n' > "$T/readelf/sw.verneed" ||
        return 1
    printf 'fake\n' > "$T/syslib/libweak.so" || return 1
    printf 'D\tweak_ok\n' > "$T/readelf/libweak.so.dynsyms" || return 1
    printf 'STRONG_VER\n' > "$T/readelf/libweak.so.verdef" || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    [ -x "$T/prefix/current/bin/sw" ] || return 1
    if grep -q 'no ofrece\|weak_missing\|WEAK_VER' "$T/err"; then
        printf 'un simbolo o version debil ausente se debe ignorar\n' >&2
        return 1
    fi
}

test_arch_sym_missing_version() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sv 1.0-1 sv || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sv",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libstdcxxfake.so.6\n' > "$T/readelf/sv.needed" || return 1
    printf 'U\tfoo_ok\n' > "$T/readelf/sv.dynsyms" || return 1
    printf 'libstdcxxfake.so.6\tGLIBCXX_3.4.32\t2\n' \
        > "$T/readelf/sv.verneed" || return 1
    printf 'fake\n' > "$T/syslib/libstdcxxfake.so.6" || return 1
    printf 'D\tfoo_ok\n' \
        > "$T/readelf/libstdcxxfake.so.6.dynsyms" || return 1
    printf 'GLIBCXX_3.4.30\n' \
        > "$T/readelf/libstdcxxfake.so.6.verdef" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    if [ "$_rc" -ne 4 ]; then
        printf 'version faltante debe dar 4, dio %s\n' "$_rc" >&2
        return 1
    fi
    t_line "$T/err" ' * sv: la biblioteca del sistema libstdcxxfake.so.6 no ofrece la versión GLIBCXX_3.4.32 que el programa necesita.' ||
        return 1
    t_line "$T/err" ' * Es probable que el sistema tenga una versión más vieja que la de Arch. Actualizá el sistema o instalá el programa desde otra fuente ([external] con su AppImage o tarball).' ||
        return 1
    [ ! -e "$T/xdg/belka/belka.lock" ] || return 1
}

test_arch_sym_own_and_dep_lib() {
    t_arch_can || return 0
    T=$(t_sandbox)
    _src=$T/mirror/.build/ownp
    mkdir -p "$_src/usr/bin" "$_src/usr/lib" \
        "$_src/usr/share/applications" || return 1
    printf '#!/bin/sh\nexit 0\n' > "$_src/usr/bin/ownp" || return 1
    chmod +x "$_src/usr/bin/ownp" || return 1
    printf 'lib\n' > "$_src/usr/lib/libown.so" || return 1
    printf '[Desktop Entry]\nType=Application\nName=ownp\nExec=/usr/bin/ownp\n' \
        > "$_src/usr/share/applications/ownp.desktop" || return 1
    t_arch_publish "$T/mirror" extra ownp 1.0-1 "$_src" || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "ownp",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libown.so\n' > "$T/readelf/ownp.needed" || return 1
    printf 'U\town_missing\n' > "$T/readelf/ownp.dynsyms" || return 1
    printf 'D\town_present\n' > "$T/readelf/libown.so.dynsyms" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    if [ "$_rc" -ne 4 ]; then
        printf 'faltante en libreria propia debe dar 4, dio %s\n' "$_rc" >&2
        return 1
    fi
    t_line "$T/err" ' * ownp: la biblioteca de Arch libown.so no ofrece 1 símbolo que el programa necesita (por ejemplo own_missing).' ||
        return 1

    # Dependencia Arch: el mismo caso con libdep.so en un paquete dep.
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra depp 1.0-1 depp || return 1
    t_arch_lib "$T/mirror" extra libdep 1.0-1 'libdep.so=1-64' glibc ||
        return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "depp",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libdep.so\n' > "$T/readelf/depp.needed" || return 1
    {
        printf 'U\tdep_present\n'
        printf 'U\tdep_missing\n'
    } > "$T/readelf/depp.dynsyms" || return 1
    printf 'D\tdep_present\n' > "$T/readelf/libdep.so.dynsyms" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    if [ "$_rc" -ne 4 ]; then
        printf 'faltante en libreria dependencia debe dar 4, dio %s\n' "$_rc" >&2
        return 1
    fi
    t_line "$T/err" ' * depp: la biblioteca de Arch libdep.so no ofrece 1 símbolo que el programa necesita (por ejemplo dep_missing).' ||
        return 1
}

test_arch_sym_readelf_missing() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra nr 1.0-1 nr || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "nr",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libnr.so\n' > "$T/readelf/nr.needed" || return 1
    printf 'U\tnr_missing\n' > "$T/readelf/nr.dynsyms" || return 1
    printf 'fake\n' > "$T/syslib/libnr.so" || return 1
    printf 'D\tnr_other\n' > "$T/readelf/libnr.so.dynsyms" || return 1
    _oldpath=$PATH
    PATH="$T/fakebin:$PATH"
    t_arch_path_without_cache_tools "$T/path" || {
        PATH=$_oldpath
        return 1
    }
    PATH=$_oldpath
    rm -f "$T/path/readelf" || return 1

    _rc=0
    T_PATH="$T/path" t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    if [ "$_rc" -ne 0 ]; then
        printf 'sin readelf debe continuar, dio %s\n' "$_rc" >&2
        return 1
    fi
    grep -q 'readelf no está disponible' "$T/err" || return 1
    if grep -q 'no ofrece' "$T/err"; then
        printf 'sin readelf no debe verificar simbolos\n' >&2
        return 1
    fi
    [ -x "$T/prefix/current/bin/nr" ]
}

test_arch_sym_skip_modes() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sk 1.0-1 sk || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sk",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libsk.so\n' > "$T/readelf/sk.needed" || return 1
    printf 'U\tsk_missing\n' > "$T/readelf/sk.dynsyms" || return 1
    printf 'fake\n' > "$T/syslib/libsk.so" || return 1
    printf 'D\tsk_other\n' > "$T/readelf/libsk.so.dynsyms" || return 1

    t_belka switch --no-preflight > /dev/null 2> "$T/err" || return 1
    [ -e "$T/xdg/belka/belka.lock" ] || return 1
    if grep -q 'no ofrece\|falso positivo' "$T/err"; then return 1; fi

    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sk 1.0-1 sk || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sk",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libsk.so\n' > "$T/readelf/sk.needed" || return 1
    printf 'U\tsk_missing\n' > "$T/readelf/sk.dynsyms" || return 1
    printf 'fake\n' > "$T/syslib/libsk.so" || return 1
    printf 'D\tsk_other\n' > "$T/readelf/libsk.so.dynsyms" || return 1

    t_belka __dc-rebuild --no-deps > /dev/null 2> "$T/err" || return 1
    [ -e "$T/xdg/belka/belka.lock" ] || return 1
    if grep -q 'no ofrece' "$T/err"; then return 1; fi

    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sk 1.0-1 sk || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sk",\n]\n[arch.sk]\ndeps = "none"\n' |
        t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libsk.so\n' > "$T/readelf/sk.needed" || return 1
    printf 'U\tsk_missing\n' > "$T/readelf/sk.dynsyms" || return 1
    printf 'fake\n' > "$T/syslib/libsk.so" || return 1
    printf 'D\tsk_other\n' > "$T/readelf/libsk.so.dynsyms" || return 1

    t_belka __dc-rebuild > /dev/null 2> "$T/err" || return 1
    [ -e "$T/xdg/belka/belka.lock" ] || return 1
    if grep -q 'no ofrece' "$T/err"; then return 1; fi
}

test_arch_sym_unresolved_warning() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra su 1.0-1 su || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "su",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    {
        printf 'libuno.so\n'
        printf 'libdos.so\n'
    } > "$T/readelf/su.needed" || return 1
    {
        printf 'U\talpha_missing\n'
        printf 'U\tbeta_missing\n'
    } > "$T/readelf/su.dynsyms" || return 1
    # Los archivos existen pero readelf no devuelve simbolos ni versiones.
    printf 'fake\n' > "$T/syslib/libuno.so" || return 1
    printf 'fake\n' > "$T/syslib/libdos.so" || return 1

    t_belka switch > /dev/null 2> "$T/err" || return 1
    [ -e "$T/xdg/belka/belka.lock" ] || return 1
    t_line "$T/err" ' * no se pudo verificar 2 símbolos de su (librerías sin resolver: libdos.so libuno.so)' ||
        return 1
    [ "$(grep -c 'no se pudo verificar' "$T/err")" -eq 1 ] || return 1
    if grep -q 'no ofrece\|falso positivo' "$T/err"; then
        printf 'sin faltantes confirmados no debe abortar ni reportar simbolos\n' >&2
        return 1
    fi
}

test_arch_sym_cache() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra sc 1.0-1 sc || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "sc",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libsc.so\n' > "$T/readelf/sc.needed" || return 1
    printf 'U\tsc_missing\n' > "$T/readelf/sc.dynsyms" || return 1
    printf 'libsc.so\tSC_1\t2\n' > "$T/readelf/sc.verneed" || return 1
    printf 'fake\n' > "$T/syslib/libsc.so" || return 1
    printf 'D\tsc_other\n' > "$T/readelf/libsc.so.dynsyms" || return 1
    printf 'SC_1\n' > "$T/readelf/libsc.so.verdef" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err1" || _rc=$?
    [ "$_rc" -eq 4 ] || return 1
    [ -n "$(find "$T/cache/dc/arch/syms" -type f -name '*.def' -print 2>/dev/null)" ] ||
        return 1
    [ -n "$(find "$T/cache/dc/arch/syms" -type f -name '*.ver' -print 2>/dev/null)" ] ||
        return 1
    grep -E 'no ofrece|Es probable' "$T/err1" > "$T/msg1" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err2" || _rc=$?
    [ "$_rc" -eq 4 ] || return 1
    grep -E 'no ofrece|Es probable' "$T/err2" > "$T/msg2" || return 1
    cmp -s "$T/msg1" "$T/msg2" || return 1

    rm -rf "$T/cache/dc/arch/syms" || return 1
    _rc=0
    t_belka switch > /dev/null 2> "$T/err3" || _rc=$?
    [ "$_rc" -eq 4 ] || return 1
    grep -E 'no ofrece|Es probable' "$T/err3" > "$T/msg3" || return 1
    cmp -s "$T/msg1" "$T/msg3" || return 1
    [ -n "$(find "$T/cache/dc/arch/syms" -type f -print 2>/dev/null)" ] ||
        return 1
}

test_arch_sym_hostile_names() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra hs 1.0-1 hs || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "hs",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libhs.so\n' > "$T/readelf/hs.needed" || return 1
    _s1='bad"double'
    _s2="bad'single"
    _s3='$(touch '"$T"'/pwned_cmd)'
    _s4='semi;touch '"$T"'/pwned_semi'
    _s5='with space'
    {
        printf 'U\t%s\n' "$_s1"
        printf 'U\t%s\n' "$_s2"
        printf 'U\t%s\n' "$_s3"
        printf 'U\t%s\n' "$_s4"
        printf 'U\t%s\n' "$_s5"
    } > "$T/readelf/hs.dynsyms" || return 1
    printf 'fake\n' > "$T/syslib/libhs.so" || return 1
    printf 'D\ths_other\n' > "$T/readelf/libhs.so.dynsyms" || return 1

    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    [ "$_rc" -eq 4 ] || return 1
    [ ! -e "$T/pwned_cmd" ] || return 1
    [ ! -e "$T/pwned_semi" ] || return 1
    grep -q 'no ofrece 5 símbolos' "$T/err" || return 1
    if find "$T" -print 2>/dev/null | grep -q 'pwned_\|with space\|bad"'; then
        printf 'un nombre de simbolo hostil llego a una ruta\n' >&2
        return 1
    fi
}

test_arch_sym_large() {
    t_arch_can || return 0
    T=$(t_sandbox)
    t_arch_pkg "$T/mirror" extra big 1.0-1 big || return 1
    t_arch_db "$T/mirror" extra || return 1
    printf '[arch]\npackages = [\n  "big",\n]\n' | t_toml || return 1
    mkdir -p "$T/readelf" || return 1
    printf 'libbig.so\n' > "$T/readelf/big.needed" || return 1
    printf 'fake\n' > "$T/syslib/libbig.so" || return 1
    awk 'BEGIN {
        for (i = 1; i <= 19999; i++) printf "U\tsym%05d\n", i
        printf "U\tzzz_missing\n"
    }' > "$T/readelf/big.dynsyms" || return 1
    awk 'BEGIN {
        for (i = 1; i <= 19999; i++) printf "D\tsym%05d\n", i
        printf "D\tzzz_known\n"
    }' > "$T/readelf/libbig.so.dynsyms" || return 1

    _t0=$(date +%s)
    _rc=0
    t_belka switch > /dev/null 2> "$T/err" || _rc=$?
    _t1=$(date +%s)
    [ "$_rc" -eq 4 ] || return 1
    grep -q 'no ofrece 1 símbolo' "$T/err" || return 1
    grep -q 'zzz_missing' "$T/err" || return 1
    _el=$((_t1 - _t0))
    if [ "$_el" -gt 60 ]; then
        printf 'el caso de 20000 simbolos tardo %s s\n' "$_el" >&2
        return 1
    fi
}

t_run test_rebuild_tar
t_run test_rebuild_appimage_local
t_run test_rebuild_dry_run
t_run test_rebuild_update
t_run test_rebuild_prune_undeclared
t_run test_rebuild_hash_mismatch
t_run test_rebuild_external
t_run test_rebuild_external_at_version
t_run test_blob_reuses_legacy_cache
t_run test_rebuild_external_update
t_run test_asset_pick_real_release
t_run test_asset_pick_real_tiebreaks
t_run test_asset_pick_musl_prefers_musl
t_run test_asset_pick_compression_tiebreak
t_run test_asset_pick_tie_still_aborts
t_run test_asset_pick_ignores_uninstallable
t_run test_diff_no_changes
t_run test_diff_changes
t_run test_diff_prune
t_run test_switch_desktop
t_run test_switch_keeps_previous_desktop
t_run test_switch_migration
t_run test_switch_foreign_conflict
t_run test_switch_prune
t_run test_upgrade_refreshes_index
t_run test_switch_prune_imported_uninstalls
t_run test_install_remove_sync_toml
t_run test_switch_generation_prune
t_run test_switch_dry_run
t_run test_rollback_generation
t_run test_add_declarative
t_run test_add_rm_single_line_rejected
t_run test_rm_external_local
t_run test_add_then_switch
t_run test_add_without_toml_is_imperative
t_run test_update_declarative
t_run test_import_generation
t_run test_import_external_ordering
t_run test_import_local_path
t_run test_import_local_missing_cache
t_run test_import_repo_membership
t_run test_import_local_store_by_name
t_run test_import_local_dir_tree
t_run test_import_sanitize_name
t_run test_local_missing_uses_store
t_run test_local_missing_uses_cache
t_run test_import_manifest_bin_field
t_run test_rebuild_exec_mismatch_pick_tree_bin
t_run test_rebuild_broken_pkg_continues_and_uses_ui_err
t_run test_update_lock_only_no_downloads_and_repin
t_run test_ui_color_and_pipe
t_run test_list_declarative_only
t_run test_info_verify_declarative
t_run test_moz_launcher_declarative
t_run test_moz_launcher_imperative
t_run test_install_plain_tar
t_run test_ui_streams_quiet_and_json
t_run test_ui_shared_column_format
t_run test_unknown_subcommand_and_help
t_run test_switch_without_prefix_env_preserves_keep_count
t_run test_arch_wrapper_gate
t_run test_arch_wrapper_env
t_run test_arch_wrapper_own_libs_rpath
t_run test_arch_xdg_data_fallback
t_run test_arch_cache_generation
t_run test_arch_cache_rebuild_dry_run
t_run test_arch_cache_rollback
t_run test_arch_cache_tool_failure
t_run test_arch_cache_tools_missing
t_run test_arch_switch_basic
t_run test_arch_fixed_version
t_run test_arch_repo_auto
t_run test_arch_unsupported_machine
t_run test_arch_hash_mismatch
t_run test_arch_epoch
t_run test_arch_install_script_not_executed
t_run test_arch_warnings_user_local
t_run test_arch_warning_fixed_usr_share
t_run test_arch_unsafe_symlink_rejected
t_run test_arch_abs_symlink_internal
t_run test_arch_abs_symlink_outside
t_run test_arch_link_traversal
t_run test_arch_desktop_symlink_skipped
t_run test_arch_gpg_auto_warns_once
t_run test_arch_gpg_require_and_off
t_run test_arch_preflight_missing_lib
t_run test_arch_preflight_glibc
t_run test_arch_add_rm
t_run test_arch_name_collision
t_run test_arch_offline_reuse
t_run test_arch_no_bins
t_run test_arch_deps_system_skipped
t_run test_arch_deps_versioned_provides
t_run test_arch_deps_install_and_wrapper
t_run test_arch_deps_chain
t_run test_arch_deps_exclusion_abort
t_run test_arch_exclude_exact_names
t_run test_arch_deps_exclude_config
t_run test_arch_deps_limit_abort
t_run test_arch_deps_unresolved_warn_and_strict
t_run test_arch_deps_prefer_system_false
t_run test_arch_deps_rm_orphan
t_run test_arch_deps_no_deps
t_run test_arch_update_diff_rollback
t_run test_arch_rollback_epoch
t_run test_arch_lock_stale_package
t_run test_arch_lock_stale_sha
t_run test_arch_lock_stale_dep
t_run test_arch_hostile_index
t_run test_arch_size_info
t_run test_arch_db_retry
t_run test_arch_download_hint
t_run test_arch_index_old_cache
t_run test_arch_sym_defined_ok
t_run test_arch_sym_missing_system_lib
t_run test_arch_sym_missing_system_file
t_run test_arch_sym_weak_ignored
t_run test_arch_sym_missing_version
t_run test_arch_sym_own_and_dep_lib
t_run test_arch_sym_readelf_missing
t_run test_arch_sym_skip_modes
t_run test_arch_sym_unresolved_warning
t_run test_arch_sym_cache
t_run test_arch_sym_hostile_names
t_run test_arch_sym_large

printf '\n%d tests, %d fallidos (%s)\n' "$TESTS_RUN" "$TESTS_FAIL" "$BELKA_SH"
[ "$TESTS_FAIL" -eq 0 ]

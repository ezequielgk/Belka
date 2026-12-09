#!/bin/sh
set -eu
export LC_ALL=C

die() { printf '%s\n' "$*" >&2; exit 1; }

SCRIPT_DIR=$(dirname "$0")
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/.." && pwd)
BELKA_BIN="$REPO_ROOT/bin/belka"

for t in sh gcc tar sha256sum awk mktemp env readelf grep; do
    command -v "$t" >/dev/null 2>&1 || die "herramienta requerida no encontrada: $t"
done
[ -r "$BELKA_BIN" ] || die "no se encuentra Belka: $BELKA_BIN"

SANDBOX=$(mktemp -d "${TMPDIR:-/tmp}/check-lfs.XXXXXX")
trap 'rm -rf "$SANDBOX"' 0
trap 'exit 1' HUP INT TERM

PREFIX="$SANDBOX/prefix"
STATE="$SANDBOX/state"
CACHE="$SANDBOX/cache"
TMP="$SANDBOX/tmp"
HOME_DIR="$SANDBOX/home"
XDG="$HOME_DIR/.config"
TOML="$SANDBOX/belka.toml"
FIX="$SANDBOX/fix"

mkdir -p "$PREFIX" "$STATE" "$CACHE" "$TMP" "$HOME_DIR" "$XDG" "$FIX"
HOST_PATH="$PATH"

run_belka() {
    env -i \
        PATH="$HOST_PATH" \
        HOME="$HOME_DIR" \
        XDG_CONFIG_HOME="$XDG" \
        XDG_DATA_HOME="$HOME_DIR/.local/share" \
        XDG_CACHE_HOME="$CACHE" \
        TMPDIR="$TMP" \
        LC_ALL=C \
        BELKA_PREFIX="$PREFIX" \
        BELKA_STATE_DIR="$STATE" \
        BELKA_CACHE_DIR="$CACHE" \
        BELKA_TOML="$TOML" \
        sh "$BELKA_BIN" "$@"
}

run_lfsdemo() {
    env -i \
        PATH="$HOST_PATH" \
        HOME="$HOME_DIR" \
        XDG_CONFIG_HOME="$XDG" \
        XDG_DATA_HOME="$HOME_DIR/.local/share" \
        XDG_CACHE_HOME="$CACHE" \
        TMPDIR="$TMP" \
        LC_ALL=C \
        "$PREFIX/bin/lfsdemo"
}

# La prueba usa glibc del host y una dependencia directa;
# no valida dependencias transitivas, plugins ni otra ABI.

cat > "$FIX/libdemo.c" <<'EOF'
const char *belka_lfs_hello(void) { return LFS_VER; }
EOF
cat > "$FIX/demo.c" <<'EOF'
#include <stdio.h>
extern const char *belka_lfs_hello(void);
int main(void) { printf("lfsdemo %s\n", belka_lfs_hello()); return 0; }
EOF

for v in 1 2 3; do
    mkdir -p "$FIX/v$v/bin" "$FIX/v$v/lib"
    gcc -shared -fPIC -Wl,-soname,libbelka_lfs_demo.so.1 \
        "-DLFS_VER=\"v$v.0.0\"" \
        -o "$FIX/v$v/lib/libbelka_lfs_demo.so.1" "$FIX/libdemo.c"
    ln -s libbelka_lfs_demo.so.1 "$FIX/v$v/lib/libbelka_lfs_demo.so"
    set --
    if [ "$v" -gt 1 ]; then
        set -- -Wl,--enable-new-dtags -Wl,-rpath,'$ORIGIN/../lib'
    fi
    gcc "$FIX/demo.c" -L"$FIX/v$v/lib" -Wl,--as-needed -lbelka_lfs_demo \
        -o "$FIX/v$v/bin/lfsdemo" "$@"
    readelf -d "$FIX/v$v/bin/lfsdemo" | grep -Fq 'Shared library: [libbelka_lfs_demo.so.1]' ||
        die "v$v no declara la dependencia ELF"
    if [ "$v" -gt 1 ]; then
        readelf -d "$FIX/v$v/bin/lfsdemo" | grep -F 'RUNPATH' | grep -Fq '[$ORIGIN/../lib]' ||
            die "v$v carece del RUNPATH esperado"
    fi
    tar -czf "$SANDBOX/lfsdemo-$v.0.0.tar.gz" -C "$FIX/v$v" bin lib
    SHA=$(sha256sum "$SANDBOX/lfsdemo-$v.0.0.tar.gz" | awk '{print $1}')
    printf 'lfsdemo\t%s.0.0\tfile://%s/lfsdemo-%s.0.0.tar.gz\t%s\tDemo LFS\tlfsdemo\tUtility\tN\ttar\n' \
        "$v" "$SANDBOX" "$v" "$SHA" > "$SANDBOX/index-$v.tsv"
done

write_toml() {
    cat > "$TOML" <<EOF
repos = [
  "file://$1"
]

packages = [
  "lfsdemo@$2"
]

[rebuild]
verify = true
EOF
}

write_toml "$SANDBOX/index-1.tsv" 1.0.0
run_belka switch || die "belka switch 1.0.0 falló"
[ -x "$PREFIX/bin/lfsdemo" ] || die "lfsdemo 1.0.0 no instalado"

if run_lfsdemo >"$SANDBOX/v1.out" 2>"$SANDBOX/v1.err"; then
    die "v1 sin RUNPATH ejecutó correctamente (no debería)"
fi
LC_ALL=C grep -q 'libbelka_lfs_demo.so.1' "$SANDBOX/v1.err" || die "v1 stderr no nombra libbelka_lfs_demo.so.1: $(cat "$SANDBOX/v1.err")"
LC_ALL=C grep -q 'cannot open shared object file' "$SANDBOX/v1.err" || die "v1 stderr no reporta cannot open shared object file: $(cat "$SANDBOX/v1.err")"

write_toml "$SANDBOX/index-2.tsv" 2.0.0
run_belka switch || die "belka switch 2.0.0 falló"
OUT=$(run_lfsdemo 2>&1) || die "v2 no ejecutó con RUNPATH: $OUT"
[ "$OUT" = "lfsdemo v2.0.0" ] || die "v2 salida inesperada: $OUT"

write_toml "$SANDBOX/index-3.tsv" 3.0.0
run_belka switch || die "belka switch 3.0.0 falló"
OUT=$(run_lfsdemo 2>&1) || die "v3 no ejecutó con RUNPATH: $OUT"
[ "$OUT" = "lfsdemo v3.0.0" ] || die "v3 salida inesperada: $OUT"

run_belka rollback || die "belka rollback falló"
OUT=$(run_lfsdemo 2>&1) || die "tras rollback v2 no ejecutó: $OUT"
[ "$OUT" = "lfsdemo v2.0.0" ] || die "tras rollback salida inesperada: $OUT"
ACTIVE=$(awk -F'\t' '$1=="lfsdemo"{print $2}' "$PREFIX/current/meta/packages.tsv")
[ "$ACTIVE" = "2.0.0" ] || die "versión activa no es 2.0.0: $ACTIVE"

echo "OK: v1.0.0 rota (sin RUNPATH), v2.0.0 funcional, v3.0.0 funcional, rollback restaura v2.0.0"

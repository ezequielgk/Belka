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
        "$_t_dir/cache" "$_t_dir/tmp" "$_t_dir/fakebin"
    cat > "$_t_dir/fakebin/curl" <<'EOF'
#!/bin/sh
[ -n "${FAKE_CURL_LOG:-}" ] && printf '%s\n' "$*" >> "$FAKE_CURL_LOG"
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
    chmod +x "$_t_dir/fakebin/curl" "$_t_dir/fakebin/uname"
    printf '%s\n' "$_t_dir"
}

t_belka() {
    env -i PATH="$T/fakebin:$PATH" HOME="$T/home" \
        XDG_CONFIG_HOME="$T/xdg" XDG_DATA_HOME="$T/xdgdata" \
        XDG_CACHE_HOME="$T/cache" TMPDIR="$T/tmp" \
        "$BELKA_SH" "$BELKA_BIN" "$@"
}

t_toml() {
    mkdir -p "$T/xdg/belka"
    cat > "$T/xdg/belka/belka.toml"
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
    t_line "$T/parsed" "$(printf 'repos[]\thttps://github.com/ezequielgk/belka-recipes')" || return 1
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
    t_line "$T/out" "$(printf 'repos[]\thttps://github.com/ezequielgk/belka-recipes')" || return 1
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

t_run test_parser_template
t_run test_embedded_parser
t_run test_embedded_template
t_run test_defaults
t_run test_custom_config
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

printf '\n%d tests, %d fallidos (%s)\n' "$TESTS_RUN" "$TESTS_FAIL" "$BELKA_SH"
[ "$TESTS_FAIL" -eq 0 ]

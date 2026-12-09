#!/bin/sh
set -eu

ROOT=$(CDPATH='' cd "$(dirname "$0")" && pwd)
PREFIX=${BELKA_INSTALL_PREFIX:-$HOME/.local/belka}
BIN=${BELKA_INSTALL_BIN:-$HOME/.local/bin}
SYSTEM=0
case ${1:-} in
    --system)
        [ "$(id -u)" -eq 0 ] || { printf 'Usá doas sh %s --system\n' "$0" >&2; exit 1; }
        PREFIX=/usr/local/belka
        BIN=/usr/local/bin
        SYSTEM=1
        ;;
    ''|--user) ;;
    *) printf 'Uso: sh install-local.sh [--user|--system]\n' >&2; exit 1 ;;
esac

for tool in python3 curl sha256sum tar meson ninja pkg-config; do
    command -v "$tool" >/dev/null 2>&1 || { printf 'Falta %s\n' "$tool" >&2; exit 1; }
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/belka-install.XXXXXX")
trap 'rm -rf "$WORK"' 0
trap 'exit 1' HUP INT TERM

BWRAP=${BELKA_NIX_BWRAP:-$(command -v bwrap || true)}
if [ -z "$BWRAP" ] && [ -x "$PREFIX/libexec/bwrap" ]; then
    BWRAP=$PREFIX/libexec/bwrap
fi
if [ -z "$BWRAP" ]; then
    printf 'Compilando bubblewrap 0.13.1 para ejecutar paquetes sin /nix en el anfitrión...\n'
    curl -fL --connect-timeout 15 --max-time 120 -o "$WORK/bwrap.tar.xz" \
        https://github.com/containers/bubblewrap/releases/download/v0.13.1/bubblewrap-0.13.1.tar.xz
    printf '0e85c8702248b8dd64144f594147553650cdd0e4c951690345faace79c217c4d  %s\n' \
        "$WORK/bwrap.tar.xz" | sha256sum -c -
    tar -xJf "$WORK/bwrap.tar.xz" -C "$WORK"
    meson setup "$WORK/build" "$WORK/bubblewrap-0.13.1" -Dtests=false -Dman=disabled \
        -Dselinux=disabled -Dbash_completion=disabled -Dzsh_completion=disabled
    ninja -C "$WORK/build"
    BWRAP=$WORK/build/bwrap
fi
if ! "$BWRAP" \
    --ro-bind /usr /usr \
    --ro-bind /lib /lib \
    --ro-bind /lib64 /lib64 \
    --symlink /usr/bin /bin \
    --dev /dev \
    /usr/bin/true; then
    printf 'No se pudo ejecutar bubblewrap. Verificá que los espacios de nombres de usuario estén habilitados.\n' >&2
    exit 1
fi

mkdir -p "$PREFIX/libexec" "$BIN"
if [ "$BWRAP" != "$PREFIX/libexec/bwrap" ]; then
    install -m 755 "$BWRAP" "$PREFIX/libexec/bwrap"
fi
install -m 644 "$ROOT/libexec/belka-nix.sh" "$ROOT/libexec/belka_nix.py" \
    "$ROOT/libexec/belka_nix_engine.py" "$PREFIX/libexec/"
install -m 755 "$ROOT/bin/belka" "$PREFIX/libexec/belka-cli"
python3 - "$BIN/belka" "$PREFIX" "$SYSTEM" <<'PY'
import os
from pathlib import Path
import shlex
import sys

destination, prefix, system = sys.argv[1:]
content = '#!/bin/sh\nexport BELKA_DEFAULT_PROVIDER=nix\n'
content += 'export BELKA_MODULE_DIR=' + shlex.quote(prefix + '/libexec') + '\n'
if system == '1':
    content += 'export BELKA_SYSTEM=1\n'
    content += 'export BELKA_PREFIX=/usr/local/belka\n'
    content += 'export BELKA_STATE_DIR=/var/lib/belka\n'
    content += 'export BELKA_CACHE_DIR=/var/cache/belka\n'
    content += 'export BELKA_TOML=/etc/belka/belka.toml\n'
    content += 'export BELKA_LOCK=/etc/belka/belka.lock\n'
content += 'exec ' + shlex.quote(prefix + '/libexec/belka-cli') + ' "$@"\n'
incoming = Path(destination + '.new')
incoming.write_text(content)
incoming.chmod(0o755)
os.replace(incoming, destination)
PY
if [ "$SYSTEM" -eq 1 ]; then
    CONFIG=/etc/belka
    PROFILE=/etc/profile.d/belka.sh
    printf 'export PATH="/usr/local/bin:/usr/local/belka/bin:$PATH"\n' > "$PROFILE"
    chmod 644 "$PROFILE"
    if command -v fish >/dev/null 2>&1; then
        mkdir -p /etc/fish/conf.d
        printf 'fish_add_path -gpm /usr/local/bin /usr/local/belka/bin\n' > /etc/fish/conf.d/belka.fish
        chmod 644 /etc/fish/conf.d/belka.fish
    fi
else
    CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}/belka
fi
mkdir -p "$CONFIG"
if [ ! -e "$CONFIG/belka.toml" ]; then
    printf 'repos = []\npackages = []\n\n[external]\n\n[switch]\nkeep_generations = 2\n' > "$CONFIG/belka.toml"
fi
printf '\nInstalado: %s/belka\nFuente por defecto: nixos-unstable. Historial declarativo: 2 generaciones.\n' "$BIN"
printf 'Prueba: %s/belka install nix:hello\n' "$BIN"

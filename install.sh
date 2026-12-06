#!/bin/sh
set -e

# Bootstrap de Belka. Solo deja el binario y la configuración listos:
# no instala paquetes, no toca el store y no activa generaciones.

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

URL="https://github.com/ezequielgk/Belka/releases/latest/download/belka-linux-amd64.tar.gz"
curl -sL "$URL" | tar -xz -C "$TMP_DIR"
chmod +x "$TMP_DIR/belka"

BELKA_VER=$("$TMP_DIR/belka" -V | awk '{print $2}')
echo "Instalando Belka (v${BELKA_VER})..."

# Binario de arranque fuera del prefijo gestionado, para no pisar bin/ ni store/.
BELKA_BOOTSTRAP_DIR="$HOME/.local/bin"
mkdir -p "$BELKA_BOOTSTRAP_DIR"
cp -f "$TMP_DIR/belka" "$BELKA_BOOTSTRAP_DIR/belka"
chmod +x "$BELKA_BOOTSTRAP_DIR/belka"

# Generamos belka.toml solo si falta; nunca sobrescribimos configuración existente.
BELKA_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/belka"
BELKA_CONFIG_FILE="$BELKA_CONFIG_DIR/belka.toml"
if [ ! -f "$BELKA_CONFIG_FILE" ]; then
    mkdir -p "$BELKA_CONFIG_DIR"
    cat > "$BELKA_CONFIG_FILE" <<'EOF'
# belka.toml - configuración declarativa de Belka
# Generado por install.sh. Editá este archivo y aplicá con "belka switch".

repos = [
  "https://raw.githubusercontent.com/ezequielgk/Belka/main/packages.tsv",
]

packages = [
  "belka",
]
EOF
    echo "Creado $BELKA_CONFIG_FILE"
else
    echo "Se conserva $BELKA_CONFIG_FILE"
fi

BELKA_BIN_DIR="$HOME/.local/belka/bin"

setup_path() {
    _setup_dir="$1"
    _setup_rc_file="$2"
    if [ -f "$_setup_rc_file" ] && ! grep -q "$_setup_dir" "$_setup_rc_file"; then
        {
            echo ""
            echo "# Belka Package Manager"
            echo "export PATH=\"$_setup_dir:\$PATH\""
        } >> "$_setup_rc_file"
        echo "Añadido $_setup_dir a $_setup_rc_file"
    fi
}

setup_fish_path() {
    _setup_dir="$1"
    _setup_fish_config="$HOME/.config/fish/config.fish"
    if command -v fish >/dev/null 2>&1; then
        mkdir -p "$HOME/.config/fish"
        if [ ! -f "$_setup_fish_config" ] || ! grep -q "$_setup_dir" "$_setup_fish_config"; then
            {
                echo ""
                echo "# Belka Package Manager"
                echo "set -gx PATH \"$_setup_dir\" \$PATH"
            } >> "$_setup_fish_config"
            echo "Añadido $_setup_dir a $_setup_fish_config"
        fi
    fi
}

echo "Configurando variables de entorno..."
# Primero el directorio del binario de arranque, después el de los wrappers
# gestionados, para que el wrapper de una generación tenga prioridad.
setup_path "$BELKA_BOOTSTRAP_DIR" "$HOME/.bashrc"
setup_path "$BELKA_BOOTSTRAP_DIR" "$HOME/.zshrc"
setup_path "$BELKA_BIN_DIR" "$HOME/.bashrc"
setup_path "$BELKA_BIN_DIR" "$HOME/.zshrc"
setup_fish_path "$BELKA_BOOTSTRAP_DIR"
setup_fish_path "$BELKA_BIN_DIR"

echo "¡Belka se ha instalado con éxito!"
echo ""
echo "Revisá los cambios pendientes y aplicalos:"
echo "    belka diff"
echo "    belka switch"
echo ""
echo "Por favor, reinicia tu terminal o ejecuta:"
if command -v fish >/dev/null 2>&1 && [ "$(basename "$SHELL")" = "fish" ]; then
    echo "    source ~/.config/fish/config.fish"
elif [ -n "$ZSH_VERSION" ] || [ -f "$HOME/.zshrc" ]; then
    echo "    source ~/.zshrc"
else
    echo "    source ~/.bashrc"
fi
echo ""

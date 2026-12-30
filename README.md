# belka

Gestor de paquetes y tarballs (`.tar.gz`, `.tar.xz`, `.tar.bz2`, `.tar.zst`) estrictamente **Headless y CLI** escrito en **shell script puro**.
Diseñado con una filosofía similar a `brew` o `nix`, aislando las instalaciones y generando symlinks inteligentes. Sin bashismos: corre nativamente bajo `dash` y `busybox ash`, lo que lo hace perfecto para entornos minimalistas, servidores y escritorios sin depender de un shell específico.

Actualmente el proyecto se encuentra en un estado muy joven, es estable para ciertas cosas pero todavía necesita tiempo para ser estable al completo.

## Dependencias

Obligatorias: `tar`, `find`, `sort`, `awk`, `sed`, `grep`, `date`, `cp`, `sha256sum` (o `shasum -a 256`, u `openssl`), `curl` **o** `wget`, `jq` (para compilar el índice).
Opcionales: `gpg` (verificación de firmas), `mktemp` (incluye un fallback nativo).

## Instalación

Belka cuenta con un script de instalación rápida (bootstrap) que descarga la última versión, deja el binario disponible y configura automáticamente tu `PATH` para bash, zsh o fish. No instala paquetes ni activa generaciones: al terminar te indica revisar `belka diff` y aplicar con `belka switch`.

Ejecuta el siguiente comando en tu terminal:

```bash
curl -sL https://raw.githubusercontent.com/ezequielgk/Belka/main/install.sh | bash
```

**Configuración del PATH:**
El instalador deja el binario de arranque en `~/.local/bin/belka` y añade `~/.local/bin` y `~/.local/belka/bin` a tu configuración de terminal (ej. `~/.bashrc`, `~/.zshrc`, o `~/.config/fish/config.fish`). Así el comando `belka` queda disponible y, después de `belka switch`, los wrappers gestionados tienen prioridad. Una vez instalado, recargá tu shell o abrí una nueva sesión.

### Migrando desde Moss (Versiones Antiguas)

Si utilizaste la versión antigua de este gestor (Moss), es muy recomendable limpiar tu sistema de los rastros anteriores para evitar aplicaciones duplicadas o conflictos en tu entorno antes de usar Belka. Ejecuta este comando en tu terminal para purgarlo por completo:

```bash
rm -rf ~/.local/moss ~/.cache/moss ~/.config/moss ~/.local/share/moss ~/.local/bin/moss ~/.local/share/applications/moss-*.desktop && sed -i '/\.local\/moss\/bin/d' ~/.bashrc ~/.zshrc ~/.config/fish/config.fish 2>/dev/null
```

### Actualización de Belka
Debido a que `belka` se administra a sí mismo como si fuera cualquier otro paquete, actualizar el gestor a la ultimísima versión es tan simple como hacer:
```bash
belka upgrade
```
## Arquitectura de Instalación y Sandboxing

A diferencia de gestores tradicionales que mezclan miles de archivos, `belka` emplea una estrategia de aislamiento estricto e inteligencia automatizada:

- **BELKA_PREFIX**: Por defecto se instala en `~/.local/belka` (usuario) o `/usr/local/belka` (con flag `--system`).
- **Paquetes Normales**: Se aíslan en la subcarpeta `pkg/<nombre_paquete>/`.
- **Paquetes Masivos (>100 archivos)**: Se aíslan en la subcarpeta `opt/<nombre_paquete>/` para evitar cuellos de botella y "suciedad" en el sistema.
- **Heurística de Ejecutables**: Belka lee una quinta columna `exec` (de un total de hasta 10 columnas en `packages.tsv`) para determinar qué binario debe ser el "principal". De no existir, aplica una heurística de deducción por nombre y patrones.
- **Symlinks y Escritorio Automáticos**:
  - Expone limpia y automáticamente el binario detectado mediante un enlace simbólico en `~/.local/belka/bin/`. Belka utiliza este directorio aislado (en lugar del genérico `~/.local/bin/`) para evitar conflictos globales.
  - Si se trata de un paquete, genera un archivo `.desktop` válido y limpio en `~/.local/share/applications` para que aparezca mágicamente en tu menú de aplicaciones (con `Terminal=false` por defecto en la mayoría de casos).

## Uso Rápido (leer belka help | -h antes)

```sh
belka update                                 # Sincronizar repositorios y detectar actualizaciones
belka update foo foo-1.2.tar.gz              # Actualizar un paquete específico usando un tarball local
belka upgrade                                # Instalar iterativamente actualizaciones de paquetes instalados
belka upgrade -y                             # Actualizar todos los paquetes sin pedir confirmación
belka install foo                            # Instalar paquete por nombre desde el índice
belka install -t kotofetch                   # Instalar app de consola generando .desktop con Terminal=true
belka install -e my-bin foo.tar.gz           # Instalar archivo local forzando qué binario enlazar
belka install ./foo-1.0.0.tar.gz             # Instalar archivo local directamente (sin índice)
belka list                                   # Tabla limpia de instalados (ID, Binario Real, Versión, Fecha)
belka search foo                             # Buscar en el índice
belka info foo                               # Mostrar información de estado detallada
belka verify foo                             # Verificar checksums del tarball local
belka rollback foo                           # Volver a la versión previa instalada del paquete
belka remove foo                             # Desinstalar mediante su ID de paquete original
belka remove my-foo-bin                      # Desinstalar un paquete usando solo su nombre de ejecutable
```

## Modo Declarativo (`belka.toml`)

Además del modo imperativo, Belka puede administrar todo desde `~/.config/belka/belka.toml`. Describís **qué** querés tener instalado y Belka se encarga del **cómo**: resuelve versiones, verifica hashes y activa todo junto.

```sh
belka add foo            # Agrega foo a belka.toml (no instala)
belka add foo@1.2        # Agrega foo fijado a la versión 1.2
belka rm foo             # Quita foo de belka.toml (no desinstala)
belka install foo        # Con belka.toml: lo declara y aplica con switch
belka remove foo         # Con belka.toml: lo quita y lo desinstala (switch --prune)
belka import             # Genera belka.toml desde lo ya instalado
belka diff               # Muestra qué cambiaría, sin tocar nada
belka rebuild            # Descarga y prepara una generación, sin activar
belka switch             # Rebuild + activación (wrappers, .desktop y poda)
belka rollback           # Vuelve a la generación anterior
belka update             # Actualiza lo no fijado, sin activar
```

Si existe `belka.toml`, `install` y `remove` trabajan junto con el archivo:
`install` declara el paquete y aplica la configuración; `remove` lo quita del
toml y lo desinstala. `add` y `rm` siguen sirviendo para editar el toml sin
aplicar cambios.

`belka.toml` tiene estas secciones:

- **`repos`**: índices de paquetes (`.tsv` directos o repos de GitHub). Si dos repos tienen el mismo paquete, gana el primero.
- **`packages`**: `"nombre"` (última versión) o `"nombre@version"` (fija).
- **`[external]`**: paquetes que no están en un repo (`github:dueno/repo`, URL directa a tarball/AppImage, o una subtabla para fijar `version`, `asset` o `bin`).
- **`local`**: paquetes locales por nombre (`local = ["miapp"]`). `belka import` copia el archivo a `~/.local/belka/pkg/local/` para que no dependas de la ruta original.
- **`[local]`**: tarballs/AppImages que ya tenés, por ruta explícita (se admite `~`).
- **`[arch]`**: paquetes de los repositorios oficiales de Arch (`core` y `extra`). `packages = ["ripgrep", "extra/jq"]`; con `[arch.neovim]` podés fijar `version`, elegir `bin` y definir `deps` (`auto`, `none` o `strict`). `prefer_system` y `exclude` controlan qué dependencias se toman del sistema. Solo x86_64, sin AUR, sin ejecutar `.INSTALL`.
- **`[rebuild]`** / **`[switch]`**: `update`, `jobs`, `verify`, `offline`, `prune`, `keep_generations`, `on_conflict`, `dry_run`.

El archivo `belka.lock` (junto al `.toml`) guarda versión, URL y sha256. `diff` nunca lo toca; solo `rebuild`, `switch` y `update` lo reescriben. Si el servidor cambia el contenido de una misma versión, Belka se detiene y sugiere `belka update <nombre>`.

Cada `switch` crea una generación inmutable en `$BELKA_PREFIX/generations/<N>/`; `current` apunta a la activa y `bin/` contiene wrappers estables. Eso permite rollback atómico y convive con el modo imperativo (`pkg/`, `opt/`, `manifest`), que sigue funcionando igual.

## Ecosistema de Datos y GitHub Actions

El repositorio de `belka` sigue un paradigma impulsado por datos (Data-Driven):

1. **`meta/tar.list` y `meta/appimages.list`**: La fuente de la verdad. Listados TSV (Nombre, Repo, Patrón, Descripción, **Exec**, categoría, terminal) de donde se generan los índices de tarballs y AppImages.
2. **`scripts/build-repo.sh`**: Script que consulta la API de GitHub Releases, extrae URLs de descarga dinámicas y precalcula los SHA256.
3. **`.github/workflows/update.yml`**: Bot automático que corre una vez por semana (los domingos a las 03:00 AM UTC). Si detecta nuevas versiones, re-construye silenciosamente el `packages.tsv` y hace un commit con la nueva información del índice.

## Estado y Seguridad

Por paquete en `$BELKA_STATE_DIR/<nombre>/` (ej: `~/.local/share/belka/`): `manifest` (KEY=VALUE: name, version, url, sha256, prefix, tarball, installed_at), `files` (rutas instaladas para purga asíncrona de archivos huérfanos), `history` (instantáneas previas para rollback), `bin` (symlinks y .desktop generados), y un `state` interno para llevar trazabilidad del proceso.

Pipeline: descarga a caché -> verificación sha256 -> extracción a staging temporal -> aislamiento en `pkg/` u `opt/` -> creación de Symlink y .desktop inteligente -> copia con **rollback automático** y limpieza segura cuando algo falla.

En modo declarativo, el store vive en `$BELKA_PREFIX/store/<nombre>/<version>/tree`, las generaciones en `$BELKA_PREFIX/generations/<N>/` (`bin`, `applications`, `meta`) y el origen de cada paquete en `$BELKA_STATE_DIR/<nombre>/.origin`. `current` es un symlink atómico a la generación activa.

## Códigos de Salida (Automatización)

`0` ok · `1` uso/no encontrado · `2` descarga (incluye índice sin caché) ·
`3` verificación · `4` instalación · `5` conflicto · `6` dependencia faltante.

## Estructura del Repositorio

```text
bin/belka                     # CLI principal de Belka
bin/belka-ui.sh               # UI/colores embebida en bin/belka
belka.toml                    # Plantilla del modo declarativo (embebida en bin/belka)
belka-toml.awk                # Parser del subconjunto de TOML (embebido en bin/belka)
build.sh                      # Regenera los bloques embebidos de bin/belka
install.sh                    # Bootstrap: descarga el binario y crea belka.toml si falta
meta/tar.list                 # Semilla de paquetes tarball (TSV)
meta/appimages.list           # Semilla de paquetes AppImage (TSV)
meta/next.list                # Cola de nuevos repos a importar
scripts/build-repo.sh         # Generador del índice desde GitHub Releases
scripts/add-app.py            # Importa repos de next.list a las listas semilla
packages.tsv                  # Índice compilado automáticamente por el Bot (en la raíz)
examples/make_demo_repo.sh    # Repo local de prueba para el modo declarativo
.github/workflows/*.yml       # CI/CD (release y actualización del índice)
tests/run_tests.sh            # Batería de pruebas del modo imperativo
tests/run.sh                  # Batería de pruebas del modo declarativo
CHANGELOG.md                  # Historial de versiones
README.md                     # Este archivo
```

## Limitaciones Conocidas

- **BusyBox (sh/awk/tar)**: Probado localmente contra los applets genéricos de BusyBox (`busybox sh -n`, `busybox awk`, `busybox tar`) corriendo sobre la libc del sistema de desarrollo (glibc). Se confirma compatibilidad con configuraciones mínimas, pero no se garantiza a nivel absoluto sobre todas las variantes de libc.
- **dash y busybox sh**: `tests/run.sh` (162 tests) y `tests/run_tests.sh` (20) se ejecutan sin fallos con `dash 0.5.13.5` y `busybox 1.36.1` (`BELKA_SH=/ruta/dash dash tests/run.sh`).
- **musl libc (Alpine u otra distro musl pura)**: **Todavía no validado** en un entorno aislado. Las pruebas exitosas de BusyBox no confirman compatibilidad total con `musl` de forma absoluta, ya que cada envoltorio de libc puede cambiar el comportamiento de `tar`, `awk` y `sh`.
- **Paquetes de Arch (`[arch]`)**: solo repositorios oficiales `core`/`extra`, solo `x86_64`, se verifica sha256 y, con `BELKA_ARCH_VERIFY=auto` (por defecto), la firma GPG si hay un llavero de Arch; si no lo hay, se avisa una vez que la autenticidad no se verifica (el sha256 del índice solo detecta corrupción). `BELKA_ARCH_VERIFY=1` exige la firma y `=0` la desactiva. Se resuelven las dependencias de `%DEPENDS%` (nunca optdepends/makedepends): lo que el sistema ya tiene se omite, lo que falta se instala como `dep`. La lista de exclusión (glibc, loader, pila gráfica, gtk2/gtk3/gtk4, qt5-base/qt6-base, libadwaita, electron*) siempre se toma del sistema; se puede ampliar con `[arch] exclude = "glob1 glob2"` o `BELKA_ARCH_EXCLUDE`. Si falta una dependencia excluida, el error indica el paquete y que hay que instalarlo en el sistema o ajustar los globs con `[arch] exclude`. Con `deps = "strict"` una dependencia no resuelta aborta; con `auto` solo avisa ("Belka no instala intérpretes ni programas de Arch"). `--no-deps` desactiva la resolución. No se ejecutan scripts `.INSTALL`. La verificación final usa `readelf` (nunca `ldd` sobre los binarios del paquete) y agrega bajo demanda lo que falte. Además, antes de fijar el lock, comprueba con `readelf` que las librerías del cierre definan los símbolos indefinidos no débiles que usan los ejecutables declarados y las librerías de Arch, y que sus versiones definidas (`version_d`) cubran las requeridas (`version_r`); si falta algo, aborta con `BELKA_EX_INSTALL` y un mensaje por librería afectada (como máximo 5 ejemplos y el total); por ejemplo detecta la incompatibilidad de ABI de `gedit` (ICU del sistema sin sufijo `_78`) y `baobab` (símbolos faltantes en `libgtk-4` o `libadwaita`). Si una librería del sistema falta, lo informa aparte con `falta <librería> en el sistema`; si hay librerías sin resolver que impiden atribuir símbolos, avisa cuántos no pudo verificar sin abortar, y ante un error sugiere repetir con `--no-preflight` si es un falso positivo. Nunca ejecuta binarios del paquete y no cubre plugins cargados con `dlopen`. La caché de símbolos y versiones está en `$BELKA_CACHE_DIR/dc/arch/syms/` (clave por ruta, tamaño y fecha de modificación; borrarla solo hace más lento el chequeo). `--no-preflight`, `--no-deps` o `deps = "none"` omiten esta verificación. `belka upgrade` no actualiza paquetes `[arch]`; aplicá los cambios con `belka switch`. `belka gc` todavía no limpia dependencias huérfanas del store.
  Matriz de soporte honesta:
  - **Sí**: binarios de consola que usan la glibc/loader del sistema y librerías resueltas desde Arch (propias o dependencias `dep`); el wrapper exporta `LD_LIBRARY_PATH` (con `<tree>/usr/lib` propio si tiene `.so*`, rutas `RPATH`/`RUNPATH` `/usr` o `/opt` de los ELF reescritas dentro del árbol, y las dependencias), `XDG_DATA_DIRS` (con base `/usr/local/share:/usr/share` si no estaba definida o estaba vacía), `GSETTINGS_SCHEMA_DIR`, `QT_PLUGIN_PATH` y `GI_TYPELIB_PATH` cuando los directorios existen.
  - **Sí, con herramientas del sistema**: en cada `switch`/`rebuild` (nunca en el wrapper) se genera `generations/<N>/arch-cache/<nombre>/` con `glib-compile-schemas`, `update-mime-database` y `update-desktop-database`; si falta una herramienta se avisa y se omite esa caché. No se usa `gtk-update-icon-cache`.
  - **Probablemente no funcione user-local** (se instala igual y se avisa en `switch` e `info`, persistido en `generations/<N>/meta/arch.warnings.tsv`): binarios setuid, unidades systemd, hooks `.INSTALL` como `ldconfig`, `update-mime-database`, `update-desktop-database` o `gtk-update-icon-cache`, y binarios de `usr/bin` que contienen la ruta fija `/usr/share/<nombre del paquete>` (aviso «puede usar rutas fijas en /usr/share; podría no funcionar fuera de Arch»). La caché MIME/escritorio mitiga esos dos hooks; Belka no ejecuta `.INSTALL` ni genera caché de iconos.
  - **No garantizado**: rutas fijas de `/etc` o `/usr/share` fuera de XDG (por ejemplo `galculator` usa `/usr/share/galculator/ui/main_frame.ui`), sockets/D-Bus del sistema y la base de datos de pacman.
  - **No**: paquetes que requieren una glibc más nueva que la del sistema, o símbolos/versiones que las librerías del sistema/cierre no ofrecen (incompatibilidad de ABI, por ejemplo `gedit` con la ICU del sistema o `baobab` con `libgtk-4`/`libadwaita`); el preflight falla con un error accionable (actualizar el sistema o usar una variante AppImage/tarball como `[external]`) y devuelve `BELKA_EX_INSTALL`. Tampoco se comprueban plugins que el programa cargue con `dlopen`, ni hay aislamiento/sandbox en esta versión.


# Changelog

## 2.6.0

- Nuevo: belka gc. Limpia entradas del store que ninguna generación conservada
  usa, poda generaciones viejas (--generations, --keep N) y limpia cachés
  reconstruibles (--cache). Por defecto es un dry-run; solo borra con --yes.
- gc nunca borra la generación actual, rechaza enlaces simbólicos y rutas fuera de
  los directorios de Belka, y aborta sin borrar nada si alguna generación es
  ilegible.
- Nuevo: lock de ejecución. switch, rebuild, rollback y gc ya no pueden correr a la
  vez; el segundo aborta con un mensaje claro.
- Los borrados de prune y store_gc ahora pasan por la misma función segura.

## 2.5.0

- Seguridad: la extracción de tarballs vuelve a rechazar enlaces simbólicos
  absolutos (se había relajado en 2.3.0 y 2.4.0). Se recomienda actualizar.
- Se retira el soporte de paquetes de Arch Linux (`[arch]`, `--arch`). Un
  `belka.toml` con sección `[arch]` ahora da un error claro; quitala para
  continuar.
- Los paquetes de Arch ya instalados no se borran: quedan en el store hasta
  que los elimines a mano.
- Se conserva la preservación del código de salida en `rollback` y `switch`.

## 2.4.0

### Novedades

- [arch]: entorno de ejecución mejorado. Los wrappers exportan
  `LD_LIBRARY_PATH` (con las librerías propias del paquete y
  `RPATH`/`RUNPATH` reescritos), `XDG_DATA_DIRS`, `GSETTINGS_SCHEMA_DIR`,
  `QT_PLUGIN_PATH` y `GI_TYPELIB_PATH`. Las cachés de glib, mime y escritorio
  se generan en `switch` (y `rebuild`).
- [arch]: `belka switch` comprueba con `readelf` que los símbolos y versiones
  que necesita cada programa existan en las librerías del sistema, y explica
  qué falta en lugar de dejar que falle al abrir. Se puede saltear con
  `--no-preflight`.
- [arch]: aviso cuando no se pueden verificar símbolos por librerías sin
  resolver.
- [arch]: se detectan paquetes no aptos para instalación user-local (setuid,
  unidades systemd, hooks `.INSTALL` y rutas fijas en `/usr/share`) y los
  avisos quedan persistidos en la generación; los errores de glibc y de
  dependencia excluida faltante indican cómo resolverlos. El lanzador solo
  envuelve paquetes declarados en `[arch]`.

### Notas

- Limitaciones conocidas: programas que necesitan una glibc más nueva
  (`neovim`) o cuyas librerías del sistema tienen otro ABI (`gedit`, `baobab`)
  no se pueden usar con `[arch]`; el programa `galculator` falla por rutas
  `/usr/share` fijas. La verificación de símbolos no cubre plugins cargados
  con `dlopen`.

## 2.3.0

### Novedades

- Soporte para paquetes de los repositorios oficiales de Arch Linux (`core` y
  `extra`) con la sección `[arch]` de `belka.toml`: `packages = ["ripgrep",
  "extra/jq"]`, y subtablas `[arch.<paquete>]` para fijar `version`, elegir
  `bin` o definir `deps`. `belka add --arch` y `belka rm --arch` editan la
  configuración. Solo `x86_64`; sin AUR; requiere `zstd`; nunca ejecuta
  scripts `.INSTALL`. El sha256 se verifica contra el índice oficial por
  HTTPS y la firma GPG es opcional con `BELKA_ARCH_VERIFY` (`auto`, `1` o
  `0`); sin llavero de Arch se avisa una vez.
- Resolución de dependencias de `%DEPENDS%` (nunca `optdepends` ni
  `makedepends`): lo que el sistema ya tiene (por soname/`ldconfig` o
  ejecutable) se omite y no se sigue su árbol; lo que falta se instala desde
  Arch como `dep` en la misma generación. `prefer_system = false` instala
  desde Arch salvo la lista de exclusión; `[arch] exclude` y
  `BELKA_ARCH_EXCLUDE` amplían esa lista (glibc, loader, pila gráfica,
  gtk/qt/electron). `deps = "auto" | "none" | "strict"` y `--no-deps`.
- Los paquetes con dependencias instaladas exponen un lanzador que prefija
  `LD_LIBRARY_PATH` y hace `exec` del binario real; sin dependencias se
  mantiene el symlink. La verificación final usa `readelf -d` (nunca corre
  `ldd` sobre los binarios descargados).
- `rebuild` y `switch` muestran "Descarga: X MB, instalado: Y MB" con
  `%CSIZE%`/`%ISIZE%` del índice antes de descargar paquetes de Arch.

### Correcciones

- La verificación del lock contra el índice detecta un paquete o dependencia
  cuyo archivo o sha256 ya no coincide con el índice actual (por ejemplo,
  mirrors que solo conservan la versión vigente): aborta sin dejar estado a
  medias e indica el paquete y `belka update <nombre>`. Borrar el caché no
  cambia el resultado de `diff` ni de `switch`, solo la velocidad.
- Los campos del índice (nombre, versión, dependencias, provides y archivo)
  se validan contra los caracteres permitidos por Arch; las entradas
  inválidas se descartan.
- Ante un 404 o un sha256 incorrecto se sugiere reintentar o definir
  `BELKA_ARCH_MIRROR`; los `.db` se reintentan una sola vez a los 2 segundos.
- `[arch] exclude` acepta cualquier cantidad de espacios entre globs.

### Notas

- `belka upgrade` no actualiza paquetes `[arch]`: los cambios se aplican con
  `belka switch`. `belka gc` todavía no limpia dependencias huérfanas del
  store.

## 2.2.8

### Correcciones

- Belka acepta tarballs sin comprimir (`.tar`), como el zipapp de
  `umu-launcher` (`umu-launcher-<versión>-zipapp.tar`). Antes solo reconocía
  `.tar.gz`, `.tar.xz`, `.tar.bz2`, `.tar.zst`, `.tgz`, `.txz`, `.tbz2` y
  `.tzst`, y fallaba con "formato de archivo no soportado o archivo corrupto".
  Aplica tanto a la instalación por índice como a URLs externas y al rollback.

## 2.2.7

### Correcciones

- El lanzador de aplicaciones Mozilla se escribe de forma atómica y reemplaza
  los enlaces existentes sin seguirlos. Antes podía truncar el binario real del
  store al reinstalar con `--force` sobre un symlink en `bin/`.

## 2.2.6

### Correcciones

- Los paquetes basados en Mozilla (LibreWolf, Firefox y derivados) conservan el
  perfil del usuario al actualizar. Belka instala cada versión en una ruta
  distinta (`store/<nombre>/<versión>/tree`), así que cambiaba el hash de
  instalación y Firefox creaba un perfil dedicado nuevo. El lanzador ahora
  exporta `MOZ_LEGACY_PROFILES`, que desactiva los perfiles por instalación.
  Tras la primera ejecución hay que marcar el perfil propio como predeterminado
  una última vez; las siguientes actualizaciones ya lo respetan.

## 2.2.5

### Correcciones

- `belka info` y `belka verify` reconocen los paquetes instalados solo en modo
  declarativo (`state/<nombre>/.origin` sin `manifest`). Antes respondían
  "no esta instalado" o "no esta instalado: <nombre>" aunque el paquete estuviera
  activo. `verify` valida el sha256 del tarball en cache (buscado por sha) o lo
  descarga, y comprueba que exista el árbol `store/<nombre>/<version>/tree`.

## 2.2.4

### Correcciones

- `belka list` (y `list -j`) incluye los paquetes instalados solo en modo
  declarativo, que tienen `state/<nombre>/.origin` pero no `manifest` (por
  ejemplo `fluxer`). Antes quedaban fuera del listado aunque estuvieran activos.

## 2.2.3

### Correcciones

- `belka upgrade` refresca el índice antes de comparar versiones. Antes podía
  usar un cache de hasta 24 h y responder "Todos los paquetes están
  actualizados" aunque hubiera una release nueva; `--offline` sigue usando el
  cache disponible.

## 2.2.2

### Novedades

- Con `belka.toml` presente, `install` y `remove` trabajan junto con el archivo:
  `install foo` declara `foo` y aplica con `switch`; `remove foo` lo quita del
  toml y lo desinstala (`switch --prune`). `add` y `rm` siguen editando el toml
  sin aplicar. Las instalaciones con opciones especiales (`-e`, `-T`, `-s`, `-f`,
  URLs o archivos) mantienen el camino imperativo y avisan que no tocan el toml.

### Correcciones

- El lector de `belka.toml` acepta claves simples con punto o `+` (por ejemplo
  `heroic-games-launcher.librewolf = "https://…"`). Antes `belka import` podía
  generar ese formato y el `switch` siguiente fallaba con "línea no reconocida".
- La plantilla de `belka.toml` apunta al índice real del repositorio
  (`https://github.com/ezequielgk/Belka`). El antiguo `belka-recipes` devolvía
  404 y rompía el `switch` en instalaciones nuevas.
- `switch --prune` ahora desinstala de verdad los paquetes que ya no están en
  `belka.toml`: elimina su estado, sus archivos (`pkg/`, `.desktop`, `bin/`) y
  sus versiones del store que ninguna generación conservada referencia. Antes
  solo quitaba los enlaces del `PATH` y el lock, así que el paquete seguía
  apareciendo en `belka list`.
- `rebuild` respeta `prune` al mostrar el diff: los paquetes no declarados
  figuran como eliminados en vez de "se conserva" (sigue sin activar nada).
- La metadata gráfica de los AppImage se extrae en un directorio vaciado en
  cada llamada. Antes, al procesar varios en un mismo `rebuild`/`switch`, un
  paquete podía heredar el `.desktop` y el icono del AppImage anterior (p. ej.
  Steam tomaba el nombre de Obsidian).
- `switch` limpia `.desktop` reales que dupliquen una entrada activa o que
  apunten a un binario de Belka inexistente, para no dejar programas repetidos
  en el menú.
- La extracción de metadata por `--appimage-extract` reconoce también los
  AppImage que extraen a `AppDir` en vez de `squashfs-root`.

## 2.2.1

### Correcciones

- Se agrega `# shellcheck source=/dev/null` al `source` dinámico de la UI
  generada en runtime (`BELKA_DC_UI`), para que `shellcheck -s sh -S warning`
  termine sin avisos. Es un comentario: no cambia el comportamiento en tiempo
  de ejecución.

## 2.2.0

### Novedades

- Nueva salida unificada para `list`, `search`, `info`, `diff`, `install`,
  `remove` y `upgrade`: columnas alineadas y estados `[N]` nuevo, `[U]`
  actualiza, `[R]` elimina y `[K]` sin cambios.
- Colores estilo Portage (`bin/belka-ui.sh`): se activan solo si el stream es
  una terminal, y respetan `NO_COLOR`, `TERM=dumb` y
  `BELKA_COLOR=auto|always|never`. Se agrega `--color <modo>`.
- `--json` (`-j`) unificado en `list`, `search`, `info`, `verify` y `upgrade`;
  `-q/--quiet` silencia el progreso y la salida informativa.
- `--help` reescrito y manejo explícito de subcomandos desconocidos.

### Correcciones

- `switch` y `rebuild` inicializan el estado antes de leer la generación
  activa.
- La barra de progreso ya no contamina stderr: se omite en JSON, en modo
  quiet y cuando stderr no es una terminal.
- `install` detecta el fallo del primer `tar` de la copia masiva (disco lleno,
  archivo ilegible) y dispara el rollback en vez de dar éxito parcial.
- `upgrade` en modo JSON nunca pide confirmación interactiva.
- `belka_download` usa `cp --` para archivos locales cuyos nombres empiezan
  con guion.
- El temporal de descarga de blobs usa `mktemp` en vez de un nombre predecible
  por PID.
- `belka_check_conflicts` devuelve `BELKA_EX_CONFLICT` (5) en conflicto,
  coincidiendo con su contrato documentado.
- Se elimina un `export` muerto en `update <pkg> <tarball>`.
- El `.desktop` generado escribe `Exec=` sin comillas en ambos caminos.
- `belka verify` valida el sha256 del tarball cacheado (incluida la cache
  `<sha>-<archivo>`) y falla con `BELKA_EX_VERIFY` si está corrupto.

### Repositorio

- Nuevo `build.sh`: regenera los bloques embebidos de `bin/belka` desde
  `belka-toml.awk`, `belka.toml` y `bin/belka-ui.sh`.

## 2.1.4

### Correcciones

- Al resolver un paquete con sha256 conocido, se busca el archivo tanto en
  `~/.cache/belka/dc/blobs/` como en el cache imperativo histórico
  (`~/.cache/belka/<sha>-<archivo>`). Así, al migrar de instalaciones
  imperativas a `belka.toml`, no se vuelven a descargar los paquetes que ya
  estaban en el cache.

## 2.1.3

### Correcciones

- Se aceptan versiones con `@` (por ejemplo `1.15.1@2026-12-02_1796196361`,
  usadas por pkgforge). Antes, un `[external]` o un paquete del índice con ese
  formato fallaba con `version invalida` al resolver.
- `belka import` emite los paquetes del repo sin versión fija (`"belka"` en vez
  de `"belka@2.1.1"`). La versión exacta queda en `belka.lock`; fijarla en el
  TOML hacía que `belka update` fallara en cuanto esa versión desaparecía del
  índice.

## 2.1.2

### Correcciones

- `belka import` ya genera un `belka.toml` válido: las claves simples de
  `[external]` se escriben antes de las subtablas `[external.<nombre>]`. Antes,
  un paquete como `librewolf` quedaba anidado dentro de otro (`helium`) y
  desaparecía.
- `belka import` clasifica como locales los paquetes instalados desde archivos
  locales (rutas absolutas, `file://` o `~`) o desde un árbol ya extraído, en
  lugar de emitirlos como `[external]`.
- Nuevo formato `local = ["nombre", ...]`: los paquetes locales se guardan en
  `~/.local/belka/pkg/local/` y se referencian por nombre, sin rutas. `belka
  import` copia el archivo (o el árbol extraído) a ese almacén y emite la lista;
  si no puede recuperar el archivo, usa la tabla `[local]` con ruta como
  respaldo.
- `belka import` consulta los índices de los repos (con respaldo si la red
  falla) para que los paquetes instalados por nombre que existen en el repo se
  importen como `packages`; si el índice no está disponible, se mantiene el
  comportamiento anterior.
- Los nombres imperativos con caracteres no admitidos (por ejemplo `Antigravity
  IDE`) se sanean al importar, prefiriendo el nombre del ejecutable.
- Los paquetes locales siguen funcionando aunque el archivo original ya no
  exista: se reutiliza la versión y el checksum del `belka.lock` y, si falta el
  store, se recupera una copia desde la caché o desde el almacén local. Si no
  hay copia disponible, se conserva la ruta original y se avisa.

## 2.1.1

### Correcciones

- `belka update` ya no elimina el lanzador (`.desktop`) ni el icono de un
  paquete cuando la versión nueva no los incluye: se conservan los anteriores.
- Si la versión nueva no trae ningún ejecutable, la actualización se cancela y
  se mantiene la versión instalada, en lugar de borrar el binario y reportar
  éxito.
- En modo declarativo, `belka switch` reutiliza el `.desktop` y el icono de la
  generación activa si la versión nueva no los trae.

## 2.1.0

### Modo declarativo

- Nuevo `belka.toml` como fuente de verdad de los paquetes declarados.
- Nuevo `belka.lock` para fijar versión, checksum y URL de cada paquete.
- Generaciones atómicas en `~/.local/belka/generations/`, con `current` y
  wrappers en `~/.local/belka/bin/`.
- El store guarda cada paquete como `store/<nombre>/<versión>/tree`.

### Comandos nuevos

- `belka diff`: muestra qué se agregaría, actualizaría o eliminaría sin tocar
  el sistema.
- `belka rebuild`: resuelve y prepara una generación sin activarla.
- `belka switch`: aplica `belka.toml` y activa la nueva generación.
- `belka update`: actualiza el índice y vuelve a resolver los paquetes no
  fijados.
- `belka rollback` sin argumento: vuelve a la generación anterior.
- `belka import`: regenera `belka.toml` a partir de lo ya instalado.

### Cambios en comandos existentes

- `belka add` y `belka rm` son declarativos cuando existe `belka.toml`: editan
  el archivo y piden aplicar con `belka switch`.
- `belka update <paquete>` actualiza solo ese paquete en modo declarativo.
- `belka rollback <paquete>` conserva el rollback imperativo por paquete.

### Selección de assets

- Se descartan `.deb`, `.rpm`, `.msi`, `.zip`, `.dmg`, `.exe`, `.apk` y los
  archivos de checksum o firma.
- Se desempata gnu contra musl según la libc del sistema.
- Se prefiere tarball sobre AppImage.
- Entre tarballs, se prefiere `.tar.xz` o `.tar.zst` sobre `.tar.gz` cuando
  queda un único candidato sin gz.
- Si el empate persiste, se aborta y se muestra la línea `asset = "..."`
  lista para pegar en `belka.toml`.

### Instalación

- `install.sh` ya no borra el store, las generaciones, la caché ni la
  configuración.
- `install.sh` ya no ejecuta `belka switch`.
- El binario de arranque se instala en `~/.local/bin/belka`.
- `belka.toml` se genera solo si no existe.

### Al actualizar

- Puede quedar una copia vieja de `belka` en `~/.local/belka/bin/belka` que
  tapa a la nueva. El instalador la detecta y avisa; se borra con:

  ```sh
  rm -f ~/.local/belka/bin/belka
  ```

- Después, aplicá el modo declarativo con:

  ```sh
  belka diff
  belka switch
  ```

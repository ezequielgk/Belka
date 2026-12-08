# Changelog

## 2.1.2

### Correcciones

- `belka import` ya genera un `belka.toml` válido: las claves simples de
  `[external]` se escriben antes de las subtablas `[external.<nombre>]`. Antes,
  un paquete como `librewolf` quedaba anidado dentro de otro (`helium`) y
  desaparecía.
- `belka import` clasifica como `[local]` los paquetes instalados desde
  archivos locales (rutas absolutas, `file://` o `~`), en lugar de emitirlos
  como `[external]`.
- Los paquetes de `[local]` siguen funcionando aunque el archivo original ya no
  exista: se reutiliza la versión y el checksum del `belka.lock` y, si falta el
  store, se recupera una copia desde la caché. Si no hay copia disponible, se
  conserva la ruta original y se avisa.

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

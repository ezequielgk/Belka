# Belka en Mynux / Linux From Scratch

Revisión del 9 de diciembre de 2026 sobre Belka 2.1.4, commit `4436b0d`.
Entorno comprobado: Mynux, identificado como LFS 12.4 en `/etc/os-release`,
arquitectura `x86_64` y glibc 2.42 (`getconf GNU_LIBC_VERSION`).

Belka sirve como gestor de aplicaciones portables sobre este sistema. Para
retirar mymy como gestor de todo el LFS hace falta decidir también cómo se
construirán y actualizarán las bibliotecas y los componentes del sistema.
Belka por sí solo no proporciona esa parte.

## Qué hace el código actual

| Operación | Comportamiento comprobado |
| --- | --- |
| `install` | Extrae paquetes en el prefijo de Belka, normalmente `~/.local/belka/pkg/tar/<nombre>`, y expone ejecutables mediante enlaces. |
| `diff` | Compara la configuración declarativa con la generación activa. No modifica el lock ni activa aplicaciones. Puede consultar índices y usar caché. |
| `rebuild` | Descarga, verifica y prepara una generación. No compila código fuente. |
| `switch` | Prepara la generación y cambia `current`; los comandos apuntan al contenido de `store/<nombre>/<versión>/tree`. |
| `rollback` | Sin nombre y con configuración declarativa, activa una generación anterior. No restaura `/usr`, datos de aplicaciones, `belka.toml` ni `belka.lock`. |
| `import` | Lee manifiestos y orígenes de instalaciones hechas por Belka. No importa la base de datos de mymy. |

La resolución de [`bin/belka`](bin/belka) selecciona versión, URL y hash para
los paquetes declarados (`belka_dc_resolve`). No hay un grafo `depends`,
resolución de SONAME, comprobación de símbolos ABI ni reconstrucción de
dependientes. El código de salida 6 también se usa cuando falta una herramienta
de descarga/hash o no pueden crearse directorios; no demuestra que exista un
resolvedor de bibliotecas.

Belka no configura `LD_LIBRARY_PATH`, RPATH/RUNPATH ni `ldconfig`. Tampoco
reescribe rutas absolutas de los binarios o sus archivos de datos. Separar los
archivos en directorios no hace que un paquete sea relocatable. Ese aislamiento
de archivos tampoco es un contenedor: las aplicaciones conservan los permisos
del usuario que las ejecuta.

`--system` cambia el prefijo a `/usr/local/belka` y el estado a `/var/lib/belka`.
No convierte los paquetes en instalaciones nativas de `/usr`.

## Por qué el cambio de gestor no basta

El proyecto local `/home/mikuri/proyectos/mymy-pkgs` construye paquetes nativos
con rutas relativas a `/`, usando el rootfs identificado por `ROOTFS_TAG`:

- `tools/build-pkg.sh` compila mediante recetas y `DESTDIR`, guarda `depends`
  en `.PKGINFO.toml` y genera el archivo `.FILES`.
- `mymy/mymy`, en `install_one`, instala recursivamente los nombres de
  `depends`. No comprueba versiones de bibliotecas ni símbolos ABI; además,
  acepta determinados nombres como presentes en el sistema base.
- `run_triggers` ejecuta `ldconfig` al instalar archivos en `usr/lib/` o `lib/`.
  Actualizar esa caché no recupera una biblioteca ausente ni corrige una ABI
  incompatible.
- El formato `.tar.zst` de mymy puede contener `usr/`, `etc/` y servicios.
  Extraerlo dentro del store de Belka no adapta sus rutas ni registra sus
  dependencias, configuración o servicios.

Esto identifica limitaciones del diseño. No se ha diagnosticado un error
concreto de una aplicación instalada a partir de un mensaje de fallo.

## Prueba reproducible de bibliotecas privadas

Desde este repositorio:

```sh
sh examples/check_lfs_bundle.sh
```

La prueba compila una biblioteca C propia y un ejecutable que realmente depende
de ella. Usa el Belka del repositorio, un índice local de nueve columnas y
entornos vacíos con `env -i`. HOME, XDG, caché, estado, prefijo y temporales
apuntan a un directorio de prueba que se elimina al terminar. No necesita red
ni privilegios de root.

| Caso | Resultado verificado |
| --- | --- |
| 1.0.0, incluye la `.so` pero carece de RUNPATH | `switch` tiene éxito; ejecutar falla específicamente porque no encuentra `libbelka_lfs_demo.so.1`. |
| 2.0.0, incluye la `.so` y usa `$ORIGIN/../lib` | Ejecuta sin `LD_LIBRARY_PATH` y muestra `lfsdemo v2.0.0`, obtenido de la biblioteca. |
| 3.0.0, biblioteca actualizada | Ejecuta y muestra `lfsdemo v3.0.0`. |
| `rollback` desde 3.0.0 | Vuelve a mostrar `lfsdemo v2.0.0`; los metadatos activos también indican 2.0.0. |

Para el ejecutable de este ejemplo, el enlace usa:

```sh
gcc demo.c -Llib -lbelka_lfs_demo -o bin/lfsdemo \
  -Wl,--enable-new-dtags -Wl,-rpath,'$ORIGIN/../lib'
```

`$ORIGIN` debe llegar literal al enlazador. Un paquete propio puede mantener
`bin/`, `lib/` y sus datos juntos, con rutas relativas entre ellos. Las
bibliotecas con dependencias privadas transitivas necesitan también rutas
adecuadas: RUNPATH se aplica a dependencias directas, no a todo el árbol.

Esta prueba cubre una dependencia directa sobre la glibc del host. No valida
plugins cargados con `dlopen`, rutas de recursos, otros sistemas, FUSE/AppImage,
controladores gráficos ni compatibilidad ABI universal. Copiar `.so` al azar
no crea un runtime coherente, especialmente si se mezcla glibc con un cargador
de otra versión. Los runtimes privados también necesitan actualizaciones de
seguridad y nuevas publicaciones de los paquetes que los incluyen.

## Ruta de adopción

1. **Conservar el inventario actual.** `/var/lib/mymy/installed` registra
   bibliotecas, servicios y aplicaciones de este equipo. Guardar sus metadatos
   y disponer de una copia recuperable del sistema antes de retirar paquetes.
   Instalar Belka no requiere desinstalarlos.
2. **Probar una aplicación de usuario.** `fzf`, `jq` o `btop` son candidatos
   presentes tanto en tu inventario como en el índice de Belka. Elegir un
   artefacto Linux de la arquitectura correcta, comprobar su origen/hash y
   ejecutarlo primero desde un prefijo de prueba sin anteponerlo al PATH.
3. **Fijar una configuración declarativa propia.** Usar un índice revisado y
   guardar `belka.toml` junto con `belka.lock`. Ejecutar `diff`, `rebuild` y
   `switch`; comprobar el uso real de la aplicación y su rollback. Un
   checksum asegura coincidencia con el valor esperado, pero su confianza
   depende de la procedencia del índice.
4. **Definir el contrato de bibliotecas.** Para cada aplicación, elegir entre
   binario estático compatible, paquete con bibliotecas privadas y rutas
   relativas, o runtime versionado que entregue las dependencias. Un runtime
   compartido requiere declarar y fijar su relación con cada aplicación;
   Belka aún no implementa ese contrato. No resolverlo con un
   `LD_LIBRARY_PATH` global que mezcle todos los paquetes.
5. **Retirar mymy por etapas.** Migrar y verificar las aplicaciones antes de
   eliminar sus copias antiguas. La base LFS, Mesa/Wayland, servicios como
   D-Bus/PipeWire/polkit y el arranque necesitan su propia estrategia de
   construcción, integración y actualización. Solo entonces se puede
   sustituir también esa función de mymy.

El libro LFS advierte que el esquema simple de directorios separados no debe
usarse para todo el sistema, y explica cuándo un cambio de SONAME requiere
reconstruir los dependientes. Añadir enlaces para fingir otro SONAME no
garantiza compatibilidad.

## Comprobaciones antes de usar el catálogo

El índice de esta revisión contiene selecciones que deben corregirse o
excluirse antes de una migración general: `fselect` apunta a
`fselect-x86_64-win.zip`, `hugo` a un artefacto `dragonfly-amd64`, y `helm` a
un archivo de firma `.tar.gz.asc`. Son los valores existentes en
[`packages.tsv`](packages.tsv) y [`meta/tar.list`](meta/tar.list), no resultados
de ejecución de esas aplicaciones.

El generador `scripts/build-repo.sh` elige artefactos publicados; no construye
las recetas LFS ni comprueba que los programas funcionen. En el índice actual
las columnas son nombre, versión, URL, SHA256, descripción, ejecutable,
categoría, terminal y tipo. `exec` es la sexta columna, aunque parte del README
la describe como quinta. No convertir automáticamente el índice mymy
descartando `depends`.

## Evidencia y límites de esta preparación

- `sh tests/run_tests.sh`: 20 pruebas, 0 fallos.
- `sh tests/run.sh`: 79 pruebas, 0 fallos.
- `sh examples/check_lfs_bundle.sh`: tres generaciones y rollback funcional;
  comprobado desde el repositorio y desde otro directorio de trabajo.
- `sh -n bin/belka` y `bash -n bin/belka`: sintaxis válida. Dash y BusyBox no
  están disponibles aquí; no se afirma haberlos probado en este equipo.
- El CLI de Belka integra fuentes `nix:` y `flake:`, materialización con
  dependencias compartidas, raíces de GC, rollback declarativo y `--native`.
  La implementación y sus límites se documentan en
  [NIX-INTEGRATION.md](NIX-INTEGRATION.md).
- El proveedor Nix se verificó con pruebas unitarias sin red ni Nix instalado;
  la instalación de sistema se comprobó con `peaclock` y `cava`.

No se añadieron dependencias al proyecto. `crapper`, `dryer`, `mutator` y
`shellcheck` no están disponibles en el PATH de este entorno; no hay una
medición de cobertura ni de CRAP para el ejemplo.

Referencias: [código de Belka revisado](https://github.com/ezequielgk/Belka/tree/4436b0d),
[gestión de paquetes en LFS 12.4](https://www.linuxfromscratch.org/lfs/view/12.4/chapter08/pkgmgt.html),
[búsqueda de bibliotecas y `$ORIGIN` en ld.so](https://man7.org/linux/man-pages/man8/ld.so.8.html).

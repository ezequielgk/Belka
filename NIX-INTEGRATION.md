# Nixpkgs como fuente de Belka

Estado: implementación funcional en el fork, con validación pendiente para
algunos caminos avanzados. Revisión del 9 de diciembre de 2026 sobre Belka
2.1.4 (`4436b0d`).

Objetivo: instalar aplicaciones desde un catálogo mantenido con sus
dependencias, usar binarios por defecto y permitir compilaciones optimizadas
para la CPU con `--native`. Belka conservaría la configuración y activación
que ve el usuario.

## Qué se reutiliza

NixOS es una distribución; Nixpkgs contiene las expresiones de paquetes; Nix
evalúa esas expresiones y obtiene o construye sus resultados. Los flakes
permiten fijar y componer entradas, pero no son un manifiesto plano de
bibliotecas por aplicación. Nixpkgs necesita evaluación para obtener el grafo
concreto de una plataforma y configuración.

La caché `https://cache.nixos.org` almacena resultados precompilados y sus
referencias. Su disponibilidad depende de la revisión de Nixpkgs, plataforma,
opciones y paquete. Un paquete declarado no implica que exista un binario
publicado para toda configuración.

El cierre de ejecución, o runtime closure, contiene la aplicación y todas las
rutas de las que depende directa o indirectamente. El cierre de construcción
incluye otras herramientas, como compiladores, que no es necesario conservar
para ejecutar una aplicación descargada.

## Dependencias compartidas y rutas

Nix comparte una misma ruta del store entre todas las aplicaciones que la
referencian. Si dos aplicaciones usan exactamente la misma compilación de
OpenSSL, ambas usan la misma entrada. Distintas versiones o configuraciones
pueden producir entradas diferentes, incluso con el mismo nombre y versión.
La identidad no se reduce a comparar el nombre de la biblioteca.

Los binarios de Nixpkgs suelen contener rutas absolutas a `/nix/store` en el
cargador ELF, RPATH, scripts y recursos. Para usar los binarios de la caché se
debe conservar su directorio lógico y su cierre. Copiarlos a `/usr/lib` o al
store actual de Belka no conserva ese contrato. Sustituir su libc por la de
LFS o cambiar esas rutas no es una conversión general fiable.

| Alternativa | Implicación |
| --- | --- |
| Belka delega en Nix, recomendación inicial | Reutiliza evaluación, firmas, descarga del cierre, construcción y recolección. Requiere Nix y `/nix/store`, sin instalar NixOS. |
| Belka consume un índice de cierres generado en un servidor | Puede evitar evaluar Nixpkgs en el cliente; necesita implementar o reutilizar importación NAR, verificación, registro, bloqueos, referencias y recolección. Mantiene las rutas de `/nix/store`. |
| Adaptar recetas para usar las librerías de `/usr` del LFS | Requiere reconstruir y validar los paquetes para ese entorno. Los resultados habituales de la caché Nix dejan de ser directamente aprovechables. |

Queda por aclarar si se quiere evitar solamente la duplicación por aplicación
o también tener Nix instalado. La primera condición es compatible con la
alternativa recomendada. La segunda cambia el alcance del desarrollo.

## Comparación con Gentoo

Gentoo también tiene un repositorio de binarios y permite mezclar descargas con
compilación. Portage decide según perfiles, USE, versiones, slots y otros
metadatos. Su documentación exige compatibilidad de CHOST, arquitectura y
opciones de compilación, y advierte sobre discrepancias de USE y bibliotecas
del compilador.

Consumir sus archivos desde Belka sin esas reglas no elimina la resolución de
dependencias. Extraerlos sobre `/usr` de LFS vuelve a compartir la ABI y las
rutas del sistema anfitrión. Gentoo es una opción si se adopta también su
modelo de integración o se construye un repositorio específico para este LFS;
para aplicaciones separadas de la base, Nixpkgs ofrece una frontera más clara.

El catálogo actual de Belka contiene aplicaciones publicadas por
`pkgforge-dev`, entre ellas AppImages con nombres `anylinux`. Es una fuente de
artefactos portables; no es una integración existente de Nixpkgs o Portage.

## Frontera de implementación

1. **Entrada explícita y fijada.** Registrar el proveedor Nix, revisión exacta
   de Nixpkgs, plataforma, atributo del paquete y outputs seleccionados. Para
   una compilación optimizada, registrar también su política y CPU objetivo.
    No tratar una URL de Nixpkgs como un índice TSV ni interpretar `.nix` con
    awk. La configuración declarativa de Belka conserva el proveedor y las
    generaciones sin convertir Nixpkgs en un índice local.
2. **Materialización delegada.** Nix descarga el cierre y verifica las firmas
   con las claves de confianza configuradas. El modo binario debe fallar con
   una explicación si falta el resultado en caché, sin iniciar una compilación
   inesperada. `nix build` por sí solo permite construir lo que no encuentra;
   no implementa esa política de solo binarios.
3. **Activación de Belka.** Mantener los outputs en `/nix/store` y enlazar sus
   comandos desde la generación. El proveedor debe entregar rutas reales a
   la capa de activación, sin copiar los outputs al store tar de Belka ni
   modificar su contenido. Documentación, datos XDG y ejecutables adicionales
   requieren exposición explícita.
4. **Retención y rollback.** Registrar raíces de GC de Nix para cada generación
   retenida antes de exponerla. Proteger la materialización con raíces
   temporales, preparar la generación inactiva y registrar sus raíces finales
   en rutas estables. Solo entonces activar `current` y retirar las raíces
   temporales. Los enlaces normales de Belka no bastan para proteger el cierre
   frente al GC. Conservar las raíces anteriores hasta podar su generación;
   al abortar, retirar únicamente las raíces y la generación de esa operación.
5. **Un solo dueño por estado.** Nix administra store, construcción y firmas;
   Belka administra la selección y activación. Evitar dos historiales de
   perfiles independientes. Serializar la activación y guardar su lock con la
   generación. Registrar la operación para poder recuperar una interrupción.
   Un fallo de descarga, firma, construcción o creación de raíces debe
   conservar la generación activa y su lock.

El CLI de Belka ya supera las 7.500 líneas. La lógica específica de Nix debe
vivir en un módulo separado, con llamadas acotadas desde resolución y
activación. El formato de lock y su validación también necesitan distinguir
un resultado Nix de un tarball con URL y SHA256. No basta con añadir otra
extensión a `belka_extract`.

## Significado propuesto de `--native`

`--native` debe expresar una variante de construcción, no solo desactivar las
descargas. Compilar localmente una receta genérica no implica optimizarla para
la CPU.

La primera versión debería optimizar el paquete solicitado cuando su receta
y compilador lo soporten, conservando dependencias binarias compatibles.
Cambiar sus flags cambia la derivación y normalmente su ruta del store: ese
resultado solo se puede descargar si una caché contiene esa variante exacta.
Las dependencias sin cambios pueden seguir reutilizándose. El plan debe
mostrar qué se descargará y qué se construirá, y registrar un objetivo
explícito de CPU y los flags efectivos. Si la receta solo redistribuye un
binario o no admite esa optimización, debe decirlo en lugar de anunciar una
compilación nativa inexistente.

Nixpkgs tiene mecanismos existentes: el wrapper de compilador usa `gcc.arch`
y `gcc.tune`, y `stdenvAdapters.withCFlags` permite variantes de paquetes que
admiten cambiar su entorno de construcción. Rust, Go y otros sistemas tienen
opciones propias; añadir CFLAGS no los configura a todos.

Cambiar `localSystem` para optimizar un conjunto completo puede cambiar la
toolchain y muchas dependencias, reducir la reutilización de la caché y
provocar una reconstrucción amplia. Debe mostrarse el plan antes de ejecutarlo;
no es equivalente a recompilar solamente una aplicación.

El adaptador `impureUseNativeOptimizations` de Nixpkgs usa `-march=native` y
declara que rompe la pureza. Es preferible guardar una CPU explícita, resuelta
fuera de la evaluación, para que la identidad de la variante no dependa de una
máquina oculta. Desactivar sustitutos globalmente tampoco es una buena
implementación de `--native`: puede forzar a construir herramientas y
dependencias que no se pretendía optimizar. No se ha medido una mejora de
rendimiento.

## Aplicaciones para todo el sistema y runit

El `--system` actual de Belka cambia el prefijo a `/usr/local/belka` y el
estado a `/var/lib/belka`. La integración propuesta puede publicar los comandos
de Nix para todos los usuarios desde ese prefijo, con PATH y permisos
adecuados. El store compartido sigue siendo `/nix/store`.

Publicar un ejecutable para todos no configura sus servicios, PAM, reglas de
udev/polkit, GPU ni el arranque. Los módulos de NixOS tampoco se aplican por
instalar un paquete Nixpkgs en LFS. Esos recursos necesitan integración con el
sistema anfitrión.

En este equipo `/proc/1/comm` indica `runit`. El instalador multiusuario oficial
de Nix soporta Linux con systemd y macOS; su ruta documentada para Linux sin
systemd es monousuario. Para un store administrado a nivel de sistema con
runit hay que preparar y probar el daemon, usuarios de construcción y permisos
sin asumir que el instalador oficial configurará el servicio automáticamente.

## Validación y límites pendientes

La implementación usa una distribución temporal de Nix fijada y verificada,
sin instalar Nix convencional en el anfitrión:

- Se instalaron y ejecutaron utilidades de Nixpkgs desde una instalación de
  usuario y otra de sistema, conservando el cierre en el store privado de
  Belka. La instalación de sistema se verificó con `peaclock` y `cava`.
- La evaluación, el estado de Nix y la caché se conservan por prefijo para que
  las instalaciones posteriores reutilicen el trabajo previo.
- La resolución usa la revisión actual de `nixos-unstable`; los tokens guardan
  la revisión, los outputs, el ejecutable y el prefijo. La descarga del cierre
  conserva la verificación de firmas de `cache.nixos.org`.
- Pendientes: validar exhaustivamente `--native`, flakes externos, rollback y
  poda en más combinaciones, y documentar servicios específicos bajo runit.

Las interfaces `nix build`, `nix copy`, flakes y `nix path-info` siguen marcadas
como experimentales en el manual consultado. La integración fija Nix 2.34.1 y
ejecuta sus comandos dentro de un namespace con `bubblewrap`; el binario no se
añade al PATH del anfitrión. `nix-store` se usa internamente para registrar
raíces de GC.

## Decisión de reutilización

Necesidad: catálogo mantenido, cierre de ejecución compartido y construcción opcional para CPU.
Candidatos: Nix/Nixpkgs (motor LGPL 2.1, expresiones MIT, paquetes con sus propias licencias); Portage/binhost Gentoo.
Decisión: delegar en Nix conservando un store lógico privado por instalación,
sin requerir un daemon ni crear `/nix` en el anfitrión.

El coste incluye almacenar el motor temporal, la evaluación y los cierres; el
tamaño real depende de los paquetes y se mide consultando sus cierres. No se
añade una dependencia de runtime al proyecto: el instalador descarga y verifica
el evaluador fijado cuando hace falta.

## Fuentes

- [Nix: glosario, cierres y caché](https://nix.dev/manual/nix/stable/glossary)
- [Nix: rutas del store y límites de reubicación](https://nix.dev/manual/nix/stable/store/store-path)
- [Nix: build](https://nix.dev/manual/nix/stable/command-ref/new-cli/nix3-build),
  [copy](https://nix.dev/manual/nix/stable/command-ref/new-cli/nix3-copy),
  [path-info](https://nix.dev/manual/nix/stable/command-ref/new-cli/nix3-path-info)
- [Nix: raíces del recolector](https://nix.dev/manual/nix/stable/package-management/garbage-collector-roots)
- [Nix: instalación por plataforma](https://nix.dev/manual/nix/stable/installation/installing-binary)
- [Nixpkgs: adaptadores de stdenv](https://github.com/NixOS/nixpkgs/blob/master/pkgs/stdenv/adapters.nix),
  [wrapper del compilador](https://github.com/NixOS/nixpkgs/blob/master/pkgs/build-support/cc-wrapper/default.nix),
  [cargador de bibliotecas](https://github.com/NixOS/nixpkgs/blob/master/pkgs/build-support/bintools-wrapper/default.nix)
- [Gentoo: guía de binarios](https://wiki.gentoo.org/wiki/Binary_package_guide),
  [binhost oficial](https://wiki.gentoo.org/wiki/Gentoo_Binary_Host_Quickstart)

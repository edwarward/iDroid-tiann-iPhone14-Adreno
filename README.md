# iDroid — Edición local enfocada en iPhone 14 (`iPhone14,7`)

> **Proyecto derivado (fork independiente).** Este repositorio está basado en **[tiann/iDroid](https://github.com/tiann/iDroid)** (licencia `GPL-3.0-or-later`). No es el proyecto oficial ni está afiliado o respaldado por `tiann/iDroid`, Apple ni Google. Todo el crédito del motor base (`ikernel`, `tools/fwprep`, app Android y puente GPU) corresponde a sus autores originales.

Esta edición está configurada y probada **con objetivo principal en iOS 27.2.1 (`24B156`) para iPhone 14 (`iPhone14,7`)** en Android. El resto del código fuente base para otros sistemas (iPadOS, macOS, watchOS, tvOS, visionOS) **se conserva intacto** en el repositorio por si deseas usarlos más adelante.

---

## Hardware usado (entorno real)

### Teléfono Android
| Componente | Especificación |
| --- | --- |
| Modelo | **Infinix Note 60 Pro 5G** (`Infinix X6878`) |
| SoC / CPU | **Qualcomm `SM7635`** — 8 núcleos arm64 (`4×1.80 GHz` + `3×2.40 GHz` + `1×2.71 GHz`) |
| GPU | **Qualcomm Adreno (TM) 810** (Vulkan + `reims-vgpu` + `metal2vulkan`, OpenGL ES 3.2, soporte opcional Turnip `libvulkan_freedreno.so`) |
| Memoria RAM | **8 GB** (`7,568,404 kB` utilizables) |
| Swap / zRAM | **~7.57 GB** (`lzo-rle`) |
| Pantalla | **1208 × 2644** — modos soportados **60 / 90 / 120 / 144 Hz** |
| Sistema | **Android 17 (API 37)** |

### Equipo de compilación
| Componente | Especificación |
| --- | --- |
| Equipo | **MacBook Air 15″ (Apple M3, `Mac15,13`)** |
| CPU / RAM | 8 núcleos (4P + 4E) · 8 GB RAM |
| Sistema | macOS 27.4 + Xcode / iOS SDK + Android Studio + NDK 29 + Go + Rust/Cargo |

---

## Capturas reales (Infinix Note 60 Pro 5G → iOS 27.2.1 iPhone 14)

<p align="center">
  <img src="docs/screenshots/iphone14-about.png" alt="Información de iOS 27.2.1 en iPhone 14" width="240">
  &nbsp;
  <img src="docs/screenshots/apple-account-icloud.png" alt="Cuenta de Apple e iCloud activos" width="240">
  &nbsp;
  <img src="docs/screenshots/app-library.png" alt="Biblioteca de apps en iOS 27.2.1" width="240">
</p>

<p align="center">
  <img src="docs/screenshots/appstore-fortnite.png" alt="App Store en iOS 27.2.1" width="240">
  &nbsp;
  <img src="docs/screenshots/settings-icloud.png" alt="Configuración de iOS 27.2.1" width="240">
</p>

*(Datos personales — nombre, correo, número de serie, direcciones MAC y red Wi-Fi — difuminados por privacidad.)*

---

## ¿Por qué aparece *"Este MacBook Pro 15″"* en la Cuenta de Apple?

En la lista de dispositivos de la Cuenta de Apple aparecen dos equipos:
- **`MacBook Air 15″`:** el Mac real desde el que se compila y administra el proyecto.
- **`MacBookPro` (*Este MacBook Pro 15″*):** es el identificador de cliente que envía **`idroid-anisetted`** en la cabecera de autenticación Anisette:
  ```
  X-MMe-Client-Info: <MacBookPro13,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>
  ```
  `MacBookPro13,3` corresponde a un **MacBook Pro de 15″**, por eso los servidores de Apple muestran esa sesión virtual con ese nombre dentro de la Cuenta de Apple. No significa que haya un MacBook Pro físico conectado.

---

## Cómo se hizo y qué ajustes / trucos se aplicaron

### 1. GPU, video y pantalla (Adreno 810 + `metal2vulkan` + `reims-vgpu`)
- **Memoria `Shared` de Metal ampliada:** antes `reims-vgpu` usaba el mapa de `IOSurface` (256 MiB) como límite para bloques `Shared` y fallaba la reproducción de video en Safari/YouTube/Chrome. Ahora se calcula un margen en bloques de 16 MiB según la RAM física y disponible al arrancar (hasta **384 MiB**).
- **Presentación directa y sincronización:** parches en `gpu/patches/reims-vgpu/` y `gpu/patches/metal2vulkan/` para presentación con `AHardwareBuffer` + `SYNC`, conversión YCbCr (`420v`) / XR10 (`BGRA10_XR`), matrices BT.601 / BT.709 / BT.2020 y cachés persistentes de traducción/render.
- **Video por hardware:** puente `MediaCodec` anunciado para **AVC y HEVC** con liberación limpia de sockets y superficies al cerrar procesos.
- **Tasa de refresco dinámica:** soporte para los modos **60 / 90 / 120 / 144 Hz** del Infinix X6878 respetando ahorro de energía y resolución (`682×1478` / `720×1560`).
- **Botón iOS flotante:** área táctil de 48 dp con arrastre, menú y pulsación larga. Se desactivó la comprobación automática de actualizaciones del APK para evitar sobrescribir la compilación local.

### 2. Estabilidad multitarea y memoria (RAM / zRAM / `lmkd`)
En pruebas reales en el Infinix Note 60 Pro 5G, `lmkd` cerraba `dev.idroid.panel` en primer plano (`LOW_MEMORY`) aunque quedaban >3 GiB de `MemAvailable`, debido a:
- `ro.lmk.swap_util_max = 77` disparando kills al cruzar 78–79% de uso de swap.
- `watermark_scale_factor` alto subiendo el `low watermark`.
- `oom_score_adj = 0` en el panel y sus procesos.

Ajustes aplicados para aguantar **6 apps abiertas a la vez** (TikTok, YouTube, GitHub, OneDrive, App Store, Safari) sin cierres por `lmkd`:
- `persist.device_config.lmkd_native.swap_util_max = 95` y `swap_free_low_percentage = 5` (vía `lmkd.reinit=1`).
- `vm.swappiness = 100`, `vm.page-cluster = 0`, `vm.vfs_cache_pressure = 100`, `vm.watermark_scale_factor = 20`.
- `/sys/kernel/mm/lru_gen/min_ttl_ms = 1000` (MGLRU activo).
- `oom_score_adj`: `-1000` en `dev.idroid.panel` y `libgpuhost.so`; `-350` en `launchd`, `SpringBoard` y `backboardd` (ver [`scripts/launch-x6878.sh`](scripts/launch-x6878.sh)).
- `memory.swap.max = max` en el cgroup de `dev.idroid.panel`.

*(Los parámetros de `vm.*`, `min_ttl_ms` y `oom_score_adj` se reinician en un arranque frío y se pueden reaplicar con root.)*

### 3. Flujo de 5 pasos en Android Studio (`Maestro_iDroid`)
La configuración [`.idea/runConfigurations/Maestro_iDroid.xml`](.idea/runConfigurations/Maestro_iDroid.xml) ejecuta [`maestro.sh`](maestro.sh) en 5 fases:
1. Detección automática del dispositivo Android por `adb`.
2. Compilación incremental (`ikernel`, pila vGPU, `fwprep`, invitados y APK).
3. Despliegue seguro con `adb install -r` **cuidando el APK y el firmware** (nunca borra `files/root/` ni desinstala).
4. Lanzamiento al frente en el teléfono y ajuste básico de memoria.
5. Monitor en tiempo real ([`monitor_idroid.sh`](monitor_idroid.sh)) de RAM, zRAM y logs.

---

## Cómo usarlo (clonar o bajar ZIP)

1. **Clona** el repositorio (o descarga el ZIP):
   ```sh
   git clone https://github.com/edwarward/iDroid-ittan-enfoCADO-AL-PHONE-14-iCLOUD-APPSTORE-FULLACCESS-adreno-metal2vulkan-cpu-link-turnip.git
   ```
2. **Abre la carpeta en Android Studio**.
3. Selecciona **`Maestro_iDroid`** y pulsa **Run** (o ejecuta `./maestro.sh`).
   - Solo desplegar/lanzar sin recompilar: `./maestro.sh --run-only`
   - Solo monitor en vivo: `./maestro.sh --monitor`

Para notas técnicas detalladas del Infinix X6878, consulta [`docs/iphone14-verificacion.md`](docs/iphone14-verificacion.md).

---

## Qué NO se incluye en este repositorio

- **Firmware de Apple** (`work/`, `.ipsw`, `.dmg`, `.aea`) — se prepara localmente con la app o `tools/fwprep`.
- **Salidas de compilación y APKs** (`build/`, `*.apk`, `*.so`, `*.dylib`).
- **Archivos privados de cuenta/autorización** (`authorization.fpauth`, llaves, certificados, contraseñas o sesiones).

---

## Créditos y licencia

- **Proyecto base original:** **[tiann/iDroid](https://github.com/tiann/iDroid)** — Copyright (C) 2026 the iDroid authors.
- **Componentes de GPU:** `reims-vgpu` y `metal2vulkan` (parches en `gpu/patches/` y `gpu/bundle/compat/` bajo `GPL-2.0-or-later OR LGPL-3.0-or-later`).
- **`tools/fwprep/aea/`:** licencia MIT.
- **Resto del repositorio:** **[GNU General Public License v3.0 or later (GPL-3.0-or-later)](LICENSE)**.
- **Marcas registradas:** ver [`TRADEMARKS.md`](TRADEMARKS.md). *iOS, iPhone, App Store, iCloud y MacBook* son marcas de Apple Inc.; *Android* es marca de Google LLC. El nombre "iDroid" pertenece al proyecto original.

# iDroid — Edición local enfocada en iPhone 14 (`iPhone14,7`)

> **Proyecto derivado (fork independiente).** Este repositorio está basado en el trabajo original de **[tiann/iDroid](https://github.com/tiann/iDroid)** (licencia GPL-3.0-or-later). No es el proyecto oficial ni está afiliado o respaldado por tiann/iDroid, Apple ni Google. Todo el crédito del motor base (`ikernel`, `tools/fwprep`, app Android y puente GPU) corresponde a sus autores originales.

Esta copia está adaptada y mantenida **únicamente con el objetivo de ejecutar y mejorar iOS 27.2.1 (`24B156`) para iPhone 14 (`iPhone14,7`)** en Android (probado en un **Infinix X6878** con GPU Adreno, Vulkan y `metal2vulkan` / `reims-vgpu`).

No se incluyen aquí otros sistemas (iPadOS, macOS, watchOS, tvOS, visionOS, etc.) como objetivo de este fork.

---

## Capturas reales (Infinix X6878 · Android → iOS 27.2.1 iPhone 14)

<p align="center">
  <img src="docs/screenshots/app-library.png" alt="Biblioteca de apps en iOS 27.2.1" width="260">
  &nbsp;&nbsp;
  <img src="docs/screenshots/appstore-fortnite.png" alt="App Store en iOS 27.2.1" width="260">
  &nbsp;&nbsp;
  <img src="docs/screenshots/settings-icloud.png" alt="Configuración e iCloud en iOS 27.2.1" width="260">
</p>

*(Los datos personales y el nombre de la red Wi-Fi fueron difuminados en la captura de Configuración.)*

---

## Qué incluye esta adaptación local

- **Flujo de un solo clic en Android Studio:** configuración [`Maestro_iDroid`](.idea/runConfigurations/Maestro_iDroid.xml) que ejecuta [`maestro.sh`](maestro.sh) en 5 fases:
  1. Detección automática del dispositivo Android por `adb`.
  2. Compilación incremental (`ikernel`, `gpu-host`/`reims-vgpu`, `fwprep`, componentes de invitado y APK).
  3. Despliegue seguro (`adb install -r`) **cuidando el APK instalado y protegiendo el firmware** (sin borrar `files/root/` ni desinstalar).
  4. Lanzamiento al frente en el dispositivo y ajuste básico de memoria.
  5. Monitor en tiempo real ([`monitor_idroid.sh`](monitor_idroid.sh)) de RAM, zRAM y logs.
- **Gráficos GPU (Adreno / Vulkan / Turnip):** parches locales en `gpu/patches/reims-vgpu/` y `gpu/patches/metal2vulkan/` (límite de memoria compartida independiente de IOSurface, presentación directa con `AHardwareBuffer` + `SYNC`, conversión YCbCr/XR10 y cachés de traducción/render).
- **Kernel y estabilidad:** ajustes en `kernel/` y `app/src/dev/idroid/panel/` (tasa de refresco, memoria del panel, manejo de procesos/jetsam y enlaces de video).
- **Herramientas y notas locales:**
  - [`docs/iphone14-verificacion.md`](docs/iphone14-verificacion.md) — notas técnicas de la verificación en el Infinix X6878.
  - [`scripts/launch-x6878.sh`](scripts/launch-x6878.sh) — script auxiliar para lanzar y ajustar `oom_score_adj` / `memory.swap.max` en un X6878 con root.
  - [`scripts/idroid-seguro.sh`](scripts/idroid-seguro.sh), [`scripts/idroid-panel.py`](scripts/idroid-panel.py) y `tools/control-vip/` — utilidades locales de diagnóstico.

---

## Cómo usarlo (clonar o bajar ZIP)

### Requisitos
- Mac con Xcode / iOS SDK (para invitados arm64e), Android Studio + Android SDK/NDK 29, Go y Rust/Cargo.
- Teléfono Android arm64 con Vulkan compatible (probado en **Infinix X6878**, 8 GB RAM aprox.) y depuración USB activa.

### Pasos
1. **Clona** el repositorio (o descarga el ZIP y ábrelo):
   ```sh
   git clone https://github.com/edwarward/iDroid-ittan-enfoCADO-AL-PHONE-14-iCLOUD-APPSTORE-FULLACCESS-adreno-metal2vulkan-cpu-link-turnip.git
   ```
2. **Abre la carpeta en Android Studio**.
3. Selecciona la configuración de ejecución **`Maestro_iDroid`** y pulsa **Run** (o ejecuta `./maestro.sh` desde la terminal).
4. Para solo desplegar/lanzar sin recompilar:
   ```sh
   ./maestro.sh --run-only
   ```
5. Para solo monitorear memoria y logs:
   ```sh
   ./maestro.sh --monitor
   ```

> **Protección de tu instalación:** `maestro.sh` usa `adb install -r` (conserva datos y firmware). Nunca uses `adb uninstall` ni `pm clear` si no quieres perder tu instalación de iOS.

---

## Qué NO se incluye en este repositorio

Por motivos legales, de seguridad y de tamaño:
- **Firmware de Apple** (`work/`, `.ipsw`, `.dmg`, `.aea`) — se prepara localmente en el dispositivo o con `tools/fwprep`.
- **Archivos de compilación y APKs** (`build/`, `*.apk`, `*.so`, `*.dylib`).
- **Archivos personales de cuenta o autorización** (por ejemplo `authorization.fpauth`, llaves, certificados, contraseñas o sesiones).

---

## Créditos y licencia

- **Proyecto base original:** **[tiann/iDroid](https://github.com/tiann/iDroid)** — Copyright (C) 2026 the iDroid authors.
- **Componentes de GPU de terceros:** `reims-vgpu` y `metal2vulkan` (los parches bajo `gpu/patches/` y `gpu/bundle/compat/` conservan sus licencias `GPL-2.0-or-later OR LGPL-3.0-or-later`).
- **`tools/fwprep/aea/`:** licencia MIT.
- **Resto del repositorio:** **[GNU General Public License v3.0 or later (GPL-3.0-or-later)](LICENSE)**.
- **Marcas registradas:** consulta [`TRADEMARKS.md`](TRADEMARKS.md). *iOS, iPhone, App Store e iCloud* son marcas de Apple Inc.; *Android* es marca de Google LLC. El nombre "iDroid" pertenece al proyecto original.

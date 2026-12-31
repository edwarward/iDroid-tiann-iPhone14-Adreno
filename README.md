# iDroid — Infinix Note 60 Pro 5G (`iPhone 14` Edition)

> **Gracias a [tiann/iDroid](https://github.com/tiann/iDroid) y a todos sus colaboradores** (`GPL-3.0-or-later`). Este es un fork personal independiente basado en su proyecto, enfocado **solo en iOS 27.2.1 para iPhone 14 (`iPhone14,7`)**. El código para los demás sistemas sigue ahí por si se usa en el futuro.

> **Aviso si descargas el APK ([Releases](https://github.com/edwarward/iDroid-ittan-enfoCADO-AL-PHONE-14-iCLOUD-APPSTORE-FULLACCESS-adreno-metal2vulkan-cpu-link-turnip/releases/latest)):** usa **únicamente la opción iPhone 14**. Las demás opciones no han sido probadas ni ajustadas en esta compilación.

---

## Equipo probado
- **Teléfono:** **Infinix Note 60 Pro 5G (`X6878`)** · Qualcomm `SM7635` (8 núcleos) · **Adreno 810** (Vulkan + `metal2vulkan` + `reims-vgpu`, Turnip opcional) · **8 GB RAM** + **~7.57 GB zRAM** (`lzo-rle`) · **1208×2644 @ 60/90/120/144 Hz** · Android 17 (API 37).
- **Compilado en:** **MacBook Air 15″ (Apple M3, 8 núcleos, 8 GB RAM, macOS 27.4)**.

---

## Capturas (modo oscuro, modo claro y botón flotante de 10 botones)

<p align="center">
  <img src="docs/screenshots/home-dark.png" alt="Pantalla de inicio iOS 27.2.1" width="220">
  &nbsp;
  <img src="docs/screenshots/app-library.png" alt="Biblioteca de apps" width="220">
  &nbsp;
  <img src="docs/screenshots/appstore-fortnite.png" alt="App Store" width="220">
</p>

<p align="center">
  <img src="docs/screenshots/quick-panel-colors.png" alt="Panel flotante de 10 botones con colores, tamaño y opacidad" width="220">
  &nbsp;
  <img src="docs/screenshots/icloud-sync-light.png" alt="iCloud en modo claro con panel vertical" width="220">
  &nbsp;
  <img src="docs/screenshots/software-update-light.png" alt="Actualización de software en modo claro" width="220">
</p>

<p align="center">
  <img src="docs/screenshots/iphone14-about.png" alt="Información iPhone 14 iOS 27.2.1" width="220">
  &nbsp;
  <img src="docs/screenshots/apple-account-icloud.png" alt="Cuenta de Apple e iCloud" width="220">
</p>

*(Nombre, correo, serie, MACs y red Wi-Fi difuminados por privacidad.)*

---

## Lo que incluye / trucos aplicados
- **Descarga directa:** [`idroidIphone14.apk` en Releases](https://github.com/edwarward/iDroid-ittan-enfoCADO-AL-PHONE-14-iCLOUD-APPSTORE-FULLACCESS-adreno-metal2vulkan-cpu-link-turnip/releases/latest) (no va dentro del árbol Git, igual que en el proyecto original; el APK va en Releases y el firmware **nunca** se incluye porque es software de Apple).
- **Botón flotante de 10 botones:** diseño horizontal/vertical, 5 colores, tamaño y opacidad ajustables, 48 dp, arrastre y menú rápido.
- **GPU y video (Adreno 810):** límite `Shared` de Metal ampliado hasta **384 MiB** (arregla fallos de video en Safari/YouTube/Chrome), presentación directa `AHardwareBuffer` + `SYNC`, conversión YCbCr/XR10 (BT.601/709/2020), `MediaCodec` AVC/HEVC y soporte 60/90/120/144 Hz.
- **Multitarea y RAM (`lmkd` / zRAM):** probado con **6 apps abiertas a la vez** sin cierres usando `swap_util_max=95`, `swap_free_low_percentage=5`, `vm.swappiness=100`, `vm.watermark_scale_factor=20`, `lru_gen/min_ttl_ms=1000` y `oom_score_adj` (`-1000` panel/gpuhost, `-350` launchd/SpringBoard/backboardd). Ver [`scripts/launch-x6878.sh`](scripts/launch-x6878.sh).
- **¿Por qué sale *"Este MacBook Pro 15″"* en Cuenta de Apple?** Porque `idroid-anisetted` envía `X-MMe-Client-Info: <MacBookPro13,3> ...` para la sesión Anisette; tu Mac real aparece aparte como **`MacBook Air 15″`**.

---

## Compilar y ejecutar en Android Studio (5 pasos)
1. Clona o baja el ZIP y abre la carpeta en **Android Studio**.
2. Elige **`Maestro_iDroid`** y pulsa **Run** (o ejecuta `./maestro.sh`):
   1. Detecta el teléfono por `adb`
   2. Compila lo que falte (`ikernel`, vGPU, `fwprep`, invitados, APK)
   3. Instala con `adb install -r` (cuida tu APK y firmware, **no borra datos**)
   4. Lanza iDroid al frente
   5. Abre el monitor en vivo ([`monitor_idroid.sh`](monitor_idroid.sh))
3. Atajos: `./maestro.sh --run-only` · `./maestro.sh --monitor` · notas técnicas en [`docs/iphone14-verificacion.md`](docs/iphone14-verificacion.md).

**No se incluye en Git:** firmware de Apple (`work/`), `build/` ni archivos privados (`authorization.fpauth`, claves, sesiones).

---

## Créditos y licencia
Basado en **[tiann/iDroid](https://github.com/tiann/iDroid)** (`GPL-3.0-or-later`, ver [`LICENSE`](LICENSE) y [`TRADEMARKS.md`](TRADEMARKS.md)), junto con `reims-vgpu` y `metal2vulkan` (`GPL-2.0-or-later OR LGPL-3.0-or-later`).

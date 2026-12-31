# iDroid — iPhone 14 Edition (`Infinix Note 60 Pro 5G`)

> **Basado en [tiann/iDroid](https://github.com/tiann/iDroid)** (`GPL-3.0-or-later`) y **[tiann/iAuth](https://github.com/tiann/iauth)**. Fork personal enfocado **solo en iOS 27.2.1 (`iPhone14,7`)**. El código de los demás sistemas sigue intacto para uso futuro.

> **Si descargas el APK ([Releases](https://github.com/edwarward/iDroid-tiann-iPhone14-Adreno/releases/latest)):** usa **únicamente la opción iPhone 14**. Las demás opciones no están probadas en esta compilación.

---

## Equipo probado
- **Android:** **Infinix Note 60 Pro 5G (`X6878`)** · Qualcomm `SM7635` (8 núcleos) · **Adreno 810** (Vulkan + `metal2vulkan` + `reims-vgpu`, Turnip opcional) · **8 GB RAM** + **~7.57 GB zRAM** (`lzo-rle`) · **1208×2644 @ 60/90/120/144 Hz** · Android 17 (API 37).
- **Mac de compilación:** **MacBook Air 15″ (Apple M3, 8 núcleos, 8 GB RAM, macOS 27.4)**.

---

## Capturas

### iOS 27.2.1 en el Infinix Note 60 Pro 5G
| Inicio (oscuro) | Biblioteca de apps | App Store |
| :---: | :---: | :---: |
| <img src="docs/screenshots/home-dark.png" width="230" alt="Inicio oscuro"> | <img src="docs/screenshots/app-library.png" width="230" alt="Biblioteca de apps"> | <img src="docs/screenshots/appstore-fortnite.png" width="230" alt="App Store"> |

### Modo claro, modo oscuro y botón flotante de 10 botones
| 10 botones + colores / tamaño | iCloud (modo claro + vertical) | iOS 27 Beta (logo + horizontal) |
| :---: | :---: | :---: |
| <img src="docs/screenshots/quick-panel-colors.png" width="230" alt="Panel de 10 botones y colores"> | <img src="docs/screenshots/icloud-sync-light.png" width="230" alt="iCloud modo claro"> | <img src="docs/screenshots/software-update-light.png" width="230" alt="Logo iOS 27 en Actualización de software"> |

### Identidad iPhone 14 e iCloud
| Información (iOS 27.2.1) | Cuenta de Apple e iCloud |
| :---: | :---: |
| <img src="docs/screenshots/iphone14-about.png" width="230" alt="Información iPhone 14"> | <img src="docs/screenshots/apple-account-icloud.png" width="230" alt="Cuenta de Apple e iCloud"> |

### Android Studio + `Maestro_iDroid` (monitor RAM / zRAM / logs en vivo)
| App Store Arcade + Monitor | Safari + Monitor | README + Biblioteca |
| :---: | :---: | :---: |
| <img src="docs/screenshots/android-studio-maestro.png" width="280" alt="Android Studio Maestro_iDroid"> | <img src="docs/screenshots/android-studio-safari.png" width="280" alt="Android Studio con Safari"> | <img src="docs/screenshots/android-studio-colorful.png" width="280" alt="Android Studio con README"> |

*(Datos personales — nombre, correo, serie, MACs, Wi-Fi y usuario local — difuminados por privacidad.)*

---

## Apple Account, iCloud y App Store (`tiann/iAuth`)
Para iniciar sesión en **Cuenta de Apple, iCloud y App Store** directamente en el dispositivo (sin Mac conectado), usa **[tiann/iAuth](https://github.com/tiann/iauth)** (`dev.idroid.ext.appleauth`, guía en [iauth.cc](https://iauth.cc/)):
1. En ajustes de iDroid (Android): instala el bootstrap en **Package environment** y activa **Enable tweak injection**.
2. En **Irisin** agrega `https://iauth.cc/`, instala **ElleKit** e **iDroid Apple Auth** (`dev.idroid.ext.appleauth`) y reinicia iDroid.
3. *(Opcional)* Para apps cifradas de App Store (`cryptid=1`), importa tu propio `authorization.fpauth` desde la app **iAuth** (**no** se incluye ni debe compartirse).
4. **¿Por qué sale *"Este MacBook Pro 15″"* en la Cuenta de Apple?** Porque `idroid-anisetted` envía `X-MMe-Client-Info: <MacBookPro13,3> ...` para la sesión Anisette; tu Mac real aparece aparte como **`MacBook Air 15″`**.

---

## Ajustes / trucos aplicados
- **Botón flotante de 10 botones:** horizontal o vertical, 5 colores, tamaño y opacidad ajustables, 48 dp, arrastre y menú rápido.
- **GPU y video (Adreno 810):** límite `Shared` de Metal hasta **384 MiB**, presentación directa `AHardwareBuffer` + `SYNC`, conversión YCbCr/XR10 (BT.601/709/2020), `MediaCodec` AVC/HEVC y 60/90/120/144 Hz.
- **Multitarea / RAM (`lmkd` + zRAM):** probado con **6 apps simultáneas** sin cierres usando `swap_util_max=95`, `swap_free_low_percentage=5`, `vm.swappiness=100`, `vm.watermark_scale_factor=20`, `lru_gen/min_ttl_ms=1000` y `oom_score_adj` (`-1000` panel/gpuhost, `-350` launchd/SpringBoard/backboardd). Ver [`scripts/launch-x6878.sh`](scripts/launch-x6878.sh).

---

## Uso rápido en Android Studio (5 pasos)
1. **Clona** o baja el ZIP y ábrelo en **Android Studio**:
   ```sh
   git clone https://github.com/edwarward/iDroid-tiann-iPhone14-Adreno.git
   ```
2. Selecciona **`Maestro_iDroid`** y pulsa **Run** (o `./maestro.sh`): detecta el teléfono → compila → instala con `adb install -r` (cuida tu APK y firmware) → lanza al frente → abre [`monitor_idroid.sh`](monitor_idroid.sh).
3. Atajos: `./maestro.sh --run-only` · `./maestro.sh --monitor` · notas en [`docs/iphone14-verificacion.md`](docs/iphone14-verificacion.md).
4. **APK listo para instalar:** [`idroidIphone14.apk` en Releases](https://github.com/edwarward/iDroid-tiann-iPhone14-Adreno/releases/latest). *(El firmware de Apple `work/`, `build/` y `authorization.fpauth` nunca se suben al repositorio.)*

---

## Créditos y licencia
- **[tiann/iDroid](https://github.com/tiann/iDroid)** y todos sus colaboradores — `GPL-3.0-or-later` ([`LICENSE`](LICENSE), [`TRADEMARKS.md`](TRADEMARKS.md)).
- **[tiann/iAuth](https://github.com/tiann/iauth)** ([iauth.cc](https://iauth.cc/)) — compatibilidad Apple Account / iCloud / App Store (`GPL-3.0-or-later`).
- **`reims-vgpu`** y **`metal2vulkan`** — parches bajo `GPL-2.0-or-later OR LGPL-3.0-or-later`.

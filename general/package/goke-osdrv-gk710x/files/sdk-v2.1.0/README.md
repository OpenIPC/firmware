# GK710X Linux SDK v2.1.0 set (gk7102ca)

Goke's GK710X Linux SDK v2.1.0, as published in
https://github.com/i-lnk/SDK_4_GK7102x at commit
d43c697e02747b90fedd2770b5b583f46f804bc8: a split zip (`SDK.zip`,
`SDK.z01`..`SDK.z18`) holding `SDK/gk710x-linux.tar.bz2`.
`gk710x-linux.tar.bz2` sha256 `ddb4c00938fa3603ca589dcdc853eeb4bb2791a6a218eac88f3a9a90b36bf4d8`.

Files are byte-for-byte copies, except `sensor/gc2033_hw.bin`, whose 1080p
frame rate is changed (see "1080p is 15 fps on GK7102C-A"); nothing is
rebuilt. All but `kmod/hal.ko` and `sensor/gc2033.bin` come from that
tarball (see below for them). The SDK's
libadi says `GOKE ADI: R(17041)` and `media.ko` reports `v2.1.0 #svn
r17085`. These are the vendor's binaries, distributed as the rest of this
package's prebuilt modules are.

| File here | Path in gk710x-linux.tar.bz2 | sha256 |
|---|---|---|
| `kmod/hw_crypto.ko` | `gk710x-linux/linux/kernel/drv/hw_crypto/hw_crypto.ko` | `cd339c05bd942297cf90b65f162bd82272c562550307f330c0dbed9e39a1d9b2` |
| `kmod/media.ko` | `gk710x-linux/linux/kernel/drv/media/media.ko` | `a7a7e6daeb73905fb773ed268f15465183d70dd88d61b5c099e8d40d5961bee5` |
| `kmod/audio.ko` | `gk710x-linux/linux/kernel/drv/audio/audio.ko` | `d40234d32b5d74e27f409fd350796b73bf2ca1389d004c58ef789634be4d55c5` |
| `kmod/i2s.ko` | `gk710x-linux/linux/kernel/drv/i2s/i2s.ko` | `e0737edc7ae323d195810b1dd8cd2b53191ad28f1ab0d48c34225b76ad2478f4` |
| `kmod/sensor.ko` | `gk710x-linux/linux/kernel/drv/sensors/sensor/sensor.ko` | `f69f8aef41de083732fb9e9266c6dd5418f70c88390201f0404c426d89cfe1db` |
| `sensor/gc1034_ex.ko` | `gk710x-linux/linux/kernel/drv/sensors/gc1034_ex/gc1034_ex.ko` | `05fe3c2caa0759198eeef6a96bf2409ea539eeba0829619b1d52a1eb5ffc1052` |
| `sensor/sc1135_ex.ko` | `gk710x-linux/linux/kernel/drv/sensors/sc1135_ex/sc1135_ex.ko` | `84f286911d52f1ffb8212ce30136822ad8b135dedf98ec202a0cd4f57f614ef3` |
| `sensor/ov9732_hw.bin` | `gk710x-linux/imageC/sensor_drv/bin/ov9732_hw.bin` | `0d5bf07d7378d0d9eb59961dce22d9e5a8c8b398cbe75f23dd3be4dcb3356083` |
| `sensor/ov9732.bin` | `gk710x-linux/imageC/sensor_params/configs/sensors/ov9732.bin` | `8d3f392c521c0b7f2622387136e3abf8709f5ddd4e705104ab73e73aface8b65` |
| `sensor/gc2033_hw.bin` | `gk710x-linux/imageC/sensor_drv/bin/gc2033_hw.bin` | `ba31f05a02229a8297c2a1fa23f28ed2f4118fa491d4fb0155cf875c167f6535` (in the tarball: `d5a83702d6cddeec5528a18202f8bde445310581b5a1125a556b55a135e7da2c`) |
| `lib/libadi.so` | `gk710x-linux/adi/lib/uClibc/libadi.so` | `c75900486764fd12d1040e56fdeed1e5f2c21c96d0a4b2800a11b4ac320ec260` |
| `lib/libimage.so` | `gk710x-linux/imageC/image_lib/lib/uClibc/libimage.so` | `278527ec31c47a131ac94c20c23d3af7409093b4de9b143ed2b972e807cda420` |
| `fw/gk_fw_7102c_a.bin` | `gk710x-linux/linux/kernel/drv/firmware/gk_fw_7102c_a.bin` | `6e584316db2034e1cb61462076e7b644f8b525568480ed34325323f77d5e98d8` |
| `sensor_params/color_matrix.bin` | `gk710x-linux/image/sensor_params/configs/color_matrix.bin` | `fac0da6033c5f80ee86263f0e255ab06cc84f98105df9369cea1bd737fc9452e` |
| `sensor_params/color_reg.bin` | `gk710x-linux/image/sensor_params/configs/color_reg.bin` | `344cda91844e10194b869d56be897633a7905588fa351375e7d8f8709e94126c` |
| `sensor_params/lens_shading.bin` | `gk710x-linux/image/sensor_params/configs/lens_shading.bin` | `9dc23a6761f3fd96d7febd8d34e0b9783359247940721619fd8e739e944d1fa5` |

An image with `BR2_PACKAGE_GOKE_OPENSDK`, as gk7102ca_lite is, does not carry
`kmod/hal.ko`, `kmod/hw_crypto.ko` and `kmod/media.ko`: it has OpenGoke's in
their place, and the build only takes the key of the DSP firmware out of this
`media.ko`. The images that OpenIPC/builder makes for single cameras still
install them.

The three `sensor_params` files are the ISP parameters libimage loads from
`/etc/sensors` at startup; without them it fails with `no ISP parameters
for sensor jxf37` (-8015) even with `jxf37.bin` on the image.

The two OV9732 files are for gk7102ca (OpenIPC/firmware#3255). `sensor.ko`
drives the OV9732 alone, so there is no `ov9732_ex.ko`.
- `ov9732_hw.bin` is the SDK's build of
  `gk710x-linux/imageC/sensor_drv/drv/ov9732_reg_tbl.c` (`$Id:
  ov9732_reg_tbl.c 11914 2017-05-08`, `file_date 0x20161014`), which is in
  the same tarball.
- `ov9732.bin` holds the imageC ISP parameters, and the SDK ships no
  generator for them.

On an SDK change, copy both again from the new tarball rather than
rebuilding them. The older `files/sensor/config/ov9732.bin` (2022) is a
different format and stays with the other gk710x images.

## GC2033 and MIS2003

Both are driven by `sensor.ko` alone, as the OV9732 is: there is no
`gc2033_ex.ko` or `mis2003_ex.ko` in this set.

- `sensor/gc2033_hw.bin` is the SDK's build of
  `gk710x-linux/imageC/sensor_drv/drv/gc2033_reg_tbl.c` (`file_date
  0x20161117`), which is in the same tarball, with its two 1080p modes at
  15 fps.
- `sensor/gc2033.bin` (sha256
  `b52372aad0654993fca6df1d7e1c919ddb84374244f53f6f21ceb0fc090008fa`) is
  not in the tarball: the SDK's imageC set has no GC2033 ISP parameters,
  and its prebuilt GK7102C rootfs trees only link `gc2033.bin` from a
  config partition the SDK does not include. This copy is the one the
  OpenIPC/builder profile `gk7102ca_lite_vstarcam-g8896wip` has carried
  since 2024, byte for byte. It has the imageC v2.1.0 layout (the same
  ISP block size, `0x13b54`, as every `imageC/sensor_params` file here),
  and no generator exists for it.
- `mis2003.bin` and `mis2003_hw.bin` are installed from
  `files/sensor/config`, where they have been since 2023. `mis2003_hw.bin`
  has its two 1080p modes at 15 fps; before that change they were
  byte-identical to the MIS2003 pair a shipping GK7102C camera
  (393-2M-4G) carries next to the `jxf37` pair this package already
  installs, on the same `media.ko` r17085, and to the pair the
  OpenIPC/builder profile `gk7102ca_lite_umea-qc01x` carries. The
  `_hw.bin` has the `CPIG` header version `0x20170210` that this
  `sensor.ko` checks, and the ISP block size is the imageC v2.1.0 one.

## 1080p is 15 fps on GK7102C-A

`gadi_vi_set_params` in this `libadi.so` answers -17005 (`set vi params
failed, not support`) on chip id 7, GK7102C-A, when the mode is 1920x1080
and faster than 15 fps, and there is no video. The SDK's own
`jxf37_reg_tbl.c` has 15 in `.max_fps` and `.auto_fps`; its
GC2033 table, and the MIS2003 and GC2053 ones added in 2023, had 30 and 25.
Both fields of both 1080p modes are 15 fps in all three now, and nothing
else in the files differs. A 1080p table added here needs the same.

| Offset (32-bit little-endian) | Field | Was | Is |
|---|---|---|---|
| `0x2538`, `0x2540` | mode 0 `.max_fps`, `.auto_fps` | 17066667 (30 fps) | 34133333 |
| `0x2788`, `0x2790` | mode 1 `.max_fps`, `.auto_fps` | 20480000 (25 fps) | 34133333 |

| File | sha256 before | sha256 now |
|---|---|---|
| `sensor/gc2033_hw.bin` | `d5a83702d6cddeec5528a18202f8bde445310581b5a1125a556b55a135e7da2c` | `ba31f05a02229a8297c2a1fa23f28ed2f4118fa491d4fb0155cf875c167f6535` |
| `files/sensor/config/mis2003_hw.bin` | `ab72474e6e682eb1844876224aa3f7e1924ef26ca768d37ab7c20bb917497ca8` | `b1b4798887422da80865956e12f15780f3560642ffc2ee83a868502c1a25d8d5` |
| `files/sensor/config/gc2053_hw.bin` | `4e97eeb955e3bd7ade476f7cc636f53a6bf99524f659fb1f2c12f78806fd17b9` | `f8b4ba2ad551bc7cd73a53c88c794ffd03dcd9f77406fb6d2b02637974dde31c` |

## GC2053

Installed from `files/sensor/config`, where the pair has been since 2023.
`sensor.ko` drives it alone; there is no `gc2053_ex.ko` in this set. The
`_hw.bin` has the `CPIG` header version `0x20170210` that this `sensor.ko`
checks.

The SDK has the source of this table's generation,
`gk710x-linux/image/sensor_drv/drv/gc2053_reg_tbl.c`. Its own build of it
(`image/sensor_drv/bin/gc2053_hw.bin`, sha256
`5e4d88eecd2a2a0d9b481e713b641cfbb2d5077735619fc064ffd8f0a99fa9c4`) differs
from the 2023 copy in ten bytes, none of them a frame time. The 15 fps frame time is in the
section above.

## `kmod/hal.ko`

sha256 `fc3326118dda2f6f6e6ef123d3f33894bfa0a7b8a6301e715b925798f1bf976e`.
The module a shipping GK7102C camera (393-2M-4G, kernel `3.4.43-gk #40`
of 2020-05-21) carries as `hal.ko.lzma`, decompressed and otherwise
unchanged (OpenIPC/firmware#3086). It is the same v2.1.0 build as the SDK's
(`d12a493f…`), and differs from it in one function, `HAL_DSP_GetChipId`.

For a GK7102C die (`C201`), the SDK's module answers GK7102C-A (7) only when
GPIO39 and GPIO40 both read high, and GK7102C (5) otherwise. On the
393-2M-4G GPIO39 is low from U-Boot on, so it answered 5, libadi refused
`gk_fw_7102c_a.bin` (`chip and firmware not match`, -19015), and there was
no video. The vendor's module answers 7 for every `C201` die and leaves the
two pins alone, which is what that camera shipped with; the C-A firmware
runs on it, and majestic streams.

To check that claim: disassemble both modules (`objdump -d`) and compare
them function by function with addresses and literal-pool offsets masked.
Only `HAL_DSP_GetChipId` differs. Where the GPIO test fails, the SDK
module writes the `C201` signature and returns 5; this one writes `A201`
and returns 7. Neither module ships with source; the SDK's is a prebuilt
binary too.

Two repairs produce the vendor behaviour. Restore the vendor module
above, or patch the SDK blob in place, two instructions inside
`HAL_DSP_GetChipId`:

- offset `0xd3c`: `34 30 9f e5` -> `44 30 9f e5` (`ldr r3, [pc, #52]` ->
  `[pc, #68]`: load the `A201` signature literal instead of the `C201`
  one), and
- offset `0xd44`: `05 00 a0 e3` -> `07 00 a0 e3` (`mov r0, #5` ->
  `mov r0, #7`, the chip id answered when the strap pins read low).

The install recipe of this package checks `kmod/hal.ko` against the
vendor sha256 and refuses anything else, so a re-import of the SDK set
fails the image build instead of silently taking video away.

A die answering 5 has no working firmware in this set. The image carries
only `gk_fw_7102c_a.bin`, which libadi refuses for 5, and the SDK's
`gk_fw_7102c.bin` fails to start (`update fw failed`) with this
`media.ko` on the same board. So answering 7 costs no GK7102C board
anything it had.

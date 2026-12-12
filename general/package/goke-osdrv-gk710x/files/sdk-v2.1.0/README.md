# GK710X Linux SDK v2.1.0 set (gk7102ca)

Goke's GK710X Linux SDK v2.1.0, as published in
https://github.com/i-lnk/SDK_4_GK7102x at commit
d43c697e02747b90fedd2770b5b583f46f804bc8: a split zip (`SDK.zip`,
`SDK.z01`..`SDK.z18`) holding `SDK/gk710x-linux.tar.bz2`.
`gk710x-linux.tar.bz2` sha256 `ddb4c00938fa3603ca589dcdc853eeb4bb2791a6a218eac88f3a9a90b36bf4d8`.

Files are byte-for-byte copies; nothing is rebuilt or patched. All but
`kmod/hal.ko` come from that tarball (see below for it). The SDK's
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
| `lib/libadi.so` | `gk710x-linux/adi/lib/uClibc/libadi.so` | `c75900486764fd12d1040e56fdeed1e5f2c21c96d0a4b2800a11b4ac320ec260` |
| `lib/libimage.so` | `gk710x-linux/imageC/image_lib/lib/uClibc/libimage.so` | `278527ec31c47a131ac94c20c23d3af7409093b4de9b143ed2b972e807cda420` |
| `fw/gk_fw_7102c_a.bin` | `gk710x-linux/linux/kernel/drv/firmware/gk_fw_7102c_a.bin` | `6e584316db2034e1cb61462076e7b644f8b525568480ed34325323f77d5e98d8` |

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

A die answering 5 has no working firmware in this set. The image carries
only `gk_fw_7102c_a.bin`, which libadi refuses for 5, and the SDK's
`gk_fw_7102c.bin` fails to start (`update fw failed`) with this
`media.ko` on the same board. So answering 7 costs no GK7102C board
anything it had.

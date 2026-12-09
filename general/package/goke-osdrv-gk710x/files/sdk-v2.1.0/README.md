# GK710X Linux SDK v2.1.0 set (gk7102ca)

Goke's GK710X Linux SDK v2.1.0, as published in
https://github.com/i-lnk/SDK_4_GK7102x at commit
d43c697e02747b90fedd2770b5b583f46f804bc8: a split zip (`SDK.zip`,
`SDK.z01`..`SDK.z18`) holding `SDK/gk710x-linux.tar.bz2`.
`gk710x-linux.tar.bz2` sha256 `ddb4c00938fa3603ca589dcdc853eeb4bb2791a6a218eac88f3a9a90b36bf4d8`.

Files are byte-for-byte copies; nothing is rebuilt or patched. The SDK's
libadi says `GOKE ADI: R(17041)` and `media.ko` reports `v2.1.0 #svn
r17085`. These are the vendor's binaries, distributed as the rest of this
package's prebuilt modules are.

| File here | Path in gk710x-linux.tar.bz2 | sha256 |
|---|---|---|
| `kmod/hal.ko` | `gk710x-linux/linux/kernel/drv/hal/hal.ko` | `d12a493fb04bdd5d3acca11e3c86f7dd35ae15d7727e26f751e7e921e45257d0` |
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

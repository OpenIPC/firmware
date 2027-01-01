#!/usr/bin/env python3
"""
patch-vendor-code.py <lib.so>... -- repair three faults in the infinity3 vendor
libraries, which come without source.

Each repair replaces one piece of code by another of the same length. A library
this has no repair for, or another build of one it has, is refused. Running it
again is a no-op.

libcamera.so, IspPollDeinit(): IspPollInit() opens /dev/isp and an epoll
descriptor that watches it, and only the first was closed. Every restart of the
ISP inside one process, which is what a settings reload is, left one more
descriptor open. Taking the address directly instead of through the GOT makes
room for the second close:

	push	{r4, lr}
	ldr	r4, =strCameraInfo + 344 - .	@ /dev/isp, epoll, ..., buffer
	add	r4, pc
	ldr	r0, [r4]
	blx	IspSysClose
	ldr	r0, [r4, #4]
	blx	IspSysClose
	ldr	r0, [r4, #24]
	pop.w	{r4, lr}
	b.w	IspSysFree

libcamera.so, libcamera_ReleaseDBGBuffer(): cameraOpenEX() starts the thread that
computes exposure and white balance, and then freed the settings buffer that
thread writes its results to. glibc leaves a freed block of this size mapped;
musl can unmap it at once or give it to someone else, and majestic died during
the start. The buffer is now cleared and kept. Readers see zeros after that
call, as they did, and the next start uses the same buffer:

	movs	r1, #0
	ldr.w	r2, [r4, #176]			@ its size
	blx	memset
	b.n	<return>

libOMX_VSRC.so, omx_videosrc_component_MessageHandler(): the main stream's DMA
writes one frame for each trigger. A buffer that arrives triggers it only if the
port's semaphore is up, and enabling the port raised the semaphore without
looking for buffers that had arrived before. When all of them had, nobody
triggered the first frame, no frame ever finished, and the stream had no video
until the next restart. The port now looks, as the library's own SetConfig
does. The code takes the place of a trace message that follows the tsem_up():

	if (port->format == 120 && port->tunnelled == 1 &&
	    getquenelem(port->queue) && tsem_semval(port->sem) &&
	    !tsem_timed_down(port->sem, 1))
		videosrc_do_trigger_SCLDMA(priv, port->queue->first->data);

Whoever takes the semaphore triggers, so there is one trigger, not two.
"""

import hashlib
import os
import sys

# library: (SHA-256 of the vendor's file, [(offset, vendor's code, repaired code)])
REPAIRS = {
    "libcamera.so": (
        "338dbe938f94292d098a80665c6db0998cc65c99d92673ebe49b31690ded4f86",
        [
            (0x7e02, bytes.fromhex(
                "fff7e4ecd4f8b0500320094a"),
             bytes.fromhex(
                "0021d4f8b020fff754ea0be0")),
            (0x8300, bytes.fromhex(
                "074b084a7b4410b59c58d4f85801fff726ead4f87001bde81040"
                "fff755ba00bf9ca10200d0030000"),
             bytes.fromhex(
                "10b5074c7c442068fff728ea6068fff726eaa069bde81040fff7"
                "56ba00bf00bf20b4020000000000")),
        ],
    ),
    "libOMX_VSRC.so": (
        "436c80add4f4ea3637a8b8209155acfc55c69ea925587eb3bf6b2acbca431dd3",
        [
            (0xb6ec, bytes.fromhex(
                "0b98036813f0410f02d1002b7ff47caddff8d435fb581b68d907"
                "7ff575ad00200546f8f720ecdff8c8358046e0208946fb581f68"
                "f9f770e9dff8d41542468de841004b4638467944f8f7d2ef5de5"),
             bytes.fromhex(
                "b9f87c31782b1ad1d9f87430012b16d1d9f84400f8f74eef88b1"
                "d9f8f001f8f76aec60b10121d9f8f001f8f794ec30b9d9f84430"
                "40461b685968f8f7e6effff763bd00bf00bf00bf00bf00bf00bf")),
        ],
    ),
}


def repair(path):
    name = os.path.basename(path)
    if name not in REPAIRS:
        sys.exit(f"patch-vendor-code: no repair for {name}")
    digest, repairs = REPAIRS[name]
    with open(path, "rb") as f:
        data = f.read()
    vendor = repaired = data
    for offset, old, new in repairs:
        end = offset + len(old)
        if data[offset:end] not in (old, new):
            sys.exit(f"patch-vendor-code: {path} is not the build this was written for")
        vendor = vendor[:offset] + old + vendor[end:]
        repaired = repaired[:offset] + new + repaired[end:]
    # The repaired code holds addresses, so the whole file has to be the known one.
    if hashlib.sha256(vendor).hexdigest() != digest:
        sys.exit(f"patch-vendor-code: {path} is not the build this was written for")
    if data != repaired:
        with open(path, "wb") as f:
            f.write(repaired)


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("usage: patch-vendor-code.py <lib.so>...")
    for lib in sys.argv[1:]:
        repair(lib)

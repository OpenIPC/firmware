#!/usr/bin/env python3
"""
close-isp-epoll.py <libcamera.so> -- close the epoll descriptor the vendor's
camera library leaks.

IspPollInit() opens /dev/isp and an epoll descriptor that watches it;
IspPollDeinit() closes only the first. Every restart of the ISP inside one
process, which is what a settings reload is, leaves one more descriptor open.

There is no source for the library, so IspPollDeinit() is rewritten in place.
It takes the address of the two descriptors directly instead of through the
GOT, which makes room for the second close in the same 40 bytes:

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

Any other library is refused. Running it again is a no-op.
"""

import sys

OFFSET = 0x8300
OLD = bytes.fromhex(
    "074b084a7b4410b59c58d4f85801fff7"
    "26ead4f87001bde81040fff755ba00bf"
    "9ca10200d0030000")
NEW = bytes.fromhex(
    "10b5074c7c442068fff728ea6068fff7"
    "26eaa069bde81040fff756ba00bf00bf"
    "20b4020000000000")


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: close-isp-epoll.py <libcamera.so>")
    path = sys.argv[1]
    with open(path, "rb") as f:
        data = f.read()
    code = data[OFFSET:OFFSET + len(OLD)]
    if code == NEW:
        return
    if code != OLD:
        sys.exit(f"close-isp-epoll: {path} is not the libcamera.so this was written for")
    with open(path, "wb") as f:
        f.write(data[:OFFSET] + NEW + data[OFFSET + len(NEW):])


if __name__ == "__main__":
    main()

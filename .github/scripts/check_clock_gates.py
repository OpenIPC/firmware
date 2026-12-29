#!/usr/bin/env python3
"""Find clock gates that Linux will turn off although somebody may need them.

At the end of boot clk_disable_unused() turns off every running clock that no
driver has enabled.  The HiSilicon vendor modules use their blocks without the
clock framework, so a gate that a clock driver registers and nobody names is
turned off under them: hi3516ev300_neo hung that way in open_sys.ko
(OpenIPC/firmware#3399).

For one neo build this lists the gates which
  - the build's clock driver registers,
  - no enabled device tree node consumes, and
  - carry neither CLK_IGNORE_UNUSED nor CLK_IS_CRITICAL,
and fails when one of them is not in clock_gates_reviewed.txt with a reason.
An entry there that no longer matches a gate fails too, so the list can not
go stale.

    check_clock_gates.py --soc hi3516ev300 --linux output/build/linux-custom
        [--target output/target] [--dtbs DIR] [--reviewed FILE] [--list]

With --target, a gate excused by "no vendor module is loaded" fails once the
image has a load_hisilicon.

A new HiSilicon neo board has to be added to BUILDS.
"""
import argparse
import os
import re
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# SoC of the neo build: (clock driver, device tree), None = its device tree
# enables no CRG clock controller, so Linux knows none of its gates.
BUILDS = {
    "hi3516av100": ("crg-hi3516av100", "hi3516av100-demb"),
    "hi3516av200": ("clk-hi3519", "hi3519v101-demb"),
    "hi3516av300": ("clk-hi3516dv300", "hi3516dv300-demb"),
    "hi3516cv100": (None, "hi3516cv100-demb"),
    "hi3516cv200": ("crg-hi3516cv200", "hi3516cv200-demb"),
    "hi3516cv300": ("crg-hi3516cv300", "hi3516cv300-demb"),
    "hi3516ev300": ("crg-hi3516ev200", "hi3516ev300-demb"),
    "hi3520dv200": (None, "hi3520dv200-generic"),
}
KEEP = {"CLK_IGNORE_UNUSED", "CLK_IS_CRITICAL"}
NOT_LOADED = "no vendor module is loaded"


def strip_comments(s):
    return re.sub(r"/\*.*?\*/|//[^\n]*", " ", s, flags=re.S)


def defines(text):
    return dict(re.findall(r"^[ \t]*#define[ \t]+(\w+)[ \t]+(.+?)[ \t]*$",
                           strip_comments(text), flags=re.M))


def number(expr, macros, depth=0):
    expr = re.sub(r"\b([A-Za-z_]\w*)\b",
                  lambda m: str(number(macros[m[1]], macros, depth + 1))
                  if m[1] in macros and depth < 8 else m[1], expr)
    expr = re.sub(r"\b(0x[0-9a-fA-F]+|\d+)[uUlL]+\b", r"\1", expr)
    if not re.fullmatch(r"[0-9a-fA-Fx\s()+\-*|<>&~]+", expr):
        raise ValueError("cannot evaluate %r" % expr)
    return int(eval(expr, {"__builtins__": {}}))


def gates(src, macros):
    """The entries of every 'struct hisi_gate_clock x[] = { {...}, ... };'"""
    out = []
    src = strip_comments(src)
    for arr in re.finditer(r"struct\s+hisi_gate_clock\s+\w+\[\]\s*(?:__initdata\s*)?="
                           r"\s*\{(.*?)\n\};", src, flags=re.S):
        for ent in re.findall(r"\{([^{}]*)\}", arr[1]):
            f = [x.strip() for x in ent.split(",")]
            if len(f) < 6:
                raise ValueError("cannot parse gate entry %r" % ent)
            out.append({"id": number(f[0], macros), "name": f[1].strip('"'),
                        "flags": set(re.findall(r"CLK_\w+", f[3])),
                        "off": number(f[4], macros), "bit": number(f[5], macros)})
    return out


def read_dtb(path):
    """(node path -> {property: bytes}) of a flattened device tree"""
    b = open(path, "rb").read()
    magic, _, struct_off, str_off = struct.unpack(">4I", b[:16])
    if magic != 0xd00dfeed:
        raise ValueError("%s is not a device tree blob" % path)
    p, stack, nodes = struct_off, [], {}
    while True:
        tok = struct.unpack(">I", b[p:p + 4])[0]
        p += 4
        if tok == 1:
            e = b.index(b"\0", p)
            stack.append(b[p:e].decode())
            nodes["/".join(stack) or "/"] = {}
            p = (e + 4) & ~3
        elif tok == 2:
            stack.pop()
        elif tok == 3:
            n, name = struct.unpack(">2I", b[p:p + 8])
            e = b.index(b"\0", str_off + name)
            nodes["/".join(stack) or "/"][b[str_off + name:e].decode()] = \
                b[p + 8:p + 8 + n]
            p = (p + 8 + n + 3) & ~3
        elif tok == 9:
            return nodes


def cells(v):
    return list(struct.unpack(">%dI" % (len(v) // 4), v))


def enabled(nodes, path):
    parts = path.split("/")
    return all(nodes["/".join(parts[:i]) or "/"].get("status", b"okay\0")
               in (b"okay\0", b"ok\0") for i in range(1, len(parts) + 1))


def consumed(nodes):
    """{(compatible of the provider, clock id)} named by an enabled node"""
    by_handle = {cells(n["phandle"])[0]: n for n in nodes.values()
                 if "phandle" in n}
    used = set()
    for path, node in nodes.items():
        if not enabled(nodes, path):
            continue
        # assigned-clocks only set a rate or a parent, they enable nothing
        c = cells(node["clocks"]) if "clocks" in node else []
        while c:
            prov = by_handle.get(c.pop(0))
            if prov is None:
                raise ValueError("%s: unknown clock provider" % path)
            n = cells(prov.get("#clock-cells", b"\0\0\0\0"))[0]
            args, c = c[:n], c[n:]
            for comp in prov["compatible"].split(b"\0"):
                used.add((comp.decode(), args[0] if args else None))
    return used


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--linux", required=True, help="kernel source tree")
    ap.add_argument("--dtbs", help="default: the build's own, under --linux")
    ap.add_argument("--soc", required=True)
    ap.add_argument("--target", help="the image's root directory")
    ap.add_argument("--reviewed",
                    default=os.path.join(HERE, "clock_gates_reviewed.txt"))
    ap.add_argument("--list", action="store_true", help="print, never fail")
    a = ap.parse_args()

    if a.soc not in BUILDS:
        sys.exit("%s: not in BUILDS of %s, name its clock driver and device "
                 "tree there" % (a.soc, os.path.basename(__file__)))
    a.driver, dtb = BUILDS[a.soc]
    a.dtb = "%s/%s.dtb" % (a.dtbs or a.linux + "/arch/arm/boot/dts/hisilicon",
                           dtb)
    if a.driver is None:
        nodes = read_dtb(a.dtb)
        crg = [c for p, n in nodes.items() if enabled(nodes, p)
               for c in n.get("compatible", b"").decode().split("\0")
               if c.startswith("hisilicon,") and re.search("crg|clock", c)]
        if crg:
            sys.exit("%s: the device tree has a clock controller now (%s): "
                     "name its driver in BUILDS" % (a.soc, crg[0]))
        print("%s: no clock driver, Linux turns no gate off" % a.soc)
        return 0
    src = open("%s/drivers/clk/hisilicon/%s.c" % (a.linux, a.driver)).read()
    macros = {}
    for inc in re.findall(r"#include <(dt-bindings/[^>]+)>", src):
        macros.update(defines(open("%s/include/%s" % (a.linux, inc)).read()))
    macros.update(defines(src))
    comps = set(re.findall(r'"(hisilicon,[\w-]+(?:crg|clock)[\w-]*)"', src))
    all_gates = gates(src, macros)
    if not all_gates or not comps:
        sys.exit("%s: found no gates or no compatible, the driver changed "
                 "shape and this script must follow" % a.driver)
    used = consumed(read_dtb(a.dtb))
    if not any(c in comps for c, _ in used):
        sys.exit("%s: nothing consumes a clock of %s, wrong pair?"
                 % (a.dtb, a.driver))
    used = {i for c, i in used if c in comps}
    loose = [g for g in all_gates
             if g["id"] not in used and not g["flags"] & KEEP]
    if a.list:
        for g in loose:
            print("%s %s 0x%x.%d" % (a.soc, g["name"], g["off"], g["bit"]))
        print("# %s: %d gates, %d nobody holds" % (a.soc, len(all_gates),
                                                  len(loose)), file=sys.stderr)
        return 0

    reviewed = {}
    for n, line in enumerate(open(a.reviewed), 1):
        f = line.split(None, 2)
        if f and not f[0].startswith("#"):
            if len(f) < 3:
                sys.exit("%s:%d: SOC GATE REASON expected" % (a.reviewed, n))
            if f[0] == a.soc:
                reviewed[f[1]] = f[2].strip()
    names = {g["name"] for g in loose}
    bad = 0
    for g in loose:
        if g["name"] not in reviewed:
            bad += 1
            print("%s: Linux may turn off %s (CRG+0x%x bit %d): no device tree "
                  "user and no CLK_IGNORE_UNUSED. If a vendor module needs the "
                  "block, flag the gate in %s.c; if not, say why in %s."
                  % (a.soc, g["name"], g["off"], g["bit"], a.driver,
                     os.path.basename(a.reviewed)))
    for name in sorted(set(reviewed) - names):
        bad += 1
        print("%s: %s is reviewed, but no such loose gate exists any more"
              % (a.soc, name))
    if a.target:
        if not os.path.isdir(a.target + "/usr/bin"):
            sys.exit("%s: no root directory of an image" % a.target)
        if os.path.exists(a.target + "/usr/bin/load_hisilicon"):
            for name in sorted(names):
                if reviewed.get(name, "").startswith(NOT_LOADED):
                    bad += 1
                    print("%s: %s is excused by \"%s\", but the image has a "
                          "load_hisilicon now" % (a.soc, name, NOT_LOADED))
    if not bad:
        print("%s: %d gates, %d loose, all reviewed"
              % (a.soc, len(all_gates), len(loose)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

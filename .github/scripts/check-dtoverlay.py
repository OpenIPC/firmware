#!/usr/bin/env python3
"""Every board whose kernel uses a device tree supports dtoverlay=.

    check-dtoverlay.py                  every defconfig in the tree
    check-dtoverlay.py --built OUTPUT   the kernel config a build really used
    check-dtoverlay.py --self-test

A kernel without a device tree passes. See "Add a device tree overlay" in
CLAUDE.md for the feature and for what a new kernel branch needs.
"""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OPTION = 'CONFIG_OF_DTOVERLAY'

# SoC family: why its device tree kernel cannot have the option.
EXCEPTIONS = {
    'dm36x': 'CONFIG_OF is on, but the kernel has no tree for the chip and boots a board file',
}

HELP = '''%s: the kernel uses a device tree but has no %s=y.
  Set it in %s. If the kernel branch in OpenIPC/linux does not have
  drivers/of/dtoverlay.c yet, port it from a branch of the nearest version.
  A board that cannot have it goes in EXCEPTIONS in %s, with the reason.'''


def is_set(text, name):
    return re.search(r'^%s=y$' % name, text, re.M) is not None


def values(text):
    return {k: v.strip('"') for k, v in re.findall(r'^(BR2_\w+)=(.*)$', text, re.M)}


def expand(value, board, vendor_dir):
    value = re.sub(r'\$\((?:EXTERNAL_VENDOR|BR2_EXTERNAL)\)', vendor_dir, value)
    return re.sub(r'\$\((\w+)\)', lambda m: board.get('BR2_' + m[1].removeprefix('BR2_'), m[0]), value)


def uses_device_tree(defconfig, kernel):
    """True for a kernel that boots from a device tree.

    A minimal kernel config leaves out CONFIG_OF, which the platform selects,
    so the ways to hand the kernel a tree count as well. arm64 has no other
    way to boot.
    """
    return (is_set(defconfig, 'BR2_aarch64')
            or is_set(defconfig, 'BR2_LINUX_KERNEL_DTS_SUPPORT')
            or any(is_set(kernel, name) for name in (
                'CONFIG_OF', 'CONFIG_USE_OF', 'CONFIG_ARM_APPENDED_DTB',
                'CONFIG_MIPS_RAW_APPENDED_DTB', 'CONFIG_MIPS_ELF_APPENDED_DTB',
                'CONFIG_BUILTIN_DTB')))


def verdict(family, device_tree, option):
    if not device_tree:
        return 'no device tree'
    if option:
        return 'ok'
    return 'exception' if family in EXCEPTIONS else 'missing'


def check_tree(root):
    seen, bad = {}, []
    for path in sorted(glob.glob(os.path.join(root, 'br-ext-chip-*/configs/*_defconfig'))):
        with open(path) as f:
            defconfig = f.read()
        board = values(defconfig)
        if board.get('BR2_LINUX_KERNEL') != 'y':
            continue
        name = os.path.basename(path)[:-len('_defconfig')]
        vendor_dir = os.path.dirname(os.path.dirname(path))
        files = [expand(f, board, vendor_dir) for key in (
            'BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE', 'BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES')
            for f in board.get(key, '').split()]
        kernel = ''
        for file in files:
            if not os.path.isfile(file):
                bad.append('%s: kernel config %s does not exist' % (name, file))
                continue
            with open(file) as f:
                kernel += f.read() + '\n'
        family = board.get('BR2_OPENIPC_SOC_FAMILY', '')
        result = verdict(family, uses_device_tree(defconfig, kernel), is_set(kernel, OPTION))
        seen.setdefault(result, []).append(name)
        if result == 'missing':
            where = os.path.relpath(files[0], root) if files else 'its kernel config'
            bad.append(HELP % (name, OPTION, where, os.path.relpath(__file__, ROOT)))
    return seen, bad


def check_built(output):
    with open(os.path.join(output, '.config')) as f:
        board = values(f.read())
    configs = [c for c in glob.glob(os.path.join(output, 'build/linux-*/.config'))
               if '/linux-headers-' not in c]
    if board.get('BR2_LINUX_KERNEL') != 'y':
        return {}, []
    if len(configs) != 1:
        return {}, ['want one kernel config under %s/build, have %s' % (output, configs or 'none')]
    with open(configs[0]) as f:
        kernel = f.read()
    name = board.get('BR2_OPENIPC_SOC_MODEL', '?')
    result = verdict(board.get('BR2_OPENIPC_SOC_FAMILY', ''), is_set(kernel, 'CONFIG_OF'),
                     is_set(kernel, OPTION))
    bad = []
    if result == 'missing':
        bad.append(HELP % (name, OPTION, 'its kernel config', os.path.relpath(__file__, ROOT)))
    return {result: [name]}, bad


def self_test():
    import tempfile

    def tree(root, name, kernel, extra='', family=None):
        vendor = os.path.join(root, 'br-ext-chip-acme')
        os.makedirs(os.path.join(vendor, 'configs'), exist_ok=True)
        os.makedirs(os.path.join(vendor, 'board', family or name), exist_ok=True)
        with open(os.path.join(vendor, 'configs', name + '_defconfig'), 'w') as f:
            f.write('BR2_LINUX_KERNEL=y\nBR2_OPENIPC_SOC_FAMILY="%s"\n'
                    'BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE='
                    '"$(EXTERNAL_VENDOR)/board/$(OPENIPC_SOC_FAMILY)/%s.config"\n%s'
                    % (family or name, name, extra))
        if kernel is not None:
            with open(os.path.join(vendor, 'board', family or name, name + '.config'), 'w') as f:
                f.write(kernel)

    on = OPTION + '=y\n'
    cases = [
        # name, kernel config, defconfig lines, family, verdict
        ('boardfile', '# CONFIG_USE_OF is not set\n', '', None, 'no device tree'),
        ('empty', '', '', None, 'no device tree'),
        ('good', 'CONFIG_OF=y\n' + on, '', None, 'ok'),
        ('forgot', 'CONFIG_OF=y\n', '', None, 'missing'),
        ('off', 'CONFIG_OF=y\n# %s is not set\n' % OPTION, '', None, 'missing'),
        ('minimal', 'CONFIG_ARM_APPENDED_DTB=y\n', '', None, 'missing'),
        ('dts', '', 'BR2_LINUX_KERNEL_DTS_SUPPORT=y\n', None, 'missing'),
        ('arm64', '', 'BR2_aarch64=y\n', None, 'missing'),
        ('dm365', 'CONFIG_OF=y\n', '', 'dm36x', 'exception'),
    ]
    for name, kernel, extra, family, want in cases:
        with tempfile.TemporaryDirectory() as root:
            tree(root, name, kernel, extra, family)
            seen, bad = check_tree(root)
            assert seen == {want: [name]}, (name, seen)
            assert bool(bad) == (want == 'missing'), (name, bad)
    with tempfile.TemporaryDirectory() as root:
        tree(root, 'lost', None)
        assert check_tree(root)[1], 'a kernel config that is not there passed'
    for kernel, want in (('CONFIG_OF=y\n' + on, 'ok'), ('CONFIG_OF=y\n', 'missing'),
                         ('# CONFIG_OF is not set\n', 'no device tree')):
        with tempfile.TemporaryDirectory() as out:
            os.makedirs(os.path.join(out, 'build/linux-custom'))
            os.makedirs(os.path.join(out, 'build/linux-headers-custom'))
            with open(os.path.join(out, '.config'), 'w') as f:
                f.write('BR2_LINUX_KERNEL=y\nBR2_OPENIPC_SOC_MODEL="x"\n')
            for d, text in (('linux-custom', kernel), ('linux-headers-custom', 'CONFIG_OF=y\n')):
                with open(os.path.join(out, 'build', d, '.config'), 'w') as f:
                    f.write(text)
            seen, bad = check_built(out)
            assert seen == {want: ['x']} and bool(bad) == (want == 'missing'), (want, seen, bad)
    print('check-dtoverlay: self-test passed')


def main(argv):
    if argv == ['--self-test']:
        self_test()
        return 0
    if len(argv) == 2 and argv[0] == '--built':
        seen, bad = check_built(argv[1])
    elif not argv:
        seen, bad = check_tree(ROOT)
    else:
        sys.exit(__doc__)
    for line in bad:
        print('::error::' + line.replace('\n', '%0A') if os.environ.get('GITHUB_ACTIONS') else line,
              file=sys.stderr)
    print('check-dtoverlay: ' + (', '.join(
        '%s: %d' % (k, len(v)) for k, v in sorted(seen.items())) or 'no kernel'))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))

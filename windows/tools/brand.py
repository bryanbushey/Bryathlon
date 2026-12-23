"""Puts Bryathlon's icon and name into a copy of electron.exe, in place: brand.py Bryathlon.exe icon.ico

Electron's own icon and version text are overwritten where they sit, so nothing in the program moves.
Each new picture must be no larger than the one it replaces (16, 32, 48 and 256 pixels)."""
import struct
import sys

exe, ico = sys.argv[1:3]
b = bytearray(open(exe, 'rb').read())
pe = struct.unpack_from('<I', b, 60)[0]
count, opt = struct.unpack_from('<H', b, pe + 6)[0], struct.unpack_from('<H', b, pe + 20)[0]
root = struct.unpack_from('<I', b, pe + 24 + 112 + 16)[0]
assert struct.unpack_from('<I', b, pe + 24 + 112 + 32 + 4)[0] == 0, 'signed file: patching would break the signature'
for p in range(pe + 24 + opt, pe + 24 + opt + 40 * count, 40):
    size, va, raw, off = struct.unpack_from('<IIII', b, p + 8)
    if va <= root < va + max(size, raw):
        shift = off - va
base, found = root + shift, {}


def walk(p, path):
    for i in range(sum(struct.unpack_from('<HH', b, p + 12))):
        key, v = struct.unpack_from('<II', b, p + 16 + 8 * i)
        if v >> 31:
            walk(base + (v & 0x7fffffff), path + (key,))
        else:
            rva, size = struct.unpack_from('<II', b, base + v)
            found[path] = (base + v, rva + shift, size)


walk(base, ())


def put(key, data):
    entry, at, size = found[key]
    assert len(data) <= size, f'{key}: {len(data)} bytes do not fit in {size}'
    b[at:at + size] = data + bytes(size - len(data))
    struct.pack_into('<I', b, entry + 4, len(data))


# Icons: the group says which picture has which size.
i = open(ico, 'rb').read()
pictures = {}
for n in range(struct.unpack_from('<H', i, 4)[0]):
    e = struct.unpack_from('<BBBBHHII', i, 6 + 16 * n)
    pictures[e[0]] = i[e[7]:e[7] + e[6]]
_, group, _ = found[(14, 1)]
for n in range(struct.unpack_from('<H', b, group + 4)[0]):
    at = group + 6 + 14 * n
    data = pictures[b[at]]
    put((3, struct.unpack_from('<H', b, at + 12)[0]), data)
    struct.pack_into('<I', b, at + 8, len(data))


# Version text: what Task Manager and the file's Properties show.
def node(key, value=b'', text=False, kids=()):
    out = bytearray(6) + (key + '\0').encode('utf-16le')
    out += bytes(-len(out) % 4) + value
    for k in kids:
        out += bytes(-len(out) % 4) + k
    struct.pack_into('<HHH', out, 0, len(out), len(value) // 2 if text else len(value), 1 if text or not value else 0)
    return bytes(out)


def s(k, v):
    return node(k, (v + '\0').encode('utf-16le'), True)


fixed = struct.pack('<13I', 0xFEEF04BD, 0x10000, 0x10000, 0, 0x10000, 0, 0x3F, 0, 0x40004, 1, 0, 0, 0)
strings = [s('FileDescription', 'Bryathlon'), s('FileVersion', '1.0.0'), s('InternalName', 'Bryathlon'), s('LegalCopyright', 'Built on Electron (MIT licence)'), s('ProductName', 'Bryathlon'), s('ProductVersion', '1.0.0')]
info = node('VS_VERSION_INFO', fixed, False, [node('StringFileInfo', kids=[node('040904b0', kids=strings)]), node('VarFileInfo', kids=[node('Translation', struct.pack('<HH', 0x409, 1200))])])
put((16, 1), info)
open(exe, 'wb').write(b)
print('branded', exe)

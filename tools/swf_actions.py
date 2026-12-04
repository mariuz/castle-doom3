"""Disassemble the ActionScript 2 of Doom 3 BFG's Flash movies.

Run the game with env CD3_SWF_ACTIONS=<dir> while it loads a movie (for
example console "swfdump dialog"): every sprite's DoAction and init actions
are written to <dir>/<movie>_<id>_f<frame>_<k>.bin (id "main" or
"c<dictionary index>") and its labels to <movie>_<id>.txt. Then

    python tools/swf_actions.py <dir> [movie]

prints them as SWF action records (constant pool strings resolved).
"""
import os
import re
import struct
import sys

NAMES = {
    0x04: 'NextFrame', 0x05: 'PrevFrame', 0x06: 'Play', 0x07: 'Stop', 0x08: 'ToggleQuality',
    0x09: 'StopSounds', 0x0A: 'Add', 0x0B: 'Subtract', 0x0C: 'Multiply', 0x0D: 'Divide',
    0x0E: 'Equals', 0x0F: 'Less', 0x10: 'And', 0x11: 'Or', 0x12: 'Not', 0x13: 'StringEquals',
    0x14: 'StringLength', 0x15: 'StringExtract', 0x17: 'Pop', 0x18: 'ToInteger',
    0x1C: 'GetVariable', 0x1D: 'SetVariable', 0x20: 'SetTarget2', 0x21: 'StringAdd',
    0x22: 'GetProperty', 0x23: 'SetProperty', 0x24: 'CloneSprite', 0x25: 'RemoveSprite',
    0x26: 'Trace', 0x27: 'StartDrag', 0x28: 'EndDrag', 0x29: 'StringLess', 0x2A: 'Throw',
    0x2B: 'CastOp', 0x2C: 'ImplementsOp', 0x30: 'RandomNumber', 0x31: 'MBStringLength',
    0x32: 'CharToAscii', 0x33: 'AsciiToChar', 0x34: 'GetTime', 0x35: 'MBStringExtract',
    0x36: 'MBCharToAscii', 0x37: 'MBAsciiToChar', 0x3A: 'Delete', 0x3B: 'Delete2',
    0x3C: 'DefineLocal', 0x3D: 'CallFunction', 0x3E: 'Return', 0x3F: 'Modulo',
    0x40: 'NewObject', 0x41: 'DefineLocal2', 0x42: 'InitArray', 0x43: 'InitObject',
    0x44: 'TypeOf', 0x45: 'TargetPath', 0x46: 'Enumerate', 0x47: 'Add2', 0x48: 'Less2',
    0x49: 'Equals2', 0x4A: 'ToNumber', 0x4B: 'ToString', 0x4C: 'PushDuplicate',
    0x4D: 'StackSwap', 0x4E: 'GetMember', 0x4F: 'SetMember', 0x50: 'Increment',
    0x51: 'Decrement', 0x52: 'CallMethod', 0x53: 'NewMethod', 0x54: 'InstanceOf',
    0x55: 'Enumerate2', 0x60: 'BitAnd', 0x61: 'BitOr', 0x62: 'BitXor', 0x63: 'BitLShift',
    0x64: 'BitRShift', 0x65: 'BitURShift', 0x66: 'StrictEquals', 0x67: 'Greater',
    0x68: 'StringGreater', 0x69: 'Extends',
    0x81: 'GotoFrame', 0x83: 'GetURL', 0x87: 'StoreRegister', 0x88: 'ConstantPool',
    0x8A: 'WaitForFrame', 0x8B: 'SetTarget', 0x8C: 'GotoLabel', 0x8D: 'WaitForFrame2',
    0x8E: 'DefineFunction2', 0x8F: 'Try', 0x94: 'With', 0x96: 'Push', 0x99: 'Jump',
    0x9A: 'GetURL2', 0x9B: 'DefineFunction', 0x9D: 'If', 0x9E: 'Call', 0x9F: 'GotoFrame2',
}


def cstr(data, p):
    e = data.index(b'\0', p)
    return data[p:e].decode('latin-1'), e + 1


def disassemble(data, out, indent='  '):
    pool = []
    p = 0
    ends = []  # function bodies' ends, for the indentation
    while p < len(data):
        while ends and p >= ends[-1]:
            ends.pop()
            out.append(indent + '  ' * len(ends) + '}')
        pad = indent + '  ' * len(ends)
        at = p
        code = data[p]
        p += 1
        if code == 0:
            out.append(f'{pad}{at:5}: End')
            continue
        length = 0
        if code >= 0x80:
            length = struct.unpack_from('<H', data, p)[0]
            p += 2
        body = data[p:p + length]
        name = NAMES.get(code, f'Op{code:02X}')
        arg = ''
        if code == 0x88:
            n = struct.unpack_from('<H', body, 0)[0]
            q = 2
            pool = []
            for _ in range(n):
                s, q = cstr(body, q)
                pool.append(s)
            arg = f'{n} strings'
        elif code == 0x96:
            vals = []
            q = 0
            while q < len(body):
                t = body[q]
                q += 1
                if t == 0:
                    s, q = cstr(body, q)
                    vals.append(repr(s))
                elif t == 1:
                    vals.append(str(struct.unpack_from('<f', body, q)[0]))
                    q += 4
                elif t == 2:
                    vals.append('null')
                elif t == 3:
                    vals.append('undefined')
                elif t == 4:
                    vals.append(f'r{body[q]}')
                    q += 1
                elif t == 5:
                    vals.append('true' if body[q] else 'false')
                    q += 1
                elif t == 6:
                    hi, lo = struct.unpack_from('<II', body, q)
                    vals.append(str(struct.unpack('<d', struct.pack('<II', lo, hi))[0]))
                    q += 8
                elif t == 7:
                    vals.append(str(struct.unpack_from('<i', body, q)[0]))
                    q += 4
                elif t == 8:
                    i = body[q]
                    vals.append(repr(pool[i]) if i < len(pool) else f'c{i}')
                    q += 1
                elif t == 9:
                    i = struct.unpack_from('<H', body, q)[0]
                    vals.append(repr(pool[i]) if i < len(pool) else f'c{i}')
                    q += 2
                else:
                    vals.append(f'?{t}')
                    break
            arg = ', '.join(vals)
        elif code in (0x99, 0x9D):
            off = struct.unpack_from('<h', body, 0)[0]
            arg = f'-> {p + length + off}'
        elif code in (0x8B, 0x8C):
            arg = repr(cstr(body, 0)[0])
        elif code in (0x81,):
            arg = str(struct.unpack_from('<H', body, 0)[0])
        elif code == 0x87:
            arg = f'r{body[0]}'
        elif code == 0x9F:
            arg = f'flags {body[0]}'
        elif code == 0x8E:
            fname, q = cstr(body, 0)
            nparams, regs, flags = struct.unpack_from('<HBH', body, q)
            q += 5
            params = []
            for _ in range(nparams):
                reg = body[q]
                pn, q = cstr(body, q + 1)
                params.append(f'{pn}=r{reg}' if reg else pn)
            size = struct.unpack_from('<H', body, q)[0]
            arg = f'{fname!r}({", ".join(params)}) regs {regs} flags {flags:#x} {{'
            out.append(f'{pad}{at:5}: {name} {arg}')
            p += length
            ends.append(p + size)
            continue
        elif code == 0x9B:
            fname, q = cstr(body, 0)
            nparams = struct.unpack_from('<H', body, q)[0]
            q += 2
            params = []
            for _ in range(nparams):
                pn, q = cstr(body, q)
                params.append(pn)
            size = struct.unpack_from('<H', body, q)[0]
            arg = f'{fname!r}({", ".join(params)}) {{'
            out.append(f'{pad}{at:5}: {name} {arg}')
            p += length
            ends.append(p + size)
            continue
        elif length:
            arg = body.hex()
        out.append(f'{pad}{at:5}: {name} {arg}'.rstrip())
        p += length
    while ends:
        ends.pop()
        out.append(indent + '  ' * len(ends) + '}')


def main():
    d = sys.argv[1]
    movie = sys.argv[2] if len(sys.argv) > 2 else ''
    files = sorted(os.listdir(d))
    ids = []
    for f in files:
        m = re.match(r'(.+)_(main|c\d+)\.txt$', f)
        if m and (not movie or m.group(1) == movie):
            ids.append((m.group(1), m.group(2)))
    ids.sort(key=lambda x: (x[0], -1 if x[1] == 'main' else int(x[1][1:])))
    for mv, sid in ids:
        base = f'{mv}_{sid}'
        bins = [f for f in files if f.startswith(base + '_') and f.endswith('.bin')]
        with open(os.path.join(d, base + '.txt')) as fh:
            info = fh.read().split('\n')
        print(f'== {mv} {sid}: ' + '; '.join(x for x in info if x))

        def key(f):
            m = re.search(r'_(f(\d+)|init)_(\d+)\.bin$', f)
            return (0 if m.group(1) == 'init' else int(m.group(2)), int(m.group(3)))
        for f in sorted(bins, key=key):
            with open(os.path.join(d, f), 'rb') as fh:
                data = fh.read()
            print(f'-- {f[len(base) + 1:-4]} ({len(data)} bytes)')
            out = []
            disassemble(data, out)
            print('\n'.join(out))


if __name__ == '__main__':
    main()

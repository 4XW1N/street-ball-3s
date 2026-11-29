#!/usr/bin/env python3
"""Rebuild the Windows exe resource section (.rsrc) with the SB3 logo.

The Godot template exe ships with the engine's own icon and we have no
rcedit/wine on this machine, so the icon is swapped by appending a new
resource section and repointing the PE resource data directory at it.

Keeps the original RT_MANIFEST and RT_VERSION (product name etc.) intact.
"""
import struct
import sys
import io
import os

import pefile
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXE = os.path.join(ROOT, "build", "windows", "streetball3v3.exe")
LOGO = os.path.join(ROOT, "assets", "logo.png")

RT_ICON, RT_GROUP_ICON, RT_VERSION, RT_MANIFEST = 3, 14, 16, 24
SIZES = [16, 24, 32, 48, 64, 128, 256]


# --------------------------------------------------------------- icon images
def icon_pngs() -> list[bytes]:
    """PNG bytes per size; small sizes get a simplified badge so they read."""
    src = Image.open(LOGO).convert("RGBA")
    out = []
    for s in SIZES:
        if s <= 32:
            im = _simplified(s)
        else:
            # scale to fit a square canvas, keeping aspect
            k = min(240 / src.width, 240 / src.height)
            r = src.resize((max(1, int(src.width * k)), max(1, int(src.height * k))),
                           Image.LANCZOS)
            im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
            im.paste(r, ((s - r.width) // 2, (s - r.height) // 2), r)
        buf = io.BytesIO()
        im.save(buf, format="PNG", optimize=True)
        out.append(buf.getvalue())
    return out


def _simplified(s: int) -> Image.Image:
    im = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw = __import__("PIL.ImageDraw", fromlist=["ImageDraw"]).Draw(im)
    m = max(1, s // 16)
    d.rounded_rectangle([m, m, s - m - 1, s - m - 1], radius=s // 5,
                        fill=(16, 34, 78, 255), outline=(242, 106, 27, 255),
                        width=max(1, s // 12))
    d.ellipse([s * 0.30, s * 0.22, s * 0.86, s * 0.78], fill=(228, 114, 36, 255),
              outline=(40, 24, 12, 255), width=max(1, s // 24))
    d.line([s * 0.58, s * 0.22, s * 0.58, s * 0.78], fill=(40, 24, 12, 255),
           width=max(1, s // 24))
    d.line([s * 0.30, s * 0.5, s * 0.86, s * 0.5], fill=(40, 24, 12, 255),
           width=max(1, s // 24))
    return im


def group_icon(pngs: list[bytes]) -> bytes:
    out = struct.pack("<HHH", 0, 1, len(pngs))
    for i, (s, data) in enumerate(zip(SIZES, pngs), start=1):
        out += struct.pack("<BBBBHHIH",
                           s if s < 256 else 0, s if s < 256 else 0,
                           0, 0, 1, 32, len(data), i)
    return out


# ------------------------------------------------------------ resource blob
def build_blob(entries: list[tuple[int, int, bytes]], base_rva: int) -> bytes:
    """entries: (type_id, name_id, data) -> a valid .rsrc image.

    Layout: type dir -> name dir -> lang dir -> data entry -> payload.
    Offsets are relative to the blob; data-entry RVAs use base_rva.
    """
    types = sorted({t for t, _, _ in entries})
    names_by_type: dict[int, list[int]] = {}
    for t, n, _ in entries:
        names_by_type.setdefault(t, []).append(n)
    for t in names_by_type:
        names_by_type[t] = sorted(set(names_by_type[t]))

    # ---- pass 1: assign offsets
    sizes: dict[tuple, int] = {}
    root_size = 16 + 8 * len(types)
    off = root_size
    type_off: dict[int, int] = {}
    for t in types:
        type_off[t] = off
        off += 16 + 8 * len(names_by_type[t])
    name_off: dict[tuple, int] = {}
    for t in types:
        for n in names_by_type[t]:
            name_off[(t, n)] = off
            off += 16 + 8          # one language entry
    entry_off: dict[tuple, int] = {}
    for t, n, _ in entries:
        key = (t, n)
        if key not in entry_off:
            entry_off[key] = off
            off += 16
    # payloads (4-byte aligned)
    payload_off: dict[tuple, int] = {}
    data_map = {(t, n): d for t, n, d in entries}
    for t in types:
        for n in names_by_type[t]:
            off = (off + 3) & ~3
            payload_off[(t, n)] = off
            off += len(data_map[(t, n)])
    total = off

    buf = bytearray(total)

    def directory(at: int, ids: list[int], sub: dict, is_dir: bool) -> None:
        """is_dir: bit31 of OffsetToData marks a subdirectory (levels above
        the language level); language entries point straight at data entries."""
        struct.pack_into("<IIHHHH", buf, at, 0, 0, 0, 0, 0, len(ids))
        p = at + 16
        for i in ids:
            off = sub[i] | (0x80000000 if is_dir else 0)
            struct.pack_into("<II", buf, p, i, off)
            p += 8

    directory(0, types, type_off, True)
    for t in types:
        directory(type_off[t], names_by_type[t],
                  {n: name_off[(t, n)] for n in names_by_type[t]}, True)
        for n in names_by_type[t]:
            at = name_off[(t, n)]
            directory(at, [0x0409], {0x0409: entry_off[(t, n)]}, False)
            eo = entry_off[(t, n)]
            data = data_map[(t, n)]
            struct.pack_into("<IIII", buf, eo,
                             base_rva + payload_off[(t, n)], len(data), 0, 0)
            po = payload_off[(t, n)]
            buf[po:po + len(data)] = data

    return bytes(buf)


# --------------------------------------------------------------- PE surgery
def align(v: int, a: int) -> int:
    return (v + a - 1) & ~(a - 1)


def main() -> int:
    if not os.path.exists(EXE):
        print("no exe at", EXE)
        return 1

    # --- harvest manifest + version from the current resources
    pe = pefile.PE(EXE)
    keep: dict[int, list[tuple[int, bytes]]] = {}
    for e in pe.DIRECTORY_ENTRY_RESOURCE.entries:
        tid = e.struct.Id
        if tid not in (RT_VERSION, RT_MANIFEST):
            continue
        for entry in e.directory.entries:
            for lang in entry.directory.entries:
                d = lang.data.struct
                raw = pe.get_memory_mapped_image()[d.OffsetToData:d.OffsetToData + d.Size]
                keep.setdefault(tid, []).append((entry.struct.Id, bytes(raw)))
    if RT_MANIFEST not in keep:
        print("no manifest found; aborting")
        return 1

    # --- new icon payloads
    pngs = icon_pngs()
    entries: list[tuple[int, int, bytes]] = []
    for i, data in enumerate(pngs, start=1):
        entries.append((RT_ICON, i, data))
    entries.append((RT_GROUP_ICON, 1, group_icon(pngs)))
    for tid, items in keep.items():
        for name_id, data in items:
            entries.append((tid, name_id, data))

    # --- locate sections / headers
    with open(EXE, "rb") as f:
        buf = bytearray(f.read())
    pe_off = struct.unpack_from("<I", buf, 0x3C)[0]
    assert buf[pe_off:pe_off + 4] == b"PE\0\0"
    coff = pe_off + 4
    nsec = struct.unpack_from("<H", buf, coff + 2)[0]
    opt_size = struct.unpack_from("<H", buf, coff + 16)[0]
    opt = coff + 20
    magic = struct.unpack_from("<H", buf, opt)[0]
    assert magic == 0x20B, "expected PE32+"
    sect_align = struct.unpack_from("<I", buf, opt + 32)[0]
    file_align = struct.unpack_from("<I", buf, opt + 36)[0]
    size_of_image = struct.unpack_from("<I", buf, opt + 56)[0]
    dd = opt + 112                     # PE32+ data directories
    res_rva, res_size = struct.unpack_from("<II", buf, dd + 2 * 8)

    # --- find the .rsrc section header and the end of the image
    rsrc_hdr = None
    max_end = 0
    last_raw_end = 0
    for i in range(nsec):
        h = opt + opt_size + i * 40
        name = bytes(buf[h:h + 8]).rstrip(b"\0")
        vsize, va, rawsize, rawptr = struct.unpack_from("<IIII", buf, h + 8)
        max_end = max(max_end, va + max(vsize, rawsize))
        last_raw_end = max(last_raw_end, rawptr + rawsize)
        if name == b".rsrc":
            rsrc_hdr = h
    assert rsrc_hdr is not None, "no .rsrc section"

    old_va = struct.unpack_from("<I", buf, rsrc_hdr + 12)[0]
    old_raw = struct.unpack_from("<I", buf, rsrc_hdr + 20)[0]
    old_rawsize = struct.unpack_from("<I", buf, rsrc_hdr + 16)[0]

    new_rva = align(max_end, sect_align)
    new_raw = align(len(buf), file_align)

    blob = build_blob(entries, new_rva)
    raw = bytearray(align(len(blob), file_align))
    raw[:len(blob)] = blob

    # --- patch the section header in place (keeps section count stable)
    struct.pack_into("<I", buf, rsrc_hdr + 8, len(blob))      # VirtualSize
    struct.pack_into("<I", buf, rsrc_hdr + 12, new_rva)       # VirtualAddress
    struct.pack_into("<I", buf, rsrc_hdr + 16, len(raw))      # SizeOfRawData
    struct.pack_into("<I", buf, rsrc_hdr + 20, new_raw)       # PointerToRawData
    # Characteristics: keep, but ensure read-only initialized data
    chars = struct.unpack_from("<I", buf, rsrc_hdr + 36)[0]
    chars = (chars & ~0x00000020) | 0x40000040                # discard RW, add READ|INIT
    struct.pack_into("<I", buf, rsrc_hdr + 36, chars)

    # --- data directory + SizeOfImage
    struct.pack_into("<II", buf, dd + 2 * 8, new_rva, len(blob))
    struct.pack_into("<I", buf, opt + 56, align(new_rva + len(blob), sect_align))

    # --- scrub the old Godot icon bytes
    buf[old_raw:old_raw + old_rawsize] = b"\0" * old_rawsize

    # --- append the new section payload
    if len(buf) < new_raw:
        buf.extend(b"\0" * (new_raw - len(buf)))
    buf.extend(raw)

    with open(EXE, "wb") as f:
        f.write(buf)

    print(f"patched {EXE}")
    print(f"  icon entries: {len(pngs)}  blob: {len(blob)} bytes")
    print(f"  old .rsrc va={hex(old_va)} raw={hex(old_raw)} zeroed")
    print(f"  new .rsrc va={hex(new_rva)} raw={hex(new_raw)}  size_of_image={hex(struct.unpack_from('<I', buf, opt + 56)[0])}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

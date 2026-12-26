"""Writes the Finder layout of the disk image: window size, background and icon places.

Usage: dmg.py VOLUME. Finder keeps this in a .DS_Store file. Writing it here needs no
Finder automation, so the image can also be built on a server.
"""
import ctypes
import plistlib
import struct
import sys
from pathlib import Path

WINDOW = (660, 532)  # The title bar takes 32 points. Finder may also show its own bars at the bottom.
ICONS = {"Macri.app": (180, 220), "Applications": (480, 220)}


def alias(path):
    """The classic alias record Finder expects for a background picture."""
    lib = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    lib.GetHandleSize.restype = ctypes.c_long
    lib.GetHandleSize.argtypes = [ctypes.c_void_p]
    ref = (ctypes.c_uint8 * 80)()
    handle = ctypes.c_void_p()
    if lib.FSPathMakeRef(str(path).encode(), ref, None) or lib.FSNewAlias(None, ref, ctypes.byref(handle)):
        sys.exit(f"No alias for {path}")
    data = ctypes.cast(handle, ctypes.POINTER(ctypes.c_void_p)).contents
    return ctypes.string_at(data, lib.GetHandleSize(handle))


def record(name, code, kind, value):
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + code + kind + value


def blob(data):
    return struct.pack(">I", len(data)) + data


def store(background):
    """A .DS_Store with one leaf page. Offsets are counted from byte 4 of the file."""
    window = {
        "WindowBounds": "{{240, 160}, {%d, %d}}" % WINDOW, "ShowSidebar": False, "ShowToolbar": False,
        "ShowStatusBar": False, "ShowPathbar": False, "ShowTabView": False, "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False, "SidebarWidth": 0,
    }
    view = {
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias(background),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "arrangeBy": "none", "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
        "iconSize": 128.0, "textSize": 13.0, "labelOnBottom": True, "showIconPreview": True,
        "showItemInfo": False, "scrollPositionX": 0.0, "scrollPositionY": 0.0,
    }
    pack = lambda d: blob(plistlib.dumps(d, fmt=plistlib.FMT_BINARY))
    records = [
        record(".", b"bwsp", b"blob", pack(window)),
        record(".", b"icvp", b"blob", pack(view)),
        record(".", b"vSrn", b"long", struct.pack(">I", 1)),
    ]
    for name, (x, y) in sorted(ICONS.items(), key=lambda i: i[0].lower()):
        records.append(record(name, b"Iloc", b"blob", blob(struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000))))
    leaf = struct.pack(">II", 0, len(records)) + b"".join(records)
    assert len(leaf) <= 4096, "The layout does not fit in one page"
    tree = struct.pack(">IIIII", 2, 0, len(records), 1, 4096)
    # Blocks: 0 is the allocator, 1 the tree header, 2 the leaf. The low bits hold log2 of the size.
    blocks = [2048 | 11, 32 | 5, 4096 | 12]
    root = struct.pack(">II", len(blocks), 0) + struct.pack(">256I", *blocks, *[0] * 253)
    root += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
    for power in range(32):
        free = [1 << power] if 6 <= power <= 10 or 13 <= power <= 30 else []
        root += struct.pack(f">I{len(free)}I", len(free), *free)
    head = b"Bud1" + struct.pack(">III", 2048, 2048, 2048) + bytes(16)
    body = head + tree.ljust(32, b"\0")
    return b"\0\0\0\1" + body.ljust(2048, b"\0") + root.ljust(2048, b"\0") + leaf.ljust(4096, b"\0")


volume = Path(sys.argv[1])
(volume / ".DS_Store").write_bytes(store(volume / ".background/window.png"))

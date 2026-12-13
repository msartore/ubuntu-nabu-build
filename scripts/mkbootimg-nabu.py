#!/usr/bin/env python3
"""Build (and dump) an Android boot image v2 for the Xiaomi Pad 5 (nabu).

No mkbootimg on the build host, and this is small enough to be explicit. The
header offsets are the ones postmarketOS uses for this device (deviceinfo:
kernel 0x8000, ramdisk 0x01000000, second 0x00f00000, tags 0x00000100,
page size 4096); the DTB gets its own section because the kernel is built
without CONFIG_ARM64_APPENDED_DTB.

usage:
  mkbootimg-nabu.py build --kernel Image.gz --ramdisk initrd.img \
      --dtb sm8150-xiaomi-nabu.dtb --cmdline "..." --output boot.img
  mkbootimg-nabu.py dump boot.img
"""
import argparse
import hashlib
import struct
import sys

PAGE = 4096
BASE = 0x00000000
KERNEL_OFF = 0x00008000
RAMDISK_OFF = 0x01000000
SECOND_OFF = 0x00F00000
TAGS_OFF = 0x00000100
DTB_OFF = 0x01F00000
HEADER_V2_SIZE = 1660
BOOT_MAGIC = b"ANDROID!"


def pad(data, page=PAGE):
    return data + b"\0" * ((page - len(data) % page) % page)


def build(args):
    kernel = open(args.kernel, "rb").read()
    ramdisk = open(args.ramdisk, "rb").read()
    dtb = open(args.dtb, "rb").read()
    cmdline = args.cmdline.encode()
    if len(cmdline) > 512:
        sys.exit("cmdline longer than 512 bytes")
    if args.header_version != 2:
        sys.exit("this builder only writes header v2 (dtb section)")

    sha = hashlib.sha1()
    for blob in (kernel, ramdisk, dtb):
        sha.update(blob)

    hdr = struct.pack(
        "<8s10I16s512s32s1024sIQIIQ",
        BOOT_MAGIC,          # magic
        len(kernel),         # kernel_size
        BASE + KERNEL_OFF,   # kernel_addr
        len(ramdisk),        # ramdisk_size
        BASE + RAMDISK_OFF,  # ramdisk_addr
        0,                   # second_size
        BASE + SECOND_OFF,   # second_addr
        BASE + TAGS_OFF,     # tags_addr
        PAGE,                # page_size
        args.header_version, # header_version
        0,                   # os_version
        b"nabu".ljust(16, b"\0"),
        cmdline.ljust(512, b"\0"),
        sha.digest(),
        b"\0" * 1024,        # extra_cmdline
        0,                   # recovery_dtbo_size
        0,                   # recovery_dtbo_offset
        HEADER_V2_SIZE,      # header_size
        len(dtb),            # dtb_size
        BASE + DTB_OFF,      # dtb_addr
    )
    assert len(hdr) == HEADER_V2_SIZE, len(hdr)

    with open(args.output, "wb") as f:
        f.write(pad(hdr))
        f.write(pad(kernel))
        f.write(pad(ramdisk))
        f.write(pad(dtb))
    print(f"wrote {args.output}: header v2, kernel {len(kernel)} B, "
          f"ramdisk {len(ramdisk)} B, dtb {len(dtb)} B")


def dump(path):
    data = open(path, "rb").read()
    (magic, ksize, kaddr, rsize, raddr, ssize, saddr, tags, page,
     hversion, osver, name, cmdline, sha, extra, rdtbo_size, rdtbo_off,
     hsize, dsize, daddr) = struct.unpack_from("<8s10I16s512s32s1024sIQIIQ", data, 0)
    print(f"magic           {magic}")
    print(f"header_version  {hversion}")
    print(f"header_size     {hsize}")
    print(f"page_size       {page}")
    print(f"kernel          {ksize} B @ 0x{kaddr:x}")
    print(f"ramdisk         {rsize} B @ 0x{raddr:x}")
    print(f"second          {ssize} B @ 0x{saddr:x}")
    print(f"dtb             {dsize} B @ 0x{daddr:x}")
    print(f"tags            @ 0x{tags:x}")
    print(f"name            {name.rstrip(bytes(1)).decode(errors='replace')}")
    print(f"cmdline         {cmdline.rstrip(bytes(1)).decode(errors='replace')}")
    print(f"id              {sha.hex()}")
    # walk the sections the way the bootloader does
    off = page
    for label, size in (("kernel", ksize), ("ramdisk", rsize),
                        ("second", ssize), ("dtb", dsize)):
        print(f"  {label:8s} at {off} .. {off + size}")
        off += (size + page - 1) // page * page
    if magic != BOOT_MAGIC:
        sys.exit("not an Android boot image")
    if hversion != 2:
        sys.exit(f"unexpected header version {hversion}")


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--kernel", required=True)
    b.add_argument("--ramdisk", required=True)
    b.add_argument("--dtb", required=True)
    b.add_argument("--cmdline", required=True)
    b.add_argument("--output", required=True)
    b.add_argument("--header-version", type=int, default=2)
    d = sub.add_parser("dump")
    d.add_argument("image")
    args = p.parse_args()
    if args.cmd == "build":
        build(args)
    else:
        dump(args.image)


if __name__ == "__main__":
    main()

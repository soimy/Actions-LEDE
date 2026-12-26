"""Validate a 1060 MiB GPT image from stdin after removing its fwtool trailer."""
import gzip
import struct
import sys
import zlib
from uuid import UUID

last = 1060 * 2048 - 1
esp = UUID("c12a7328-f81f-11d2-ba4b-00a0c93ec93b").bytes_le


def header(buf, current, alternate, entries_lba, entries):
    assert buf[:8] == b"EFI PART"
    size, crc = struct.unpack_from("<II", buf, 12)
    assert size == 92 and zlib.crc32(buf[:16] + bytes(4) + buf[20:size]) == crc
    assert struct.unpack_from("<QQ", buf, 24) == (current, alternate)
    assert struct.unpack_from("<QIII", buf, 72) == (entries_lba, 128, 128, zlib.crc32(entries))


with gzip.GzipFile(fileobj=sys.stdin.buffer, mode="rb") as image:
    image.seek(512)
    primary = image.read(512)
    table = image.read(32 * 512)
    assert table[:16] == esp
    header(primary, 1, last, 2, table)
    image.seek((last - 32) * 512)
    assert image.read(len(table)) == table
    backup = image.read(512)
    assert len(backup) == 512 and image.read(1) == b"", "Expected exactly 1060 MiB"
    header(backup, last, 1, last - 32, table)
    assert primary[40:72] == backup[40:72]

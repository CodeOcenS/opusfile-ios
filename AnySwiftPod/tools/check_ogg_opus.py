#!/usr/bin/env python3
import argparse
import pathlib
import struct
import sys
from dataclasses import dataclass
from typing import Optional


@dataclass(frozen=True)
class OpusHead:
    version: int
    channels: int
    pre_skip: int
    input_sample_rate: int
    output_pcm_rate: int
    gain_q8_db: int
    channel_mapping_family: int


@dataclass(frozen=True)
class CheckResult:
    path: pathlib.Path
    size: int
    is_ogg: bool
    has_opus_head_marker: bool
    has_opus_tags_marker: bool
    has_vorbis_marker: bool
    first_packet_is_opus_head: bool
    opus_head: Optional[OpusHead]


def _read_first_packet(data: bytes) -> bytes:
    pos = 0
    packet = bytearray()

    while pos + 27 <= len(data):
        if data[pos : pos + 4] != b"OggS":
            nxt = data.find(b"OggS", pos + 1)
            if nxt == -1:
                break
            pos = nxt
            continue

        segs = data[pos + 26]
        seg_table_off = pos + 27
        seg_table = data[seg_table_off : seg_table_off + segs]
        data_off = seg_table_off + segs
        data_len = sum(seg_table)
        page_data = data[data_off : data_off + data_len]
        if len(page_data) != data_len:
            break

        di = 0
        for l in seg_table:
            packet += page_data[di : di + l]
            di += l
            if l < 255:
                return bytes(packet)

        pos = data_off + data_len

    return b""


def _parse_opus_head(packet: bytes) -> Optional[OpusHead]:
    if not packet.startswith(b"OpusHead"):
        return None
    if len(packet) < 19:
        return None

    version = packet[8]
    channels = packet[9]
    pre_skip = struct.unpack_from("<H", packet, 10)[0]
    input_rate = struct.unpack_from("<I", packet, 12)[0]
    gain = struct.unpack_from("<h", packet, 16)[0]
    map_family = packet[18]

    return OpusHead(
        version=version,
        channels=channels,
        pre_skip=pre_skip,
        input_sample_rate=input_rate,
        output_pcm_rate=48000,
        gain_q8_db=gain,
        channel_mapping_family=map_family,
    )


def check_file(path: pathlib.Path) -> CheckResult:
    data = path.read_bytes()

    is_ogg = data.startswith(b"OggS")
    has_opus_head_marker = b"OpusHead" in data
    has_opus_tags_marker = b"OpusTags" in data
    has_vorbis_marker = b"vorbis" in data[:4096]

    first_packet = _read_first_packet(data) if is_ogg else b""
    opus_head = _parse_opus_head(first_packet) if is_ogg else None
    first_packet_is_opus_head = opus_head is not None

    return CheckResult(
        path=path,
        size=len(data),
        is_ogg=is_ogg,
        has_opus_head_marker=has_opus_head_marker,
        has_opus_tags_marker=has_opus_tags_marker,
        has_vorbis_marker=has_vorbis_marker,
        first_packet_is_opus_head=first_packet_is_opus_head,
        opus_head=opus_head,
    )


def _print_result(r: CheckResult) -> None:
    print(f"file: {r.path}")
    print(f"size: {r.size}")
    print(f"is_ogg: {r.is_ogg}")
    print(f"has_OpusHead_marker: {r.has_opus_head_marker}")
    print(f"has_OpusTags_marker: {r.has_opus_tags_marker}")
    print(f"has_vorbis_marker(first_4KB): {r.has_vorbis_marker}")
    print(f"first_packet_is_OpusHead: {r.first_packet_is_opus_head}")

    if r.opus_head is not None:
        h = r.opus_head
        print("")
        print("OpusHead:")
        print(f"  version: {h.version}")
        print(f"  channels: {h.channels}")
        print(f"  pre_skip: {h.pre_skip}")
        print(f"  input_sample_rate: {h.input_sample_rate}")
        print(f"  output_pcm_rate: {h.output_pcm_rate} (libopusfile op_read 固定输出 48k)")
        print(f"  gain_q8_db: {h.gain_q8_db}")
        print(f"  channel_mapping_family: {h.channel_mapping_family}")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Check if a file is Ogg Opus (libopusfile-decodable).")
    parser.add_argument("path", help="Path to .opus/.ogg file")
    args = parser.parse_args(argv)

    path = pathlib.Path(args.path).expanduser().resolve()
    if not path.exists():
        print(f"error: file not found: {path}", file=sys.stderr)
        return 2

    r = check_file(path)
    _print_result(r)

    if not r.is_ogg:
        print("\nresult: NOT_OGG")
        return 1
    if not r.first_packet_is_opus_head:
        print("\nresult: OGG_BUT_NOT_OPUS")
        return 3

    print("\nresult: OGG_OPUS_OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))


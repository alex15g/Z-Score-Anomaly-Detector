import struct
from dataclasses import dataclass

from reference_model import MAX_INT32, MIN_INT32


@dataclass
class FPGAResponse:
    status: int
    z_score_raw: int
    sample_raw: int

    @property
    def is_anomaly(self) -> bool:
        return bool(self.status & (1 << 0))

    @property
    def score_valid(self) -> bool:
        return bool(self.status & (1 << 1))

    @property
    def stddev_zero(self) -> bool:
        return bool(self.status & (1 << 2))

    @property
    def overflow(self) -> bool:
        return bool(self.status & (1 << 3))

    @property
    def invalid_config(self) -> bool:
        return bool(self.status & (1 << 4))

    @property
    def warmup(self) -> bool:
        return bool(self.status & (1 << 5))


def encode_config(window_size: int, threshold_raw: int) -> bytes:
    if not 0 <= window_size <= 65535:
        raise ValueError("window_size trebuie sa fie intre 0 si 65535")
    if not MIN_INT32 <= threshold_raw <= MAX_INT32:
        raise ValueError("threshold_raw trebuie sa fie un int32 semnat")

    #trimit comanda C, N pe 2 bytes si pragul pe 4 bytes
    return b"C" + struct.pack("<H", window_size) + struct.pack("<i", threshold_raw)


def encode_sample(sample_raw: int) -> bytes:
    if not MIN_INT32 <= sample_raw <= MAX_INT32:
        raise ValueError("sample_raw trebuie sa fie un int32 semnat")

    #trimit comanda S si esantionul in little-endian
    return b"S" + struct.pack("<i", sample_raw)


def decode_response(packet: bytes) -> FPGAResponse:
    if len(packet) != 9:
        raise ValueError(f"raspunsul trebuie sa aiba 9 bytes, am primit {len(packet)}")

    status = packet[0]
    z_score_raw = struct.unpack("<i", packet[1:5])[0]
    sample_raw = struct.unpack("<i", packet[5:9])[0]

    return FPGAResponse(status, z_score_raw, sample_raw)

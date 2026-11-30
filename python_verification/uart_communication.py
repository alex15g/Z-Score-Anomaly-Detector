import time

from protocol import decode_response, encode_config, encode_sample


class UartClient:
    def __init__(self, port: str, baud_rate: int = 115200, timeout: float = 3.0):
        try:
            import serial
        except ImportError as exc:
            raise RuntimeError("Instaleaza pyserial cu: python -m pip install pyserial") from exc

        self.serial = serial.Serial(
            port=port,
            baudrate=baud_rate,
            bytesize=serial.EIGHTBITS,
            parity=serial.PARITY_NONE,
            stopbits=serial.STOPBITS_ONE,
            timeout=0.1,
            write_timeout=timeout,
        )
        self.timeout = timeout

    def configure(self, window_size: int, threshold_raw: int) -> None:
        #trimit configuratia ferestrei si pragului
        self.serial.write(encode_config(window_size, threshold_raw))
        self.serial.flush()

    def send_sample(self, sample_raw: int):
        #trimit un esantion si astept raspunsul de 9 bytes
        self.serial.write(encode_sample(sample_raw))
        self.serial.flush()

        packet = self._read_exactly(9)
        response = decode_response(packet)

        if response.sample_raw != sample_raw:
            raise ValueError(
                f"esantionul receptionat nu corespunde: trimis={sample_raw}, primit={response.sample_raw}"
            )

        return response

    def _read_exactly(self, length: int) -> bytes:
        data = bytearray()
        deadline = time.monotonic() + self.timeout

        while len(data) < length and time.monotonic() < deadline:
            chunk = self.serial.read(length - len(data))
            if chunk:
                data.extend(chunk)

        if len(data) != length:
            raise TimeoutError(f"am primit doar {len(data)} din {length} bytes")

        return bytes(data)

    def close(self) -> None:
        if self.serial.is_open:
            self.serial.close()

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        self.close()

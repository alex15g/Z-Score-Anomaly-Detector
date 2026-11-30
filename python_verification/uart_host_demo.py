"""PC-side UART test for the Nexys A7 sliding Z-Score demo.

Install dependency: python -m pip install pyserial
Example: python uart_host_demo.py COM5
UART: 115200 baud, 8N1.
"""
import struct
import sys
import time

try:
    import serial
except ImportError as exc:
    raise SystemExit("Missing pyserial. Install it with: python -m pip install pyserial") from exc

BAUD = 115200
CMD_CONFIG = 0x43  # 'C'
CMD_SAMPLE = 0x53  # 'S'


def q16_16(value: float) -> int:
    raw = round(value * 65536.0)
    if not -(1 << 31) <= raw < (1 << 31):
        raise ValueError(f"{value} is outside signed Q15.16 range")
    return raw


def from_q16_16(raw: int) -> float:
    return raw / 65536.0


def configure(port: serial.Serial, n: int, threshold: float) -> None:
    if not 2 <= n <= 64:
        raise ValueError("N must be in 2..64 for the selected AXI wrapper")
    threshold_raw = q16_16(threshold)
    packet = bytes([CMD_CONFIG]) + struct.pack("<H", n) + struct.pack("<i", threshold_raw)
    port.write(packet)
    port.flush()
    # Allow the FPGA UART parser to consume the complete config command.
    time.sleep(0.02)


def send_sample(port: serial.Serial, sample: float) -> tuple[float, float, int]:
    raw_sample = q16_16(sample)
    port.write(bytes([CMD_SAMPLE]) + struct.pack("<i", raw_sample))
    port.flush()
    # The FPGA returns 9 bytes: status, Z raw Q15.16 little-endian, sample raw Q15.16 little-endian.
    response = port.read(9)
    if len(response) != 9:
        raise TimeoutError(f"Expected 9 response bytes, received {len(response)}: {response.hex(' ')}")
    status = response[0]
    z_raw = struct.unpack("<i", response[1:5])[0]
    sample_echo_raw = struct.unpack("<i", response[5:9])[0]
    sample_echo = from_q16_16(sample_echo_raw)
    z_value = from_q16_16(z_raw)
    return sample_echo, z_value, status


def main() -> None:
    port_name = sys.argv[1] if len(sys.argv) > 1 else "COM5"
    with serial.Serial(port_name, BAUD, timeout=3, write_timeout=3) as port:
        time.sleep(0.2)
        port.reset_input_buffer()
        port.reset_output_buffer()
        configure(port, n=4, threshold=3.0)
        print(f"Connected to {port_name}; N=4, threshold T=3.0")
        for value in (10.0, 20.0, 30.0, 40.0, 30.0, 100.0):
            echoed, z_score, status = send_sample(port, value)
            anomaly = bool(status & 0x01)
            valid = bool(status & 0x02)
            sigma_zero = bool(status & 0x04)
            overflow = bool(status & 0x08)
            config_error = bool(status & 0x10)
            warmup = bool(status & 0x20)
            if warmup:
                z_text = "warm-up"
            elif not valid:
                z_text = "invalid/not available"
            else:
                z_text = f"{z_score:.5f}"
            print(
                f"x={echoed:8.3f} | z={z_text:>22} | anomaly={anomaly} "
                f"| warmup={warmup} | sigma_zero={sigma_zero} | overflow={overflow} "
                f"| config_error={config_error}"
            )


if __name__ == "__main__":
    main()

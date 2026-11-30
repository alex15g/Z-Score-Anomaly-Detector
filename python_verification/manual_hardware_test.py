from __future__ import annotations

import argparse
import csv
import sys
from datetime import datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from pathlib import Path

from protocol import encode_config
from reference_model import MAX_INT32, MIN_INT32, SCALE, ZScoreReference
from run_hardware_tests import HardwareLink

BASE_DIR = Path(__file__).resolve().parent
RESULTS_DIR = BASE_DIR / "results"


def to_q15_16(text: str) -> int:
    """Convertesc valoarea zecimala in Q15.16, cu rotunjire la cel mai apropiat LSB."""
    try:
        value = Decimal(text.strip())
    except InvalidOperation as exc:
        raise ValueError("Valoare numerica invalida.") from exc

    raw = int((value * SCALE).to_integral_value(rounding=ROUND_HALF_UP))
    if raw < MIN_INT32 or raw > MAX_INT32:
        raise ValueError("Valoarea nu incape in intervalul Q15.16 [-32768, 32767.9999847].")
    return raw


def decision(status: int) -> str:
    if status & 0x10:
        return "CONFIGURATIE INVALIDA"
    if status & 0x20:
        return "WARM-UP"
    if status & 0x08:
        return "OVERFLOW"
    if status & 0x04:
        return "SIGMA ZERO - " + ("ANOMALIE" if status & 0x01 else "NORMAL")
    if status & 0x01:
        return "ANOMALIE"
    if status & 0x02:
        return "NORMAL"
    return "FARA SCOR VALID"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Introdu manual esantioane si compara raspunsurile Basys 3 cu modelul Python."
    )
    parser.add_argument("--port", required=True, help="port COM, de exemplu COM11")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--window", type=int, default=4, help="fereastra initiala N")
    parser.add_argument("--threshold", default="3.0", help="pragul initial T")
    parser.add_argument("--timeout", type=float, default=3.0)
    args = parser.parse_args()

    if args.baud <= 0 or args.timeout <= 0:
        parser.error("baud si timeout trebuie sa fie pozitive")
    if not 0 <= args.window <= 65535:
        parser.error("window trebuie sa fie intre 0 si 65535")
    try:
        to_q15_16(args.threshold)
    except ValueError as exc:
        parser.error(str(exc))
    return args


def main() -> int:
    args = parse_args()
    window = args.window
    threshold_raw = to_q15_16(args.threshold)
    model = ZScoreReference(max_window=64)
    link: HardwareLink | None = None
    rows: list[dict[str, object]] = []
    sample_index = 0
    passed = 0
    failed = 0

    print("=== TEST MANUAL Z-SCORE PE BASYS 3 ===")
    print(f"Port: {args.port} | Baud: {args.baud}")
    print(f"Configuratie initiala: N={window}, T={threshold_raw / SCALE:.8f}")
    input("Apasa si elibereaza BTNC pe placa, apoi apasa Enter aici pentru a incepe... ")

    try:
        link = HardwareLink(args.port, args.baud, args.timeout)
        link.serial.reset_input_buffer()
        link.configure(window, threshold_raw)
        print("\nConectat. Introdu o valoare pentru esantion si apasa Enter.")
        print("Comenzi: :config N T | :reset | :help | :quit")
        print("Exemplu de secventa: 10, 20, 30, 40, 30, 100, -100\n")

        while True:
            try:
                entered = input(f"[N={window}, T={threshold_raw / SCALE:.4f}] x = ").strip()
            except EOFError:
                print("\nIntrare inchisa. Oprire.")
                break

            if not entered:
                continue

            if entered.lower() in {":quit", ":q", "exit", "quit"}:
                break

            if entered.lower() in {":help", ":h"}:
                print("Comenzi disponibile:")
                print("  :config N T  - trimite o noua configuratie; daca N se schimba, FPGA-ul incepe o fereastra noua")
                print("  :reset       - reseteaza fizic placa (BTNC) si modelul Python")
                print("  :quit        - inchide testul")
                print("  orice numar  - trimite acel esantion catre FPGA")
                continue

            if entered.lower().startswith(":config"):
                parts = entered.split()
                if len(parts) != 3:
                    print("Format corect: :config N T   (exemplu: :config 8 2.5)")
                    continue
                try:
                    new_window = int(parts[1])
                    if not 0 <= new_window <= 65535:
                        raise ValueError("N trebuie sa fie intre 0 si 65535.")
                    new_threshold = to_q15_16(parts[2])
                except ValueError as exc:
                    print(f"Configuratie invalida: {exc}")
                    continue

                window = new_window
                threshold_raw = new_threshold
                link.configure(window, threshold_raw)
                print(f"Configuratie trimisa: N={window}, T={threshold_raw / SCALE:.8f}.")
                if window < 2 or window > 64 or threshold_raw < 0:
                    print("Atentie: configuratia este invalida conform RTL; urmatorul raspuns ar trebui sa aiba status 0x10.")
                elif model.active_window != window:
                    print("La urmatorul esantion, fereastra va intra in warm-up.")
                else:
                    print("N nu s-a schimbat: statisticile existente se pastreaza; s-a schimbat doar configuratia T sau s-a retrimis aceeasi N.")
                continue

            if entered.lower() == ":reset":
                input("Apasa si elibereaza BTNC pe Basys 3, apoi apasa Enter aici... ")
                link.serial.reset_input_buffer()
                model.reset()
                link.configure(window, threshold_raw)
                print("Reset efectuat. Modelul Python si FPGA-ul sunt pregatite pentru o fereastra noua.")
                continue

            try:
                sample_raw = to_q15_16(entered)
            except ValueError as exc:
                print(f"Valoare respinsa: {exc}")
                continue

            sample_index += 1
            expected = model.process_sample(sample_raw, window, threshold_raw)
            actual = link.send_sample(sample_raw)

            same_status = actual.status == expected.status
            same_z = actual.z_score_raw == expected.z_score_raw
            same_sample = actual.sample_raw == expected.sample_raw
            ok = same_status and same_z and same_sample
            if ok:
                passed += 1
            else:
                failed += 1

            expected_z = expected.z_score_raw / SCALE
            actual_z = actual.z_score_raw / SCALE
            print(f"  FPGA:    {decision(actual.status):<24} status=0x{actual.status:02X}  Z={actual_z:.8f}  Z_raw={actual.z_score_raw}")
            print(f"  Python:  {decision(expected.status):<24} status=0x{expected.status:02X}  Z={expected_z:.8f}  Z_raw={expected.z_score_raw}")
            print(f"  Eșantion returnat: {actual.sample_raw / SCALE:.8f} | trimis: {sample_raw / SCALE:.8f}")
            print(f"  COMPARATIE: {'PASS' if ok else 'FAIL'}")
            if not same_status:
                print("    - status diferit")
            if not same_z:
                print("    - Z-Score brut diferit")
            if not same_sample:
                print("    - echo-ul esantionului este diferit")
            print()

            rows.append({
                "index": sample_index,
                "window_N": window,
                "threshold_raw": threshold_raw,
                "sample_raw": sample_raw,
                "sample_value": f"{sample_raw / SCALE:.8f}",
                "expected_status": f"0x{expected.status:02X}",
                "fpga_status": f"0x{actual.status:02X}",
                "expected_z_raw": expected.z_score_raw,
                "fpga_z_raw": actual.z_score_raw,
                "fpga_sample_raw": actual.sample_raw,
                "comparison": "PASS" if ok else "FAIL",
            })

    except KeyboardInterrupt:
        print("\nTest manual intrerupt de utilizator.")
    except Exception as exc:
        print(f"\nEroare: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2
    finally:
        if link is not None:
            link.close()
        if rows:
            RESULTS_DIR.mkdir(parents=True, exist_ok=True)
            report_path = RESULTS_DIR / f"manual_test_{datetime.now():%Y%m%d_%H%M%S}.csv"
            with report_path.open("w", newline="", encoding="utf-8-sig") as handle:
                writer = csv.DictWriter(handle, fieldnames=list(rows[0].keys()))
                writer.writeheader()
                writer.writerows(rows)
            print(f"\nRaport manual salvat: {report_path}")
            print(f"Total: {sample_index} | PASS: {passed} | FAIL: {failed}")

    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())

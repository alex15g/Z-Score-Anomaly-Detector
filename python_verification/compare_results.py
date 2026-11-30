import argparse
import csv
import time
from pathlib import Path

from reference_model import ZScoreReference, int_to_q15_16
from uart_communication import UartClient


TEST_SAMPLES = [10, 20, 30, 40, 30, 100, -100, 25, 35, 20]
RESULTS_DIR = Path(__file__).parent / "results"
CSV_PATH = RESULTS_DIR / "comparison_results.csv"


def get_decision(result) -> str:
    if result.invalid_config:
        return "CONFIG_INVALIDA"
    if result.warmup:
        return "WARMUP"
    if result.overflow:
        return "OVERFLOW"
    if result.stddev_zero:
        return "SIGMA_ZERO"
    if result.is_anomaly:
        return "ANOMALIE"
    return "NORMAL"


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Compara referinta Python cu rezultatele FPGA prin UART."
    )
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--dry-run", action="store_true", help="ruleaza doar referinta software")
    group.add_argument("--port", help="portul serial, de exemplu COM5")
    parser.add_argument("--window", type=int, default=4, help="dimensiunea ferestrei")
    parser.add_argument("--threshold", type=float, default=3.0, help="pragul Z-Score")
    parser.add_argument("--baud", type=int, default=115200, help="baud rate UART")
    args = parser.parse_args()

    if args.window < 2 or args.window > 64:
        parser.error("window trebuie sa fie intre 2 si 64")
    if args.threshold < 0 or args.threshold > 32767.999:
        parser.error("threshold trebuie sa fie nenegativ si sa incapa in Q15.16")

    threshold_raw = int(round(args.threshold * 65536))
    model = ZScoreReference(max_window=64)
    RESULTS_DIR.mkdir(exist_ok=True)
    rows = []
    passed = 0
    failed = 0
    client = None

    try:
        if args.port:
            client = UartClient(args.port, baud_rate=args.baud, timeout=3.0)
            client.configure(args.window, threshold_raw)
            #las timp receptorului FPGA sa preia configuratia
            time.sleep(0.1)

        print(f"Configuratie: N={args.window}, T={args.threshold}")
        print("Mod: referinta software" if args.dry_run else f"Mod: FPGA prin {args.port}")
        print("-" * 94)

        for index, sample in enumerate(TEST_SAMPLES, start=1):
            sample_raw = int_to_q15_16(sample)
            expected = model.process_sample(sample_raw, args.window, threshold_raw)
            expected_decision = get_decision(expected)
            actual_status = ""
            actual_z = ""
            actual_sample = ""
            match_text = "MODEL_ONLY"

            if client is not None:
                actual = client.send_sample(sample_raw)
                actual_status = f"0x{actual.status:02X}"
                actual_z = str(actual.z_score_raw)
                actual_sample = f"{actual.sample_raw / 65536:.6f}"
                same_status = actual.status == expected.status
                same_z = actual.z_score_raw == expected.z_score_raw
                same_sample = actual.sample_raw == expected.sample_raw
                is_match = same_status and same_z and same_sample
                match_text = "PASS" if is_match else "FAIL"

                if is_match:
                    passed += 1
                else:
                    failed += 1

            expected_z = f"{expected.z_score:.6f}" if expected.score_valid else "nedefinit"
            print(
                f"{index:02d}. x={sample:>6} | asteptat={expected_decision:<14} "
                f"| z={expected_z:>10} | status=0x{expected.status:02X} | {match_text}"
            )

            rows.append({
                "index": index,
                "sample": sample,
                "expected_decision": expected_decision,
                "expected_z_raw": expected.z_score_raw,
                "expected_status": f"0x{expected.status:02X}",
                "fpga_z_raw": actual_z,
                "fpga_status": actual_status,
                "fpga_sample": actual_sample,
                "comparison": match_text,
            })

        print("-" * 94)
        if client is None:
            print("Rulare offline terminata. Nu s-a facut comparatia cu FPGA.")
        else:
            print(f"Rezultat comparatie: {passed} PASS, {failed} FAIL din {len(TEST_SAMPLES)} esantioane.")

        with CSV_PATH.open("w", newline="", encoding="utf-8") as csv_file:
            fieldnames = list(rows[0].keys())
            writer = csv.DictWriter(csv_file, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(rows)

        print(f"Raport salvat in: {CSV_PATH}")
        return 1 if failed else 0

    finally:
        if client is not None:
            client.close()


if __name__ == "__main__":
    raise SystemExit(main())

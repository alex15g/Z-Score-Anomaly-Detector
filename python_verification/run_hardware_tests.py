from __future__ import annotations

import argparse
import csv
import random
import sys
import time
from dataclasses import dataclass
from datetime import datetime
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path
from typing import Iterable

from protocol import decode_response, encode_config, encode_sample
from reference_model import SCALE, ZScoreReference


BASE_DIR = Path(__file__).resolve().parent
RESULTS_DIR = BASE_DIR / "results"
CSV_PATH = RESULTS_DIR / "hardware_test_results.csv"
SUMMARY_PATH = RESULTS_DIR / "hardware_test_summary.txt"
MAX_WINDOW = 64


@dataclass(frozen=True)
class Phase:
    """O configuratie N/T si secventa de esantioane trimise sub acea configuratie."""

    window: int
    threshold_raw: int
    samples: tuple[int, ...]
    label: str = ""


@dataclass(frozen=True)
class Scenario:
    case_id: int
    category: str
    name: str
    phases: tuple[Phase, ...]


def q(value: str | int | Decimal) -> int:
    """Convertesc o valoare zecimala in Q15.16 cu rotunjire la cel mai apropiat raw."""
    raw = int((Decimal(str(value)) * Decimal(SCALE)).to_integral_value(rounding=ROUND_HALF_UP))
    if not -(1 << 31) <= raw <= (1 << 31) - 1:
        raise ValueError(f"Valoarea {value} nu incape in Q15.16.")
    return raw


def raw(value: int) -> int:
    """Folosesc direct o valoare raw Q15.16."""
    if not -(1 << 31) <= value <= (1 << 31) - 1:
        raise ValueError(f"Valoarea raw {value} nu incape pe 32 de biti signed.")
    return value


def values(*items: str | int | Decimal) -> tuple[int, ...]:
    return tuple(q(item) for item in items)


def phase(window: int, threshold: str | int | Decimal, samples: Iterable[int], label: str = "") -> Phase:
    #pragul poate fi negativ in scenariul de configuratie invalida
    threshold_raw = q(threshold)
    return Phase(window, threshold_raw, tuple(samples), label)


def make_scenarios() -> list[Scenario]:
    """Construiesc exact 45 de scenarii directionate, pe baza comportamentului RTL."""
    scenarios: list[Scenario] = []

    def add(category: str, name: str, *phases: Phase) -> None:
        scenarios.append(Scenario(len(scenarios) + 1, category, name, tuple(phases)))

    base = values(10, 20, 30, 40)
    negative_base = values(-40, -30, -20, -10)

    # 1-10: comportament de baza, warm-up, clasificare si abort pentru anomalii
    add("Basic", "Warm-up si primul scor valid", phase(4, "3.0", (*base, q(30))))
    add("Basic", "Esantion normal", phase(4, "3.0", (*base, q(25))))
    add("Basic", "Anomalie pozitiva", phase(4, "3.0", (*base, q(100))))
    add("Basic", "Anomalie negativa", phase(4, "3.0", (*base, q(-100))))
    add("Basic", "Mai multe actualizari normale", phase(4, "3.0", (*base, *values(25, 35, 20))))
    add("Basic", "Anomalia pozitiva este exclusa din statistici", phase(4, "3.0", (*base, *values(100, 30))))
    add("Basic", "Anomalii pozitive consecutive", phase(4, "3.0", (*base, *values(100, 120, 30))))
    add("Basic", "Anomalii negative consecutive", phase(4, "3.0", (*negative_base, *values(-100, -120, -25))))
    add("Basic", "Fereastra cu valori negative", phase(4, "3.0", (*negative_base, q(-25))))
    add("Basic", "Revenire dupa un varf anomal", phase(4, "3.0", (*values(1, 2, 3, 4), *values(100, 5, 6))))

    # 11-18: configuratii valide si invalide
    add("Configuration", "Fereastra minima N=2", phase(2, "3.0", (*values(0, 2), *values(1, 3))))
    add("Configuration", "Fereastra N=8", phase(8, "3.0", (*values(-4, -3, -2, -1, 0, 1, 2, 3), q(0))))
    add("Configuration", "Fereastra N=16", phase(16, "3.0", (*tuple(q(i) for i in range(-8, 8)), q(0))))
    add("Configuration", "Fereastra maxima N=64", phase(64, "3.0", (*tuple(q(i - 32) for i in range(64)), q(0), q(1))))
    add("Configuration", "Configuratie invalida N=0", phase(0, "3.0", (q(7),)))
    add("Configuration", "Configuratie invalida N=1", phase(1, "3.0", (q(7),)))
    add("Configuration", "Configuratie invalida N=65", phase(65, "3.0", (q(7),)))
    add("Configuration", "Prag negativ - configuratie invalida", phase(4, "-0.5", (q(7),)))

    # 19-25: praguri, inclusiv comparatia stricta la egalitate
    add("Threshold", "Prag T=0", phase(4, "0", (*base, q(25))))
    add("Threshold", "Prag T=1", phase(4, "1.0", (*base, q(30))))
    add("Threshold", "Prag T=2", phase(4, "2.0", (*base, q(100))))
    add("Threshold", "Prag T=3", phase(4, "3.0", (*base, q(100))))
    add("Threshold", "Prag fractionar T=0.5", phase(4, "0.5", (*base, q(25))))
    add("Threshold", "Prag fractionar T=1.25", phase(2, "1.25", (*values(0, 2), q(3))))
    add("Threshold", "Egalitate exacta |Z|=T", phase(2, "1.0", (*values(0, 2), q(2))))

    # 26-35: semne, fractii, rezolutie, margini numerice si cazuri sigma=0/overflow
    add("Numeric", "Valori negative fractionare", phase(4, "3.0", (*values("-4", "-2", "0", "2"), q("-1"))))
    add("Numeric", "Valori pozitive fractionare", phase(4, "3.0", (*values("0.5", "1.5", "2.5", "3.5"), q("2.0"))))
    add("Numeric", "Rezolutie de un LSB", phase(4, "3.0", (*tuple(raw(v) for v in (1, 2, 3, 4)), raw(3))))
    add("Numeric", "Valori foarte apropiate de zero", phase(4, "3.0", (*tuple(raw(v) for v in (-2, -1, 1, 2)), raw(0))))
    add("Numeric", "Esantioane cu semne mixte", phase(4, "3.0", (*values(-10, -1, 2, 9), q(4))))
    add("Numeric", "Aproape de limita pozitiva Q15.16", phase(4, "3.0", (*values(30000, 30001, 30002, 30003), q(30004))))
    add("Numeric", "Aproape de limita negativa Q15.16", phase(4, "3.0", (*values(-32768, -32767, -32766, -32765), q(-32764))))
    add("Numeric", "Overflow la diferenta x-minus-media", phase(4, "3.0", (*values(-20000, -20000, -20000, -20000), q(20000))))
    add("Numeric", "Deviatie standard zero", phase(4, "3.0", (*values(5, 5, 5, 5), *values(5, 6))))
    add("Numeric", "Trunchiere fixed-point pe valori fractionare", phase(4, "3.0", (*tuple(raw(v) for v in (-65537, -32769, 32769, 65537)), raw(16384))))

    # 36-45: eliminarea celui mai vechi esantion, circular buffer si reconfigurare
    add("Sliding window", "Eliminarea succesiva a celui mai vechi esantion", phase(4, "3.0", (*values(1, 2, 3, 4), *values(5, 6, 7, 8))))
    add("Sliding window", "Efectul eliminarii valorilor vechi asupra mediei", phase(4, "3.0", (*values(0, 0, 0, 100), *values(0, 0, 0, 0))))
    add("Sliding window", "Anomalia nu intra in fereastra glisanta", phase(4, "3.0", (*base, *values(100, 30, 25))))
    add("Sliding window", "Pointer circular dupa anomalii consecutive", phase(4, "3.0", (*values(0, 1, 2, 3), *values(100, -100, 2, 3, 4, 5, 6))))
    add(
        "Sliding window",
        "Schimbarea pragului fara resetarea statisticilor",
        phase(4, "3.0", (*base, q(100)), "prag initial"),
        phase(4, "20.0", (q(100),), "prag marit"),
        phase(4, "0.0", (q(30),), "prag coborat"),
    )
    add(
        "Sliding window",
        "Reconfigurare N=4 catre N=8",
        phase(4, "3.0", (*values(1, 2, 3, 4), q(5)), "fereastra initiala"),
        phase(8, "3.0", (*values(-4, -3, -2, -1, 0, 1, 2, 3), q(0)), "fereastra noua"),
    )
    add(
        "Sliding window",
        "Reconfigurare N=8 catre N=2",
        phase(8, "3.0", (*values(-4, -3, -2, -1, 0, 1, 2, 3), q(0)), "fereastra initiala"),
        phase(2, "3.0", (*values(10, 12), q(11)), "fereastra redusa"),
    )
    add(
        "Sliding window",
        "Reconfigurare N=4 catre N=3 dupa anomalie",
        phase(4, "3.0", (*base, q(100)), "fereastra initiala"),
        phase(3, "3.0", (*values(1, 2, 3), q(2)), "fereastra noua"),
    )
    add("Sliding window", "Fereastra constanta si aparitia unei valori diferite", phase(4, "3.0", (*values(7, 7, 7, 7), *values(7, 7, 7, 8, 7))))
    add("Sliding window", "N=64 si mai multe rotiri ale bufferului", phase(64, "3.0", (*tuple(q(i - 32) for i in range(64)), *tuple(q(i) for i in range(32, 48)), q(1000))))

    if len(scenarios) != 45:
        raise AssertionError(f"Trebuiau construite 45 de scenarii, au rezultat {len(scenarios)}.")
    return scenarios


def make_random_samples(count: int, seed: int) -> tuple[int, ...]:
    rng = random.Random(seed)
    result = []
    for _ in range(count + 16):  #primele 16 esantioane umplu fereastra, urmatoarele sunt testate
        value = Decimal(str(rng.uniform(-8.0, 8.0)))
        result.append(q(value))
    return tuple(result)


class HardwareLink:
    def __init__(self, port: str, baud: int, timeout: float):
        try:
            import serial
        except ImportError as exc:
            raise RuntimeError("PySerial lipseste. Ruleaza: python -m pip install pyserial") from exc

        self.timeout = timeout
        self.serial = serial.Serial(
            port=port,
            baudrate=baud,
            bytesize=serial.EIGHTBITS,
            parity=serial.PARITY_NONE,
            stopbits=serial.STOPBITS_ONE,
            timeout=0.1,
            write_timeout=timeout,
        )

    def configure(self, window: int, threshold_raw: int) -> None:
        self.serial.write(encode_config(window, threshold_raw))
        self.serial.flush()
        #un pachet de configurare are 7 bytes; las parserul UART timp sa-l consume
        time.sleep(0.01)

    def send_sample(self, sample_raw: int):
        self.serial.write(encode_sample(sample_raw))
        self.serial.flush()
        packet = self._read_exactly(9)
        return decode_response(packet)

    def _read_exactly(self, length: int) -> bytes:
        received = bytearray()
        deadline = time.monotonic() + self.timeout
        while len(received) < length and time.monotonic() < deadline:
            chunk = self.serial.read(length - len(received))
            if chunk:
                received.extend(chunk)
        if len(received) != length:
            raise TimeoutError(f"Timeout UART: primiti {len(received)} din {length} bytes.")
        return bytes(received)

    def close(self) -> None:
        if self.serial.is_open:
            self.serial.close()


class TestRunner:
    def __init__(self, link: HardwareLink | None, max_window: int = MAX_WINDOW):
        self.link = link
        self.model = ZScoreReference(max_window=max_window)
        self.rows: list[dict[str, object]] = []
        self.scenario_results: list[dict[str, object]] = []
        self.sample_passed = 0
        self.sample_failed = 0
        self.model_only = link is None
        self.current_case = ""
        self.global_sample_index = 0

    @staticmethod
    def decision(status: int) -> str:
        if status & (1 << 4):
            return "CONFIG_INVALIDA"
        if status & (1 << 5):
            return "WARMUP"
        if status & (1 << 3):
            return "OVERFLOW"
        if status & (1 << 2):
            return "SIGMA_ZERO"
        if status & (1 << 0):
            return "ANOMALIE"
        if status & (1 << 1):
            return "NORMAL"
        return "FARA_SCOR"

    def send_one(
        self,
        *,
        case_id: str,
        category: str,
        case_name: str,
        phase_name: str,
        window: int,
        threshold_raw: int,
        sample_raw: int,
        is_setup: bool = False,
    ) -> bool:
        self.global_sample_index += 1
        expected = self.model.process_sample(sample_raw, window, threshold_raw)
        actual_status = ""
        actual_z = ""
        actual_sample = ""
        comparison = "MODEL_ONLY" if self.model_only else "PASS"
        detail = ""

        if self.link is not None:
            actual = self.link.send_sample(sample_raw)
            actual_status = f"0x{actual.status:02X}"
            actual_z = str(actual.z_score_raw)
            actual_sample = str(actual.sample_raw)
            checks = {
                "status": actual.status == expected.status,
                "z_score": actual.z_score_raw == expected.z_score_raw,
                "sample_echo": actual.sample_raw == expected.sample_raw,
            }
            failed_checks = [name for name, ok in checks.items() if not ok]
            if failed_checks:
                comparison = "FAIL"
                detail = ", ".join(failed_checks)
                self.sample_failed += 1
            else:
                self.sample_passed += 1

        row = {
            "global_index": self.global_sample_index,
            "case_id": case_id,
            "category": category,
            "case_name": case_name,
            "phase": phase_name,
            "window_N": window,
            "threshold_raw": threshold_raw,
            "sample_raw": sample_raw,
            "sample_value": f"{sample_raw / SCALE:.8f}",
            "expected_decision": self.decision(expected.status),
            "expected_z_raw": expected.z_score_raw,
            "expected_status": f"0x{expected.status:02X}",
            "fpga_z_raw": actual_z,
            "fpga_status": actual_status,
            "fpga_sample_raw": actual_sample,
            "comparison": comparison,
            "failed_fields": detail,
            "row_type": "SETUP" if is_setup else "TEST",
        }
        self.rows.append(row)
        return comparison != "FAIL"

    def prepare_fresh_window(self, scenario: Scenario) -> None:
        """Daca N-ul curent este acelasi, schimb temporar N ca sa fortez o fereastra noua."""
        first_phase = scenario.phases[0]
        target_n = first_phase.window
        if target_n < 2 or target_n > MAX_WINDOW:
            return
        if first_phase.threshold_raw < 0:
            return
        if self.model.active_window == target_n:
            bridge_n = 3 if target_n == 2 else 2
            bridge_threshold = first_phase.threshold_raw
            self.link.configure(bridge_n, bridge_threshold) if self.link is not None else None
            self.send_one(
                case_id=f"{scenario.case_id:02d}-SETUP",
                category="SETUP",
                case_name="Reset logic prin schimbarea temporara a ferestrei",
                phase_name=f"N={bridge_n}",
                window=bridge_n,
                threshold_raw=bridge_threshold,
                sample_raw=q(0),
                is_setup=True,
            )

    def run_scenario(self, scenario: Scenario, ordinal: int, total: int) -> None:
        self.prepare_fresh_window(scenario)
        start_row = len(self.rows)

        for phase_index, current_phase in enumerate(scenario.phases, start=1):
            if self.link is not None:
                self.link.configure(current_phase.window, current_phase.threshold_raw)

            phase_name = current_phase.label or f"faza_{phase_index}"
            for sample_raw in current_phase.samples:
                self.send_one(
                    case_id=f"{scenario.case_id:02d}",
                    category=scenario.category,
                    case_name=scenario.name,
                    phase_name=phase_name,
                    window=current_phase.window,
                    threshold_raw=current_phase.threshold_raw,
                    sample_raw=sample_raw,
                )

        scenario_rows = self.rows[start_row:]
        failed = sum(1 for row in scenario_rows if row["comparison"] == "FAIL")
        tested = sum(1 for row in scenario_rows if row["row_type"] == "TEST")
        status = "MODEL_ONLY" if self.model_only else ("FAIL" if failed else "PASS")
        self.scenario_results.append({
            "case_id": f"{scenario.case_id:02d}",
            "category": scenario.category,
            "case_name": scenario.name,
            "samples": tested,
            "failed_samples": failed,
            "result": status,
        })
        print(f"[{ordinal:02d}/{total:02d}] {scenario.case_id:02d} {scenario.name}: {status} ({tested} esantioane)")

    def run_random(self, count: int, seed: int) -> None:
        window = 16
        threshold_raw = q("2.5")
        random_samples = make_random_samples(count, seed)
        if self.model.active_window == window:
            #schimb temporar N pentru a incepe testul aleatoriu cu o fereastra curata
            bridge_n = 2
            if self.link is not None:
                self.link.configure(bridge_n, threshold_raw)
            self.send_one(
                case_id="RND-SETUP",
                category="SETUP",
                case_name="Reset logic inainte de testele aleatorii",
                phase_name=f"N={bridge_n}",
                window=bridge_n,
                threshold_raw=threshold_raw,
                sample_raw=q(0),
                is_setup=True,
            )

        if self.link is not None:
            self.link.configure(window, threshold_raw)
        start_row = len(self.rows)
        for index, sample_raw in enumerate(random_samples, start=1):
            self.send_one(
                case_id="RND-100",
                category="Random",
                case_name=f"Secventa pseudo-aleatorie seed={seed}",
                phase_name="warmup" if index <= window else f"random_{index - window:03d}",
                window=window,
                threshold_raw=threshold_raw,
                sample_raw=sample_raw,
            )
        random_rows = self.rows[start_row:]
        probe_rows = [row for row in random_rows if row["phase"].startswith("random_")]
        failed = sum(1 for row in probe_rows if row["comparison"] == "FAIL")
        status = "MODEL_ONLY" if self.model_only else ("FAIL" if failed else "PASS")
        self.scenario_results.append({
            "case_id": "RND-100",
            "category": "Random",
            "case_name": f"{count} esantioane pseudo-aleatorii, seed={seed}",
            "samples": len(probe_rows),
            "failed_samples": failed,
            "result": status,
        })
        print(f"[RND] {count} esantioane pseudo-aleatorii: {status} (N={window}, T=2.5, seed={seed})")

    def save_reports(self, seed: int, random_count: int) -> None:
        RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        fieldnames = [
            "global_index", "case_id", "category", "case_name", "phase", "window_N",
            "threshold_raw", "sample_raw", "sample_value", "expected_decision", "expected_z_raw",
            "expected_status", "fpga_z_raw", "fpga_status", "fpga_sample_raw", "comparison",
            "failed_fields", "row_type",
        ]
        with CSV_PATH.open("w", newline="", encoding="utf-8-sig") as csv_file:
            writer = csv.DictWriter(csv_file, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(self.rows)

        mode = "MODEL_ONLY" if self.model_only else "FPGA_UART"
        total_cases = sum(1 for item in self.scenario_results if item["category"] != "Random")
        passed_cases = sum(1 for item in self.scenario_results if item["category"] != "Random" and item["result"] == "PASS")
        failed_cases = sum(1 for item in self.scenario_results if item["category"] != "Random" and item["result"] == "FAIL")
        random_case = next((item for item in self.scenario_results if item["category"] == "Random"), None)

        lines = [
            "RAPORT TESTARE HARDWARE - Z-SCORE ANOMALY DETECTOR",
            f"Data: {datetime.now().isoformat(timespec='seconds')}",
            f"Mod: {mode}",
            f"Scenarii directionate: {total_cases}",
            f"Scenarii PASS: {passed_cases}",
            f"Scenarii FAIL: {failed_cases}",
            f"Esantioane comparate PASS: {self.sample_passed}",
            f"Esantioane comparate FAIL: {self.sample_failed}",
            f"Seed aleator: {seed}",
            f"Esantioane aleatorii solicitate: {random_count}",
            "",
            "REZULTATE PE CATEGORII:",
        ]
        categories = sorted({str(item["category"]) for item in self.scenario_results if item["category"] != "Random"})
        for category in categories:
            items = [item for item in self.scenario_results if item["category"] == category]
            category_pass = sum(1 for item in items if item["result"] == "PASS")
            category_fail = sum(1 for item in items if item["result"] == "FAIL")
            lines.append(f"  {category}: {category_pass} PASS, {category_fail} FAIL din {len(items)} scenarii")
        if random_case is not None:
            lines.append(f"  Random: {random_case['result']} - {random_case['samples']} probe esantioane, {random_case['failed_samples']} esecuri")

        lines.extend(["", "DETALII SCENARII:"])
        for item in self.scenario_results:
            lines.append(
                f"  {item['case_id']} | {item['category']} | {item['case_name']} | "
                f"{item['result']} | probe={item['samples']} | fail={item['failed_samples']}"
            )
        lines.extend(["", f"CSV: {CSV_PATH}"])
        SUMMARY_PATH.write_text("\n".join(lines), encoding="utf-8")
        print(f"\nCSV salvat: {CSV_PATH}")
        print(f"Rezumat salvat: {SUMMARY_PATH}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Ruleaza 45 de scenarii directionate si teste pseudo-aleatorii pentru FPGA Z-Score."
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--port", help="portul COM al placii, de exemplu COM11")
    mode.add_argument("--dry-run", action="store_true", help="ruleaza doar modelul software, fara FPGA")
    parser.add_argument("--baud", type=int, default=115200, help="baud rate UART; implicit 115200")
    parser.add_argument("--timeout", type=float, default=3.0, help="timeout UART in secunde; implicit 3")
    parser.add_argument("--random-count", type=int, default=100, help="numarul de probe pseudo-aleatorii; implicit 100")
    parser.add_argument("--seed", type=int, default=20261112, help="seed reproductibil pentru testele aleatorii")
    parser.add_argument("--no-random", action="store_true", help="sare peste secventa pseudo-aleatorie")
    parser.add_argument("--skip-reset-prompt", action="store_true", help="nu cere confirmarea resetului fizic BTNC")
    args = parser.parse_args()
    if args.baud <= 0:
        parser.error("baud trebuie sa fie pozitiv")
    if args.timeout <= 0:
        parser.error("timeout trebuie sa fie pozitiv")
    if args.random_count < 0:
        parser.error("random-count nu poate fi negativ")
    return args


def main() -> int:
    args = parse_args()
    scenarios = make_scenarios()
    link: HardwareLink | None = None
    runner = TestRunner(None)

    try:
        if args.port:
            if not args.skip_reset_prompt:
                input(
                    "\nINAINTE DE TEST: apasa si elibereaza BTNC pe Basys 3 pentru reset complet, "
                    "apoi apasa Enter aici.\n"
                )
            link = HardwareLink(args.port, args.baud, args.timeout)
            runner = TestRunner(link)
            time.sleep(0.1)
            print(f"Conectat la {args.port} la {args.baud} baud.")
        else:
            print("Mod DRY-RUN: nu se comunica cu FPGA; rezultatele sunt doar ale modelului Python.")

        print(f"\nPornesc {len(scenarios)} scenarii directionate.")
        for ordinal, scenario in enumerate(scenarios, start=1):
            runner.run_scenario(scenario, ordinal, len(scenarios))

        if not args.no_random and args.random_count:
            runner.run_random(args.random_count, args.seed)

        runner.save_reports(args.seed, 0 if args.no_random else args.random_count)

        if args.dry_run:
            print("\nDRY-RUN incheiat. Acesta NU valideaza hardware-ul.")
            return 0

        directed_failed = sum(1 for item in runner.scenario_results if item["category"] != "Random" and item["result"] == "FAIL")
        random_failed = sum(1 for item in runner.scenario_results if item["category"] == "Random" and item["result"] == "FAIL")
        if runner.sample_failed or directed_failed or random_failed:
            print("\nTESTARE INCHEIATA CU ERORI. Verifica CSV-ul si sumarul.")
            return 1
        print(
            f"\nTESTARE HARDWARE REUSITA: {len(scenarios)} scenarii directionate si "
            f"{0 if args.no_random else args.random_count} probe pseudo-aleatorii, fara diferente."
        )
        return 0

    except KeyboardInterrupt:
        print("\nTestarea a fost intrerupta de utilizator.")
        if runner.rows:
            runner.save_reports(args.seed, 0 if args.no_random else args.random_count)
        return 130
    except Exception as exc:
        print(f"\nEROARE: {type(exc).__name__}: {exc}", file=sys.stderr)
        if runner.rows:
            runner.save_reports(args.seed, 0 if args.no_random else args.random_count)
        return 2
    finally:
        if link is not None:
            link.close()


if __name__ == "__main__":
    raise SystemExit(main())

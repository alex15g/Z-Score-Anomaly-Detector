from __future__ import annotations

import argparse
import csv
import math
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

SCALE = 1 << 16
BASE_DIR = Path(__file__).resolve().parent
RESULTS_DIR = BASE_DIR / "results"


@dataclass
class PlotRow:
    index: int
    sample: float
    z_score: float | None
    threshold: float | None
    status: int
    comparison: str
    case_id: str


def parse_int(value: Any, default: int | None = None) -> int | None:
    """Converteste valori CSV intregi, inclusiv reprezentari hex de tip 0x03."""
    if value is None:
        return default
    text = str(value).strip()
    if not text:
        return default
    try:
        return int(text, 0)
    except ValueError:
        try:
            return int(float(text))
        except (ValueError, OverflowError):
            return default


def parse_float(value: Any, default: float | None = None) -> float | None:
    if value is None:
        return default
    text = str(value).strip().replace(",", ".")
    if not text:
        return default
    try:
        result = float(text)
    except ValueError:
        return default
    return result if math.isfinite(result) else default


def parse_status(value: Any) -> int | None:
    return parse_int(value)


def find_default_csv() -> Path:
    """Alege cel mai nou CSV manual; daca nu exista, foloseste testarea automata."""
    manual_files = list(RESULTS_DIR.glob("manual_test_*.csv")) if RESULTS_DIR.exists() else []
    if manual_files:
        return max(manual_files, key=lambda path: path.stat().st_mtime)

    hardware_csv = RESULTS_DIR / "hardware_test_results.csv"
    if hardware_csv.exists():
        return hardware_csv

    raise FileNotFoundError(
        "Nu am gasit un CSV de testare. Pune plot_results.py langa folderul results/ "
        "sau indica explicit calea cu --csv."
    )


def read_csv_rows(csv_path: Path, tests_only: bool = False) -> tuple[list[PlotRow], str, int]:
    if not csv_path.exists():
        raise FileNotFoundError(f"Fisierul CSV nu exista: {csv_path}")

    with csv_path.open("r", newline="", encoding="utf-8-sig") as handle:
        sample = handle.read(4096)
        handle.seek(0)
        try:
            dialect = csv.Sniffer().sniff(sample, delimiters=",;\t")
        except csv.Error:
            dialect = csv.excel
        reader = csv.DictReader(handle, dialect=dialect)
        if not reader.fieldnames:
            raise ValueError("CSV-ul nu contine un antet valid.")

        headers = {name.strip() for name in reader.fieldnames if name}
        # Ambele formate sunt acceptate:
        # manual_hardware_test.py: index, sample_raw, fpga_status, fpga_z_raw...
        # run_hardware_tests.py: global_index, sample_raw, fpga_status, fpga_z_raw...
        index_column = "global_index" if "global_index" in headers else "index"
        if index_column not in headers:
            raise ValueError("CSV-ul nu contine coloana 'index' sau 'global_index'.")
        if "fpga_status" not in headers:
            raise ValueError("CSV-ul nu contine 'fpga_status'; am nevoie de rezultate citite de la FPGA.")

        rows: list[PlotRow] = []
        skipped = 0
        for row in reader:
            if tests_only and str(row.get("row_type", "TEST")).strip().upper() == "SETUP":
                skipped += 1
                continue

            status = parse_status(row.get("fpga_status"))
            if status is None:
                skipped += 1
                continue

            # Folosesc eșantionul returnat de FPGA atunci cand coloana exista;
            # altfel folosesc valoarea transmisa, pastrata in sample_raw/sample_value.
            echoed_sample_raw = parse_int(row.get("fpga_sample_raw"))
            sent_sample_raw = parse_int(row.get("sample_raw"))
            sample_value = parse_float(row.get("sample_value"))
            if echoed_sample_raw is not None:
                sample_value = echoed_sample_raw / SCALE
            elif sent_sample_raw is not None:
                sample_value = sent_sample_raw / SCALE
            if sample_value is None:
                skipped += 1
                continue

            z_raw = parse_int(row.get("fpga_z_raw"))
            if z_raw is None:
                # Unele exporturi pot avea doar scorul FPGA intr-o coloana generica.
                z_raw = parse_int(row.get("z_score_raw"))

            # Bit 1 = z-score valid. Warm-up, sigma zero si overflow nu au un scor valid.
            z_value = z_raw / SCALE if z_raw is not None and (status & 0x02) else None

            threshold_raw = parse_int(row.get("threshold_raw"))
            threshold = threshold_raw / SCALE if threshold_raw is not None and threshold_raw >= 0 else None

            index = parse_int(row.get(index_column))
            if index is None:
                index = len(rows) + 1

            rows.append(
                PlotRow(
                    index=index,
                    sample=sample_value,
                    z_score=z_value,
                    threshold=threshold,
                    status=status,
                    comparison=str(row.get("comparison", "")).strip().upper(),
                    case_id=str(row.get("case_id", "")).strip(),
                )
            )

    if not rows:
        raise ValueError(
            "Nu am gasit randuri valide cu status FPGA si esantion. "
            "Verifica daca CSV-ul contine rezultate reale FPGA_UART, nu MODEL_ONLY."
        )

    return rows, index_column, skipped


def make_plot(csv_path: Path, output_path: Path, rows: list[PlotRow], show: bool) -> None:
    try:
        import matplotlib.pyplot as plt
    except ImportError as exc:
        raise RuntimeError(
            "Lipseste Matplotlib. Instaleaza-l cu: python -m pip install matplotlib"
        ) from exc

    x = [row.index for row in rows]
    samples = [row.sample for row in rows]
    z_values = [row.z_score if row.z_score is not None else float("nan") for row in rows]
    thresholds = [row.threshold if row.threshold is not None else float("nan") for row in rows]

    # In CSV-ul automat, fiecare case_id este un scenariu independent.
    # Intrerup liniile intre scenarii ca sa nu sugerez continuitate falsa.
    line_x: list[float] = []
    line_samples: list[float] = []
    line_z: list[float] = []
    line_thresholds: list[float] = []
    previous_case = ""
    for row in rows:
        if previous_case and row.case_id and row.case_id != previous_case:
            line_x.append(float("nan"))
            line_samples.append(float("nan"))
            line_z.append(float("nan"))
            line_thresholds.append(float("nan"))
        line_x.append(float(row.index))
        line_samples.append(row.sample)
        line_z.append(row.z_score if row.z_score is not None else float("nan"))
        line_thresholds.append(row.threshold if row.threshold is not None else float("nan"))
        if row.case_id:
            previous_case = row.case_id

    warmup_x = [row.index for row in rows if row.status & 0x20]
    warmup_y = [row.sample for row in rows if row.status & 0x20]
    anomaly_x = [row.index for row in rows if row.status & 0x01]
    anomaly_y = [row.sample for row in rows if row.status & 0x01]
    normal_x = [row.index for row in rows if (row.status & 0x02) and not (row.status & 0x01)]
    normal_y = [row.sample for row in rows if (row.status & 0x02) and not (row.status & 0x01)]
    sigma_zero_x = [row.index for row in rows if (row.status & 0x04) and not (row.status & 0x01)]
    sigma_zero_y = [row.sample for row in rows if (row.status & 0x04) and not (row.status & 0x01)]
    invalid_x = [row.index for row in rows if (row.status & 0x10) or (row.status & 0x08)]
    invalid_y = [row.sample for row in rows if (row.status & 0x10) or (row.status & 0x08)]

    # Marcheaza eventualele comparatii nereusite fara a ascunde clasificarea FPGA.
    failed_x = [row.index for row in rows if row.comparison == "FAIL"]
    failed_y = [row.sample for row in rows if row.comparison == "FAIL"]

    fig, (ax_samples, ax_z) = plt.subplots(
        2, 1, figsize=(13, 8), sharex=True, gridspec_kw={"height_ratios": [1.15, 1]}
    )
    fig.suptitle("Z-Score Anomaly Detection — FPGA Hardware Results", fontsize=16, fontweight="bold")

    # Graficul de sus: esantioanele trimise si clasificarea primita de la FPGA.
    ax_samples.plot(line_x, line_samples, linewidth=1.35, marker=".", markersize=4, label="Sample stream")
    if warmup_x:
        ax_samples.scatter(warmup_x, warmup_y, marker="o", s=48, label="Warm-up", zorder=4)
    if normal_x:
        ax_samples.scatter(normal_x, normal_y, marker="o", s=48, label="Normal", zorder=5)
    if anomaly_x:
        ax_samples.scatter(anomaly_x, anomaly_y, marker="X", s=90, label="Anomaly", zorder=6)
    if sigma_zero_x:
        ax_samples.scatter(sigma_zero_x, sigma_zero_y, marker="s", s=62, label="Zero standard deviation", zorder=5)
    if invalid_x:
        ax_samples.scatter(invalid_x, invalid_y, marker="^", s=75, label="Invalid / overflow", zorder=6)
    if failed_x:
        ax_samples.scatter(failed_x, failed_y, marker="D", s=100, facecolors="none", linewidths=2,
                           label="FPGA/Python mismatch", zorder=7)
    ax_samples.set_title("Streaming samples and FPGA classification")
    ax_samples.set_ylabel("Sample value")
    ax_samples.grid(True, alpha=0.25)
    ax_samples.legend(loc="best", ncols=3, fontsize=9)

    # Graficul de jos: Z-score si pragul folosit pentru fiecare esantion.
    z_normal_x = [row.index for row in rows if row.z_score is not None and not (row.status & 0x01)]
    z_normal_y = [row.z_score for row in rows if row.z_score is not None and not (row.status & 0x01)]
    z_anomaly_x = [row.index for row in rows if row.z_score is not None and (row.status & 0x01)]
    z_anomaly_y = [row.z_score for row in rows if row.z_score is not None and (row.status & 0x01)]

    ax_z.plot(line_x, line_z, linewidth=1.2, marker=".", markersize=4, label="Z-score")
    if z_normal_x:
        ax_z.scatter(z_normal_x, z_normal_y, marker="o", s=42, label="Normal score", zorder=5)
    if z_anomaly_x:
        ax_z.scatter(z_anomaly_x, z_anomaly_y, marker="X", s=85, label="Anomaly score", zorder=6)

    # Pragurile sunt citite din CSV; pot varia in timpul aceleiasi sesiuni.
    positive_threshold = [t if math.isfinite(t) else float("nan") for t in thresholds]
    negative_threshold = [-t if math.isfinite(t) else float("nan") for t in thresholds]
    ax_z.step(line_x, line_thresholds, where="mid", linestyle="--", linewidth=1.3, label="+T threshold")
    ax_z.step(line_x, [-t if math.isfinite(t) else float("nan") for t in line_thresholds],
              where="mid", linestyle="--", linewidth=1.3, label="-T threshold")
    ax_z.axhline(0, linewidth=0.8, alpha=0.55)
    ax_z.set_title("Z-score monitoring and configured thresholds")
    ax_z.set_xlabel("Sample index")
    ax_z.set_ylabel("Z-score")
    ax_z.grid(True, alpha=0.25)
    ax_z.legend(loc="best", ncols=2, fontsize=9)

    total = len(rows)
    anomalies = sum(1 for row in rows if row.status & 0x01)
    warmups = sum(1 for row in rows if row.status & 0x20)
    normal = sum(1 for row in rows if (row.status & 0x02) and not (row.status & 0x01))
    failed = sum(1 for row in rows if row.comparison == "FAIL")
    fig.text(
        0.5,
        0.012,
        f"Samples: {total}    Normal: {normal}    Anomalies: {anomalies}    Warm-up: {warmups}    FPGA/Python mismatches: {failed}",
        ha="center",
        fontsize=9,
    )
    fig.tight_layout(rect=(0.02, 0.045, 0.98, 0.94))

    output_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(output_path, dpi=180, bbox_inches="tight")
    print(f"Grafic salvat: {output_path}")
    print(
        f"Randuri: {total} | Normale: {normal} | Anomalii: {anomalies} | "
        f"Warm-up: {warmups} | Comparatii FAIL: {failed}"
    )

    if show:
        plt.show()
    else:
        plt.close(fig)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Genereaza doua grafice din CSV-urile de testare hardware Z-Score."
    )
    parser.add_argument(
        "--csv",
        type=Path,
        default=None,
        help="CSV sursa. Implicit: cel mai nou manual_test_*.csv, apoi hardware_test_results.csv.",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Imagine PNG de iesire. Implicit: <nume_csv>_plot.png in acelasi director.",
    )
    parser.add_argument(
        "--tests-only",
        action="store_true",
        help="Pentru CSV-ul automat, exclude randurile SETUP si pastreaza doar TEST.",
    )
    parser.add_argument("--no-show", action="store_true", help="Salveaza PNG-ul fara sa deschida fereastra graficului.")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        csv_path = args.csv.expanduser().resolve() if args.csv else find_default_csv().resolve()
        output_path = (
            args.output.expanduser().resolve()
            if args.output
            else csv_path.with_name(f"{csv_path.stem}_plot.png")
        )
        rows, _, skipped = read_csv_rows(csv_path, tests_only=args.tests_only)
        print(f"CSV sursa: {csv_path}")
        if skipped:
            print(f"Randuri omise: {skipped}")
        make_plot(csv_path, output_path, rows, show=not args.no_show)
    except (FileNotFoundError, ValueError, RuntimeError) as exc:
        print(f"Eroare: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

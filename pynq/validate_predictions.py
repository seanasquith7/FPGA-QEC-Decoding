"""
Compare Vivado FPGA Simulation predictions and PyMatching predictions against ground truth
logical qubit flips from the Stim circuit simulation.
"""

import argparse
import json
from pathlib import Path
import numpy as np

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "data"

PL_CLOCK_MHZ = 250.0
NS_PER_CYCLE = 1000.0 / PL_CLOCK_MHZ  # 4.0 ns at 250 MHz


def load_fpga_sim_preds(path: Path) -> np.ndarray:
    rows = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not rows or any(r not in ("0", "1") for r in rows):
        raise ValueError("fpga_sim_preds.txt must contain one '0' or '1' per shot.")
    return np.array([int(r) for r in rows], dtype=np.uint8)


def validate(
    sim_data_path: Path,
    ref_results_path: Path,
    fpga_preds_path: Path,
    total_cycles: int,
    max_round_cycles: int,
) -> dict:
    sim_data = np.load(sim_data_path)
    ref_data = np.load(ref_results_path)

    fpga_bits = load_fpga_sim_preds(fpga_preds_path)
    shots = len(fpga_bits)
    rounds_per_shot = int(sim_data["extractions"]) + 1  # 3 extractions + 1 readout = 4

    truth = sim_data["ground_truth"][:shots].astype(np.uint8)
    soft_bits = ref_data["pymatching_preds"][:shots].astype(np.uint8)
    cpu_latencies_ns = ref_data["shot_latencies"][:shots].astype(np.float64)

    raw_errors = int(np.sum(truth == 1))
    soft_errors = int(np.sum(soft_bits != truth))
    fpga_errors = int(np.sum(fpga_bits != truth))
    matches = int(np.sum(soft_bits == fpga_bits))

    total_time_ns = total_cycles * NS_PER_CYCLE
    fpga_ns_per_shot = total_time_ns / shots
    cpu_mean_ns = float(np.mean(cpu_latencies_ns))
    cpu_median_ns = float(np.median(cpu_latencies_ns))

    return {
        "schema_version": 1,
        "mode": "xsim_simulation",
        "clock_mhz": PL_CLOCK_MHZ,
        "noise": float(sim_data["noise"]),
        "shots": shots,
        "rounds_per_shot": rounds_per_shot,
        "raw_uncorrected": {
            "errors": raw_errors,
            "logical_error_rate": raw_errors / shots,
        },
        "decoders": {
            "software": {
                "source": "pymatching",
                "correct": shots - soft_errors,
                "errors": soft_errors,
                "accuracy": (shots - soft_errors) / shots,
                "logical_error_rate": soft_errors / shots,
            },
            "fpga": {
                "source": "vivado_xsim",
                "correct": shots - fpga_errors,
                "errors": fpga_errors,
                "accuracy": (shots - fpga_errors) / shots,
                "logical_error_rate": fpga_errors / shots,
            },
        },
        "fpga_vs_software": {
            "matches": matches,
            "disagreements": shots - matches,
            "agreement": matches / shots,
        },
        "latency": {
            "total_cycles": total_cycles,
            "total_time_ns": total_time_ns,
            "fpga_cycles_per_shot": total_cycles / shots,
            "fpga_ns_per_shot": fpga_ns_per_shot,
            "fpga_cycles_per_round": total_cycles / (shots * rounds_per_shot),
            "max_round_cycles": max_round_cycles,
            "max_round_ns": max_round_cycles * NS_PER_CYCLE,
            "cpu_mean_ns_per_shot": cpu_mean_ns,
            "cpu_median_ns_per_shot": cpu_median_ns,
            "speedup_vs_cpu_mean": cpu_mean_ns / fpga_ns_per_shot,
            "speedup_vs_cpu_median": cpu_median_ns / fpga_ns_per_shot,
            "faster_device": "fpga" if fpga_ns_per_shot <= cpu_mean_ns else "cpu",
            "relative_speedup": max(cpu_mean_ns, fpga_ns_per_shot) / min(cpu_mean_ns, fpga_ns_per_shot),
        },
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim-data", type=Path, default=DATA_DIR / "sim_data.npz")
    parser.add_argument("--ref-results", type=Path, default=DATA_DIR / "reference_results.npz")
    parser.add_argument("--fpga", type=Path, default=DATA_DIR / "fpga_sim_preds.txt")
    parser.add_argument("--total-cycles", type=int, default=400001)
    parser.add_argument("--max-round-cycles", type=int, default=1)
    parser.add_argument("--output", type=Path, default=DATA_DIR / "validation_report.json")
    args = parser.parse_args()

    try:
        report = validate(
            args.sim_data,
            args.ref_results,
            args.fpga,
            args.total_cycles,
            args.max_round_cycles,
        )
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    except (ValueError, OSError, KeyError) as exc:
        parser.exit(1, f"Error: {exc}\n")

    fpga = report["decoders"]["fpga"]
    soft = report["decoders"]["software"]
    lat = report["latency"]
    comp = report["fpga_vs_software"]

    fpga_ns = lat["fpga_ns_per_shot"]
    cpu_ns = lat["cpu_mean_ns_per_shot"]

    if fpga_ns < cpu_ns:
        comparison = f"FPGA is {cpu_ns / fpga_ns:,.1f}x faster than CPU"
    elif cpu_ns < fpga_ns:
        comparison = f"CPU is {fpga_ns / cpu_ns:,.1f}x faster than FPGA"
    else:
        comparison = "FPGA and CPU are tied (1.0x)"

    print(f"Validated {report['shots']:,} shots (noise={report['noise']}):")
    print(f"  Raw LER               : {report['raw_uncorrected']['logical_error_rate']:.2%}")
    print(f"  PyMatching LER        : {soft['logical_error_rate']:.2%} ({soft['errors']:,} errors)")
    print(f"  FPGA Simulation LER   : {fpga['logical_error_rate']:.2%} ({fpga['errors']:,} errors)")
    print(f"  Decoder Agreement     : {comp['agreement']:.2%} ({comp['matches']:,}/{report['shots']:,})")
    print(f"  FPGA Latency          : {fpga_ns:.2f} ns/shot ({lat['total_cycles']:,} cycles total)")
    print(f"  CPU Latency           : {cpu_ns:,.2f} ns/shot mean")
    print(f"  Comparison            : {comparison}")
    print(f"Saved report to {args.output}")


if __name__ == "__main__":
    main()
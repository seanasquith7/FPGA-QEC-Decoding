"""
Unit tests for lut_precomputation.py
"""

from pathlib import Path
import runpy
import numpy as np
import stim
import pymatching

_HERE = Path(__file__).resolve().parent
REPO_ROOT = _HERE.parent if (_HERE.parent / "python").is_dir() else _HERE.parent.parent
PYTHON_DIR = REPO_ROOT / "python"
DATA_DIR = REPO_ROOT / "data"

if not (DATA_DIR / "sim_data.npz").exists():
    runpy.run_path(str(PYTHON_DIR / "stim_circuit.py"))

runpy.run_path(str(PYTHON_DIR / "lut_precomputation.py"))
lut_table = np.load(DATA_DIR / "lut_table.npy")
sim_data = np.load(DATA_DIR / "sim_data.npz")

LUT_STATES = 65536  # Total states in the 16-bit LUT address (4 rounds x 4 ancillas)


def test_lut_shape_and_values():
    assert lut_table.shape == (LUT_STATES,), (
        f"Expected shape ({LUT_STATES},), got {lut_table.shape}"
    )
    assert set(np.unique(lut_table)).issubset({0, 1}), (
        "LUT entries must be binary (0 or 1)"
    )


def test_all_rounds_empty():
    # When all 16 defect bits across Rounds 0-3 are 0, no logical flip should be predicted
    assert lut_table[0] == 0, "Expected 0 when all 4 rounds have zero defects."


def test_matches_full_pymatching():
    # Under decomposed CSS noise, the 16-bit Z-only LUT must produce 100% identical
    # logical X-flip predictions to full-detector PyMatching across all simulated shots.
    circuit = stim.Circuit(str(sim_data["circuit_str"]))
    dem = circuit.detector_error_model(decompose_errors=True)
    matcher = pymatching.Matching.from_detector_error_model(dem)
    full_preds = matcher.decode_batch(sim_data["dets"])[:, 0].astype(np.uint8)

    z_det = sim_data["z_det"]
    shot_addrs = np.zeros(len(z_det), dtype=np.uint32)
    for rnd in range(4):
        for anc in range(4):
            shot_addrs |= z_det[:, rnd, anc].astype(np.uint32) << (4 * rnd + anc)

    lut_preds = lut_table[shot_addrs]
    assert np.array_equal(lut_preds, full_preds), (
        f"LUT disagreed with full PyMatching on {np.sum(lut_preds != full_preds)} shots."
    )


def test_error_suppression_on_sim_data():
    z_det = sim_data["z_det"]
    ground_truth = sim_data["ground_truth"]
    shot_addrs = np.zeros(len(z_det), dtype=np.uint32)
    for rnd in range(4):
        for anc in range(4):
            shot_addrs |= z_det[:, rnd, anc].astype(np.uint32) << (4 * rnd + anc)

    raw_ler = float(np.mean(ground_truth == 1))
    lut_ler = float(np.mean(lut_table[shot_addrs] != ground_truth))
    assert lut_ler < raw_ler, (
        f"Expected LUT LER ({lut_ler:.5f}) < raw undecoded LER ({raw_ler:.5f})"
    )


if __name__ == "__main__":
    test_lut_shape_and_values()
    print("[PASS] test_lut_shape_and_values")

    test_all_rounds_empty()
    print("[PASS] test_all_rounds_empty")

    test_matches_full_pymatching()
    print("[PASS] test_matches_full_pymatching")

    test_error_suppression_on_sim_data()
    print("[PASS] test_error_suppression_on_sim_data")

    print("\nAll tests passed!")
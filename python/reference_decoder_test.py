# Unit tests for reference_decoder.py

from pathlib import Path
import runpy
import numpy as np

_HERE = Path(__file__).resolve().parent
REPO_ROOT = _HERE.parent if (_HERE.parent / "python").is_dir() else _HERE.parent.parent
PYTHON_DIR = REPO_ROOT / "python"
DATA_DIR = REPO_ROOT / "data"

if not (DATA_DIR / "sim_data.npz").exists():
    runpy.run_path(str(PYTHON_DIR / "stim_circuit.py"))

sim_data = np.load(DATA_DIR / "sim_data.npz")
runpy.run_path(str(PYTHON_DIR / "reference_decoder.py"))
ref_results = np.load(DATA_DIR / "reference_results.npz")


# Verify that pymatching decoding reduces the logical error rate
def test_error_suppression():
    ground_truth = ref_results["ground_truth"]
    preds = ref_results["pymatching_preds"]
    raw_ler = float(ref_results["raw_ler"])
    pymatching_ler = float(ref_results["pymatching_ler"])

    # Verify stored LER scalars match direct array calculations
    assert np.isclose(raw_ler, np.mean(ground_truth == 1)), "raw_ler calculation mismatch"
    assert np.isclose(
        pymatching_ler, np.mean(preds != ground_truth)
    ), "pymatching_ler calculation mismatch"

    # MWPM decoding must reduce the logical error rate below the raw un-decoded rate
    assert pymatching_ler >= 0, f"Expected pymatching_ler ({pymatching_ler:.5f}) >= 0"
    assert pymatching_ler < raw_ler, (
        f"Expected pymatching_ler ({pymatching_ler:.5f}) < raw_ler ({raw_ler:.5f})"
    )


def test_zero_syndrome():
    dets = sim_data["dets"]
    preds = ref_results["pymatching_preds"]

    # Grab indices for each shot where zero detectors were triggered.
    zero_syndrome_indices = np.all(dets == 0, axis=1)
    assert np.all(preds[zero_syndrome_indices] == 0), (
        "All-zero syndromes should produce a zero logical flip prediction"
    )


if __name__ == "__main__":
    test_error_suppression()
    print("[PASS] test_error_suppression")

    test_zero_syndrome()
    print("[PASS] test_zero_syndrome")

    print("\nAll tests passed!")
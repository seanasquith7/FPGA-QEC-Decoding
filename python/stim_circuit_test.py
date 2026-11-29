# Unit tests for stim_circuit.py

from pathlib import Path
import runpy
import numpy as np
import stim

_HERE = Path(__file__).resolve().parent
REPO_ROOT = _HERE.parent if (_HERE.parent / "python").is_dir() else _HERE.parent.parent
PYTHON_DIR = REPO_ROOT / "python"
DATA_DIR = REPO_ROOT / "data"

# Generate simulation outputs from stim_circuit.py
runpy.run_path(str(PYTHON_DIR / "stim_circuit.py"))
sim_data = np.load(DATA_DIR / "sim_data.npz")


def test_z_detector_coords():
    circuit = stim.Circuit(str(sim_data["circuit_str"]))
    coords = circuit.get_detector_coordinates()
    expected_z_indices = [det for det, (x, y, t) in coords.items() if (x + y) % 4 == 0]

    shots = int(sim_data["shots"])
    extractions = int(sim_data["extractions"])
    distance = int(sim_data["distance"])
    num_z_ancillas = (distance ** 2 - 1) // 2

    expected_z_det = sim_data["dets"][:, expected_z_indices].reshape(shots, extractions + 1, num_z_ancillas)
    assert np.array_equal(sim_data["z_det"], expected_z_det), "z_det does not match Z-stabilizers"


def test_defect_to_syndrome():
    z_det = sim_data["z_det"]
    syndromes = sim_data["syndromes"]
    total_rounds = syndromes.shape[1]

    # Round 0 syndrome must equal Round 0 detection event
    assert np.array_equal(syndromes[:, 0, :], z_det[:, 0, :]), "Round 0 syndrome mismatch"

    # Subsequent rounds must satisfy defect[t] == syndrome[t] XOR syndrome[t - 1]
    for t in range(1, total_rounds):
        recovered_defects = syndromes[:, t, :] ^ syndromes[:, t - 1, :]
        assert np.array_equal(recovered_defects, z_det[:, t, :]), f"Round {t} defect mismatch"


def test_syndrome_files():
    bin_path = DATA_DIR / "syndromes.bin"
    txt_path = DATA_DIR / "syndromes.txt"

    assert bin_path.exists(), "data/syndromes.bin was not created"
    assert txt_path.exists(), "data/syndromes.txt was not created"

    shots = int(sim_data["shots"])
    extractions = int(sim_data["extractions"])
    expected_len = shots * (extractions + 1)

    bin_bytes = np.fromfile(bin_path, dtype=np.uint8)
    with open(txt_path, "r") as f:
        txt_lines = [line.strip() for line in f if line.strip()]

    assert bin_bytes.shape == (expected_len,), f"Expected {expected_len} bytes, got {bin_bytes.shape}"
    assert len(txt_lines) == expected_len, f"Expected {expected_len} lines, got {len(txt_lines)}"

    # Upper nibble [7:4] must always be 0 for a 4-ancilla syndrome byte
    assert np.all((bin_bytes >> 4) == 0), "Upper nibble of packed syndrome bytes must be 0"

    # Compare exported bytes against bit-packed syndromes from sim_data.npz
    s = sim_data["syndromes"]
    expected_packed = (
        (s[:, :, 3] << 3) | (s[:, :, 2] << 2) | (s[:, :, 1] << 1) | s[:, :, 0]
    ).astype(np.uint8).ravel()
    assert np.array_equal(bin_bytes, expected_packed), "Packed bytes do not match sim_data.npz"


if __name__ == "__main__":
    test_z_detector_coords()
    print("[PASS] test_z_detector_coords")

    test_defect_to_syndrome()
    print("[PASS] test_defect_to_syndrome")

    test_syndrome_files()
    print("[PASS] test_syndrome_files")

    print("All tests passed!")
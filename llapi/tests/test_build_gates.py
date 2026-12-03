"""Acceptance and evidence retention for experimental native keypad builds."""
from contextlib import redirect_stdout
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

SPEC = importlib.util.spec_from_file_location("build_candidate", Path(__file__).parents[1] / "build_candidate.py")
BUILD = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(BUILD)


class AcceptanceGates(unittest.TestCase):
    def test_five_timing_categories_and_every_reported_value(self):
        categories = ("setup", "hold", "recovery", "removal", "minimum pulse width")
        base = [f"Worst-case {kind} slack is 0.001\n" for kind in categories]
        cases = {
            "all_positive": ("".join(base), True),
            "exact_zero": ("".join(base).replace("0.001", "0.000"), True),
            "later_negative_corner": ("".join(base) + "Worst-case setup slack is -0.001\n", False),
            "missing_pulse_width": ("".join(base[:-1]), False),
            "not_a_number": ("".join(base).replace("0.001", "nan", 1), False),
            "infinite_slack": ("".join(base).replace("0.001", "inf", 1), False),
            "invalid_number": ("".join(base).replace("0.001", "N/A", 1), False),
            "empty_report": ("", False),
            "missing_report": (None, False),
        }
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, (raw, accepted) in cases.items():
                with self.subTest(name=name):
                    report, output = root / (name + ".sta.rpt"), root / (name + ".json")
                    if raw is not None:
                        report.write_text(raw)
                    with redirect_stdout(io.StringIO()):
                        actual = BUILD.timing_gate(report, output)
                    self.assertEqual(actual, accepted)
                    self.assertIs(json.loads(output.read_text())["accepted"], accepted)

    def test_cdc_requires_complete_finite_routed_proof(self):
        contract = {name: "0123456789abcdef" * 4 for name in BUILD.COMMON_RTL}
        base = {"schema_version": 1, "accepted": True, "total_data_paths": 210,
                "bound_ns": 8.0, "max_data_path_delay_ns": 2.5,
                "revision": "Intv_LLAPI", "source_contract_sha256": contract}
        cases = [({}, True), ({"total_data_paths": 44}, False),
                 ({"total_data_paths": 209}, False), ({"total_data_paths": 51}, False),
                 ({"accepted": "true"}, False), ({"accepted": False}, False),
                 ({"bound_ns": 16.0}, False), ({"max_data_path_delay_ns": 8.001}, False),
                 ({"max_data_path_delay_ns": float("nan")}, False),
                 ({"max_data_path_delay_ns": True}, False),
                 ({"max_data_path_delay_ns": None}, False),
                 ({"revision": "Atari5200_LLAPI"}, False),
                 ({"source_contract_sha256": {}}, False),
                 ({"source_contract_sha256": {**contract, "llapi_raw_bridge.sv": "0" * 64}}, False)]
        with tempfile.TemporaryDirectory() as directory:
            receipt = Path(directory) / "CDC.json"
            for update, accepted in cases:
                with self.subTest(update=update):
                    receipt.write_text(json.dumps({**base, **update}))
                    if accepted:
                        self.assertTrue(BUILD.cdc_gate(receipt, "Intv_LLAPI", contract)["accepted"])
                    else:
                        with self.assertRaises(RuntimeError):
                            BUILD.cdc_gate(receipt, "Intv_LLAPI", contract)

    def test_build_outcomes_keep_fresh_artifacts_without_accepting_failures(self):
        # Test orchestration with a tiny real committed tree and mocked Quartus.
        # This is not a fitted-design/timing simulation or an FPGA build claim.
        scenarios = [
            ("accepted_nominal", 0, "fresh", "fresh", True),
            ("failed_after_rbf", 7, "fresh", "fresh", False),
            ("timeout_after_rbf", "timeout", "fresh", "fresh", False),
            ("old_rbf", 0, "stale", "fresh", False),
            ("empty_rbf", 0, "empty", "fresh", False),
            ("old_timing", 0, "fresh", "stale", False),
        ]
        for scenario, returncode, rbf_mode, sta_mode, accepted in scenarios:
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary) / "source"
                root.mkdir()
                revision = "Intv_LLAPI"
                source_files = {
                    revision + ".qsf": "source Intv.qsf\n", revision + ".qpf": "PROJECT_REVISION = Intv_LLAPI\n",
                    "sys/ports.vh": "input clk;\n", "roms/boot.rom": "test fixture ROM\n",
                    ".github/workflows/build.yml": "name: fixture\n",
                    **{"llapi/rtl/" + name: "// fixture " + name + "\n" for name in BUILD.COMMON_RTL},
                }
                for name, contents in source_files.items():
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_text(contents)
                for command in [
                    ["git", "init", "-q"], ["git", "add", "."],
                    ["git", "-c", "user.name=Build tests", "-c", "user.email=tests@example.invalid",
                     "commit", "-qm", "Build fixture"],
                ]:
                    subprocess.run(command, cwd=root, check=True, capture_output=True)
                output = Path(temporary) / "evidence"
                expected_contract = {name: BUILD.sha256(root / "llapi/rtl" / name) for name in BUILD.COMMON_RTL}

                def quartus(command, log, timeout):
                    log.write_text("mock command: " + repr(command) + "\n")
                    if command[:2] == ["quartus_sh", "--version"]:
                        return 0
                    if command[:3] == ["quartus_sh", "--flow", "compile"]:
                        folder = root / "output_files"
                        folder.mkdir()
                        rbf = folder / (revision + ".rbf")
                        rbf.write_bytes(b"" if rbf_mode == "empty" else b"new experimental RBF")
                        if rbf_mode == "stale":
                            os.utime(rbf, ns=(1, 1))
                        sta = folder / (revision + ".sta.rpt")
                        sta.write_text("".join(f"Worst-case {kind} slack is 0.1\n" for kind in BUILD.REQUIRED_TIMING))
                        if sta_mode == "stale":
                            os.utime(sta, ns=(1, 1))
                        # Same filename in another directory must not overwrite
                        # the flow report that was used by the timing gate.
                        (root / (revision + ".sta.rpt")).write_text("Worst-case setup slack is -9\n")
                        (root / "build_id.v").write_text('`define BUILD_DATE "000000"\n')
                        if returncode == "timeout":
                            raise subprocess.TimeoutExpired(command, timeout)
                        return returncode
                    self.assertEqual(command[0], "quartus_sta")
                    cdc = Path(command[-1])
                    cdc.mkdir()
                    (cdc / "CDC.json").write_text(json.dumps({
                        "schema_version": 1, "accepted": True, "total_data_paths": 210,
                        "bound_ns": 8.0, "max_data_path_delay_ns": 2.0,
                        "revision": revision, "source_contract_sha256": expected_contract,
                    }))
                    return 0

                with mock.patch.object(BUILD, "ROOT", root), mock.patch.object(BUILD, "run_command", side_effect=quartus), redirect_stdout(io.StringIO()):
                    info = BUILD.build_candidate(revision, output)
                self.assertIs(info["nominal_candidate_accepted"], accepted)
                self.assertIs(info["stable_accepted"], False)
                self.assertEqual(info["runtime_clock_modes_sta"], "pending")
                self.assertEqual(info["hardware_validation"], "pending")
                self.assertEqual(set(info["source_files_sha256"]), set(source_files))
                self.assertEqual(len(info["source_tree"]), 40)
                self.assertEqual(info, json.loads((output / "BUILD.json").read_text()))
                for name, digest in info["report_files_sha256"].items():
                    self.assertEqual(digest, BUILD.sha256(output / name))
                self.assertIn("generated-inputs/build_id.v", info["report_files_sha256"])
                self.assertEqual(len(info["original_reports"]), 2)
                if rbf_mode == "fresh":
                    self.assertIs(info["rbf_generated"], True)
                    binary = output / "experimental" / (revision + ".rbf")
                    self.assertEqual(info["generated_rbf"]["sha256"], BUILD.sha256(binary))
                    self.assertEqual(info, json.loads((output / "experimental/BUILD.json").read_text()))
                else:
                    self.assertIs(info["rbf_generated"], False)
                    self.assertFalse((output / "experimental").exists())
                if returncode in (7, "timeout"):
                    self.assertIs(info["compile_success"], False)
                    self.assertNotIn("cdc_returncode", info)

    def test_reused_evidence_directory_is_rejected_without_overwrite(self):
        with tempfile.TemporaryDirectory() as temporary:
            output = Path(temporary)
            receipt = output / "BUILD.json"
            receipt.write_text("previous evidence\n")
            with mock.patch.object(BUILD, "run_command") as compile_tool:
                with self.assertRaisesRegex(RuntimeError, "new empty output"):
                    BUILD.build_candidate("Intv_LLAPI", output)
                compile_tool.assert_not_called()
            self.assertEqual(receipt.read_text(), "previous evidence\n")


if __name__ == "__main__":
    unittest.main()

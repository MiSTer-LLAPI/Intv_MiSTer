#!/usr/bin/env python3
"""Exercise the shared real protocol, complete-report validity and104-bit CDC."""
import argparse
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
DRIVER_SHA256 = "e25b23648bab350b452ddf95bc0c02bc0d53407a7751d3ca95de125f6c5de88a"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--output", type=Path, default=ROOT / "llapi-reports/transport")
    args = ap.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    iv = shutil.which(os.environ.get("IVERILOG", "iverilog"))
    vv = shutil.which(os.environ.get("VVP", "vvp"))
    if not iv or not vv:
        raise SystemExit("Install Icarus Verilog or set IVERILOG/VVP paths")
    rtl = ROOT / "llapi/rtl"
    assert hashlib.sha256((rtl / "llapi_protocol.sv").read_bytes()).hexdigest() == DRIVER_SHA256
    gate = (ROOT / "llapi/report_cdc.tcl").read_text()
    bound = re.findall(r"(llapi_\w+\.sv) ([0-9a-f]{64})", gate)
    assert len(bound) == 6
    for name, digest in bound:
        assert hashlib.sha256((rtl / name).read_bytes()).hexdigest() == digest, name
    sources = [str(p) for p in sorted(rtl.glob("*.sv"))]
    cases = [("tb_raw_snapshot", None)] + [
        (bench, period) for bench in ("tb_raw_cdc", "tb_raw_serial")
        for period in (11640, 10417, 17460)
    ]  # IntvNTSC42.95MHz, IntvPAL48MHz, Atari5200 nominal28.64MHz.

    def run(case):
        bench, period = case
        name = bench + (f"_{period}" if period else "")
        binary = out / (name + ".vvp")
        command = [iv, "-g2012", "-s", bench, "-o", str(binary)]
        if period:
            command += [f"-P{bench}.DST_HALF_PS={period}"]
        command += sources + [str(ROOT / "llapi/tests" / (bench + ".sv"))]
        compile_result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=60)
        (out / (name + ".compile.log")).write_text(compile_result.stdout + compile_result.stderr)
        if compile_result.returncode:
            raise RuntimeError(f"{name} compile failed")
        result = subprocess.run([vv, str(binary)], cwd=ROOT, capture_output=True, text=True, timeout=180)
        log = result.stdout + result.stderr
        (out / (name + ".log")).write_text(log)
        records = [json.loads(line[7:]) for line in log.splitlines() if line.startswith("RESULT ")]
        if result.returncode or not records or any(r.get("status") != "PASS" for r in records):
            raise RuntimeError(f"{name} failed: {log[-1500:]}")
        return {"name": name, "records": records, "status": "PASS"}

    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(run, cases))
    tcl = subprocess.run(["tclsh", "llapi/tests/test_cdc_api.tcl"], cwd=ROOT,
                         capture_output=True, text=True, timeout=30)
    (out / "cdc-api.log").write_text(tcl.stdout + tcl.stderr)
    if tcl.returncode:
        raise RuntimeError("CDC API regression failed")
    receipt = {"status": "PASS_SIMULATION_ONLY", "tests": results,
               "driver_sha256": DRIVER_SHA256, "source_contract_files": len(bound),
               "tcl_api_regressions": 23,
               "rtl_sha256": {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(rtl.glob("*.sv"))},
               "physical_cdc_verified": False, "quartus_compiled": False, "hardware_tested": False}
    (out / "TRANSPORT_VALIDATION.json").write_text(json.dumps(receipt, indent=2) + "\n")
    print(json.dumps({"status": receipt["status"], "simulations": len(results), "tcl_cases": 23}))


if __name__ == "__main__":
    main()

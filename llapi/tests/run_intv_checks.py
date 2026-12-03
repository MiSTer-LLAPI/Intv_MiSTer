#!/usr/bin/env python3
"""Check the native Intellivision boundary and simulate its registered LLAPI inputs."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
BASE = "808bbcb4acf30950b7c33144571be2fc95a3498c"
DRIVER_SHA256 = "e25b23648bab350b452ddf95bc0c02bc0d53407a7751d3ca95de125f6c5de88a"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def run(command: list[str], output: Path, name: str) -> subprocess.CompletedProcess:
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=120)
    (output / (name + ".stdout.log")).write_text(result.stdout)
    (output / (name + ".stderr.log")).write_text(result.stderr)
    if result.returncode:
        raise RuntimeError(f"{name} returned {result.returncode}: {result.stderr[-2000:]}")
    return result


def git(*args: str) -> bytes:
    return subprocess.check_output(["git", *args], cwd=ROOT)


def normalized(data: bytes) -> bytes:
    return b"\n".join(line.rstrip() for line in data.splitlines() if line.strip())


def instance(text: str, declaration: str) -> dict[str, str]:
    found = re.findall(re.escape(declaration) + r"\s*\((.*?)\n\);", text, re.S)
    if len(found) != 1:
        raise RuntimeError(f"Expected exactly one {declaration} instance")
    return {name: re.sub(r"\s+", "", value)
            for name, value in re.findall(r"\.(\w+)\(([^()]*)\)", found[0])}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iverilog", default="iverilog")
    parser.add_argument("--vvp", default="vvp")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    iverilog, vvp = shutil.which(args.iverilog), shutil.which(args.vvp)
    if not iverilog or not vvp:
        parser.error("Icarus Verilog and vvp are required")
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    expected_changed = {"intv.sv", "sys/sys_top.v"}
    base_files = set(git("ls-tree", "-r", "--name-only", BASE).decode().splitlines())
    changed = set(git("diff", "--name-only", BASE, "--").decode().splitlines()) & base_files
    if changed != expected_changed:
        raise RuntimeError(f"Unexpected changes to native core: {sorted(changed)}")
    actual_files = set(git("ls-files", "--cached", "--others", "--exclude-standard").decode().splitlines())
    allowed_new = {"Intv_LLAPI.qsf", "Intv_LLAPI.qpf", ".github/workflows/llapi-controller-profiles.yml",
                   "sys/pll_q20.qip"}
    unexpected = [name for name in actual_files - base_files
                  if name not in allowed_new and not name.startswith("llapi/")]
    if unexpected:
        raise RuntimeError(f"Files outside the Intv LLAPI scope: {sorted(unexpected)}")
    pll_forwarding = [line.strip() for line in (ROOT / "sys/pll_q20.qip").read_text().splitlines()
                      if line.strip() and not line.lstrip().startswith("#")]
    if pll_forwarding != ["source [file join $::quartus(qip_path) pll_q17.qip]"]:
        raise RuntimeError("Quartus 20 must reuse the unchanged native PLL bundle")
    if sha((ROOT / "llapi/rtl/llapi_protocol.sv").read_bytes()) != DRIVER_SHA256:
        raise RuntimeError("Enhanced 1.2 driver bytes changed")
    original_menu = re.findall(rb"localparam CONF_STR = \{.*?\n\};", git("show", f"{BASE}:intv.sv"), re.S)
    current_menu = re.findall(rb"localparam CONF_STR = \{.*?\n\};", (ROOT / "intv.sv").read_bytes(), re.S)
    if len(current_menu) != 1 or current_menu != original_menu:
        raise RuntimeError("Intellivision menu/status allocation changed")

    macro_off = []
    with tempfile.TemporaryDirectory(prefix="intv-llapi-scope-") as temporary:
        temp = Path(temporary)
        (temp / "build_id.v").write_text('`define BUILD_DATE "000000"\n')
        for name in sorted(expected_changed):
            base_path = temp / (name.replace("/", "_") + ".base.sv")
            base_path.write_bytes(git("show", f"{BASE}:{name}"))
            results = []
            for label, source in (("base", base_path), ("current", ROOT / name)):
                preprocessed = temp / f"{base_path.stem}.{label}.pp"
                run([iverilog, "-g2012", "-E", "-I", str(temp), "-I", str(ROOT),
                     "-o", str(preprocessed), str(source)], output, f"preprocess-{base_path.stem}-{label}")
                results.append(normalized(preprocessed.read_bytes()))
            if results[0] != results[1]:
                raise RuntimeError(f"Default macro-off input changed: {name}")
            macro_off.append({"source": name, "identical": True, "sha256": sha(results[0])})
        macro_on = {}
        for name in sorted(expected_changed):
            destination = output / (name.replace("/", "_") + ".llapi.pp")
            run([iverilog, "-g2012", "-E", "-DINTELLIVISION_LLAPI=1",
                 "-I", str(temp), "-I", str(ROOT), "-o", str(destination), str(ROOT / name)],
                output, "preprocess-llapi-" + name.replace("/", "_"))
            macro_on[name] = destination.read_text()

    native = instance(macro_on["intv.sv"], "intv_core intv_core")
    hps = instance(macro_on["intv.sv"], "hps_io #(.CONF_STR(CONF_STR)) hps_io")
    bridge = instance(macro_on["intv.sv"], "llapi_raw_bridge llapi_bridge")
    consumer = instance(macro_on["intv.sv"], "intv_llapi_inputs llapi_inputs")
    expected_bridge = {
        "clk_50m": "CLK_50M", "clk_sys": "clk_sys",
        "reset_async": "RESET|!pll_locked|buttons[1]|status[0]",
        "osd_active": "OSD_STATUS", "vblank": "CORE_VBLANK",
        "user_in": "USER_IN", "user_out": "llapi_user_out",
        "report_valid": "llapi_report_valid", "report0": "llapi_report0", "report1": "llapi_report1",
    }
    if bridge != expected_bridge:
        raise RuntimeError(f"Unexpected raw bridge wiring: {bridge}")
    for port in range(4):
        if hps.get(f"joystick_{port}") != f"joystick_{port}" or hps.get(f"joystick_l_analog_{port}") != f"joystick_analog_{port}":
            raise RuntimeError("HPS USB input wiring changed")
        joy = f"llapi_joystick_{port}" if port < 2 else f"joystick_{port}"
        axes = f"llapi_analog_{port}" if port < 2 else f"joystick_analog_{port}"
        if native.get(f"joystick_{port}") != joy or native.get(f"joystick_analog_{port}") != axes:
            raise RuntimeError(f"Native controller/ECS port {port} is miswired")
        if port < 2:
            expected = {f"usb_joy{port}": f"joystick_{port}", f"usb_axes{port}": f"joystick_analog_{port}",
                        f"joy{port}": joy, f"axes{port}": axes, f"report{port}": f"llapi_report{port}"}
            if any(consumer.get(key) != value for key, value in expected.items()):
                raise RuntimeError(f"Consumer borrows or misroutes player {port}")
    if consumer.get("clk_sys") != "clk_sys" or consumer.get("report_valid") != "llapi_report_valid":
        raise RuntimeError("Registered consumer clock/validity is miswired")
    for key, value in {"swap": "swap", "ecs": "ecs", "poreset": "poreset", "reset": "buttons[1]|status[0]"}.items():
        if native.get(key) != value:
            raise RuntimeError(f"Native {key} behavior changed")
    top = macro_on["intv.sv"]
    if len(re.findall(r"assign\s+USER_OUT\s*=\s*llapi_user_out\s*;", top)) != 1 or re.search(r"assign\s+USER_OUT\s*=\s*'1\s*;", top):
        raise RuntimeError("Dedicated USER_OUT ownership is not exclusive")

    # Exercise the actual preprocessed USER_IO assignments with open-drain peers,
    # including SW[1] high and arbitrary HDMI audio, to catch the shared-pin mux.
    system = macro_on["sys/sys_top.v"]
    first = system.index("assign USER_IO[0]")
    last = system.index(";", system.index("assign user_in[6]", first)) + 1
    pin_logic = system[first:last]
    if "SW[1]" in pin_logic or "HDMI_" in pin_logic:
        raise RuntimeError("HDMI-audio override remains on dedicated LLAPI pins")
    pins_bench = output / "tb_actual_user_io.sv"
    pins_bench.write_text('''`timescale 1ns/1ps
module tb_actual_user_io;
reg [6:0] user_out=127, peer=127;
reg [3:0] SW=0;
reg HDMI_I2S=0,HDMI_SCLK=1,HDMI_LRCLK=0;
tri1 [6:0] USER_IO;
wire [6:0] user_in;
integer checks=0;
genvar p;
generate for(p=0;p<7;p=p+1) begin: peer_pins
  assign USER_IO[p]=peer[p]?1'bz:1'b0;
end endgenerate
''' + pin_logic + '''
initial begin
  for(integer a=0;a<128;a=a+1)
    for(integer b=0;b<128;b=b+1)
      for(integer sw=0;sw<2;sw=sw+1) begin
        user_out=a;peer=b;SW=sw?4'b0010:4'b0000;
        HDMI_I2S=sw;HDMI_SCLK=!sw;HDMI_LRCLK=sw;
        #1;
        if(user_in!==(user_out & peer)) $fatal(1,"USER_IO ownership/readback failure");
        checks=checks+1;
      end
  $display("RESULT {\\"test\\":\\"actual_intv_user_io\\",\\"checks\\":%0d,\\"status\\":\\"PASS\\"}",checks);
  $finish;
end
endmodule
''')
    tests = []
    for name, top_name, sources in [
        ("registered-inputs", "tb_intv_inputs", [ROOT / "llapi/rtl/llapi_keypad_source.sv",
          ROOT / "llapi/rtl/llapi_keypad_target.sv", ROOT / "llapi/rtl/intv_llapi_inputs.sv",
          ROOT / "llapi/tests/tb_intv_inputs.sv"]),
        ("actual-user-io", "tb_actual_user_io", [pins_bench]),
    ]:
        binary = output / (name + ".vvp")
        run([iverilog, "-g2012", "-s", top_name, "-o", str(binary)] + [str(p) for p in sources], output, name + "-compile")
        result = run([vvp, str(binary)], output, name + "-run")
        records = [json.loads(line[7:]) for line in result.stdout.splitlines() if line.startswith("RESULT ")]
        if len(records) != 1 or records[0].get("status") != "PASS":
            raise RuntimeError(f"Missing successful {name} result")
        tests.append(records[0])
    qsf = (ROOT / "Intv_LLAPI.qsf").read_text()
    if not all(token in qsf for token in ["source Intv.qsf", '"INTELLIVISION_LLAPI=1"',
              "QIP_FILE llapi/llapi.qip", "SYSTEMVERILOG_FILE llapi/rtl/intv_llapi_inputs.sv",
              "source llapi/cdc_assignments.qsf"]):
        raise RuntimeError("Dedicated Quartus project does not include its consumer")
    result = {
        "status": "PASS_INTELLIVISION_SOURCE_AND_SIMULATION_ONLY",
        "checked_at": datetime.now(timezone.utc).isoformat(), "base_commit": BASE,
        "accepted_driver_sha256": DRIVER_SHA256, "modified_native_files": sorted(changed),
        "macro_off_comparisons": macro_off, "macro_on_native_ports": native,
        "macro_on_consumer_ports": consumer, "macro_on_bridge_ports": bridge,
        "menu_sha256": sha(current_menu[0]), "actual_user_io_logic_sha256": sha(pin_logic.encode()),
        "tests": tests,
        "source_files_sha256": {str(p.relative_to(ROOT)): sha(p.read_bytes())
             for p in sorted((ROOT / "llapi/rtl").glob("*.sv"))},
        "native_preserved_sha256": {name: sha((ROOT / name).read_bytes()) for name in
             ["rtl/intv/intv.vhd", "rtl/intv/intv_pack.vhd", "rtl/pll/pll_0002.v", "Intv.qsf"]},
        "fpga_compiled": False, "physical_cdc_accepted": False, "hardware_tested": False,
        "limits": ["Synthetic reports; actual adapter firmware and controller axes are unverified",
                   "Input wrapper and pin logic simulated; mixed-language complete core not elaborated",
                   "Native DIR16 and ECS/controller-swap code preserved; no physical disc calibration claim",
                   "New full raw mailbox still requires fitted physical CDC/STA validation",
                   "No Quartus build, RBF generation or Update All publication by these checks"],
    }
    (output / "INTV_VALIDATION.json").write_text(json.dumps(result, indent=2) + "\n")
    print(json.dumps({"status": result["status"], "tests": tests, "macro_off_comparisons": len(macro_off)}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

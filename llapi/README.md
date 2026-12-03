# Intellivision LLAPI controller integration

## Status

This is a new, experimental source integration on the native Intellivision
base `808bbcb4acf30950b7c33144571be2fc95a3498c`. It adds two LLAPI ports in the
dedicated `Intv_LLAPI` project. The ordinary `Intv` project retains its original
input path. The current source and synthetic simulations do not establish an
accepted FPGA implementation, RBF, physical adapter compatibility or Update All
publication.

Controller identity selects each mapping automatically. No controller-profile
menu or Controller Guide screen is added. The existing native menu, keyboard,
player swap, ECS players, console reset, video and clock configuration remain
in place.

## Source controllers and native actions

The manufacturer IDs are from the pinned
[DeviceBuddy lookup](https://github.com/ulao/DeviceBuddy/blob/ebebde02951e61784d5d69d52e54f45d07fdb6ca/bliss_box_api.js).
Buttons use the selected FW3/4 contract in the manufacturer's
[mapping table](https://docs.google.com/spreadsheets/d/1Bk3j5kaKfV1tOfzCq3GLKFsff027RdmwOuSfBLM3Ims/edit),
rows 74–81. Raw button indices below start at zero. Translating another console's
actions into Intellivision actions is an explicit mapping choice.

| Source controller | ID | Action Up | Action Bottom Left | Action Bottom Right | Keypad | Movement |
|---|---:|---|---|---|---|---|
| Intellivision | 14 | Top, raw1 | Bottom left, raw0 | Bottom right, raw2 | LLAPI | Native XY/disc |
| Jaguar | 11 | A, raw7 | B, raw1 | C, raw0 | LLAPI | HAT |
| Coleco | 1 | Left, raw0 | Right, raw1 | Same-player USB | LLAPI | HAT |
| Coleco SAC | 34 | Yellow, raw0 | Red, raw1 | Purple, raw2 | LLAPI | HAT |
| Atari 5200 | 6 | Upper fire, raw0 | Lower fire, raw1 | Same-player USB | LLAPI | Native XY/disc |
| Atari keypad | 43 | Same-player USB | Same-player USB | Same-player USB | LLAPI | Same-player USB |
| SNES NTT Data | 47 | Y, raw2 | B, raw0 | A, raw1 | LLAPI | HAT |
| Atari 7800 | 4 | Left, raw0 | Right, raw1 | Same-player USB | Same-player USB | HAT |

The target core's input word is defined by its unchanged
[native controller implementation](https://github.com/MiSTer-devel/Intv_MiSTer/blob/808bbcb4acf30950b7c33144571be2fc95a3498c/rtl/intv/intv.vhd):

| Native input bits | Function | LLAPI keypad source |
|---|---|---|
| 0–3 | Right, Left, Down, Up | HAT-derived directions for digital controllers |
| 4–6 | Action Up, Bottom Left, Bottom Right | Per-controller actions above |
| 7 | Clear | raw17 / Star / Atari keypad position 10 |
| 8 | Enter | raw19 / Hash / Atari keypad position 12 |
| 9 | 0 | raw18 / Atari keypad position 11 |
| 10–18 | 1–9 | raw8–16 respectively |

Every keypad bit is independent at this input boundary. The native Intellivision
matrix still applies its own combination behaviour. Synthetic reports containing
both keypad and disc data do not establish that the original physical controller
can generate that combination.

SAC Blue, Jaguar Option/Pause, NTT Select/Start/X/L/R, 5200 Start/Pause/Reset and
other unassigned raw bits do not become extra Intellivision actions or core-reset
commands. SAC spinner/rotary functions and NTT extra-key services are not
implemented. Atari 7800 has no keypad; high report bits cannot fabricate one.
SNES ID 27, Famicom NTT ID 71 and Atari 7800 Flashback ID 77 are distinct types
and do not inherit another controller's mapping. Unsupported or invalid reports
select the complete same-player USB word and axes.

## Preserve the native disc path

Intellivision and Atari 5200 use the first two eight-bit LLAPI axis bytes, with
unsigned midpoint 128 converted to the core's signed midpoint zero. All 256
values in each axis survive this conversion. They produce no duplicate digital
D-pad bits. The native
[DIR16 table](https://github.com/MiSTer-devel/Intv_MiSTer/blob/808bbcb4acf30950b7c33144571be2fc95a3498c/rtl/intv/intv_pack.vhd)
and its existing quantization receive the resulting coordinates unchanged;
the bridge does not first reduce the disc to eight digital directions.

HAT values 0–7 produce the eight compass directions for digital controllers;
all other values are neutral. Their analog pair is centred so that a USB stick
cannot introduce an additional direction under an LLAPI-owned D-pad. Atari
keypad has no movement capability and keeps the same player's USB directions
and analog pair.

The raw axis order, centre and orientation remain documentary assumptions until
captured with the actual adapter firmware. The 5200 manufacturer table and its
[DeviceBuddy layout](https://github.com/ulao/DeviceBuddy/blob/ebebde02951e61784d5d69d52e54f45d07fdb6ca/controllers/atari5200.layout)
have a documented axis/function-label disagreement. This integration does not
autocalibrate or silently combine the alternatives. Physical Intellivision disc
positions and neutral, and 5200 centre/extremes, must be checked.

## Port composition and transport

Each complete coherent LLAPI report contains controller type, 24 button bits and
all 72 analog/HAT bits. The two ports have separate snapshots, validity, timeout
and request/acknowledge mailboxes. Type, actions and axes cross clock domains
together. Mapping is applied only after the bundle reaches `clk_sys`.

Each LLAPI port combines with the matching HPS USB player for functions that the
source controller physically lacks. It never borrows the other port. Native
keyboard composition remains in `intv_core`. The native core also applies its
existing player swap after LLAPI/USB composition. HPS players 2 and 3 and their
axes continue directly to the ECS input path.

The resulting native words, axes and active indications are registered together
by `intv_llapi_inputs`. This adds one `clk_sys` input cycle for both LLAPI and
fallback USB in the dedicated variant. The original clocks remain 42.95454 MHz
for NTSC and 48 MHz for PAL according to the existing PLL/reconfiguration code.
No additional clock is generated by the integration.

The unchanged Enhanced 1.2 transport is identified by SHA256
`e25b23648bab350b452ddf95bc0c02bc0d53407a7751d3ca95de125f6c5de88a`.
Automatic mode commands, configuration writes and raw commands are disabled.
Only a completed status report becomes valid. Link faults, lost validity and
timeouts release the LLAPI contribution. Reset or OSD entry begins a fresh
mailbox epoch; stale pre-reset data cannot restore the old controller state.
The input consumer observes release at its next clock edge.

## USER_IO ownership

The dedicated variant uses open-drain latch/data pairs on pins 0/1 and 4/5.
The raw bridge controls pin 2's adapter mode indication and releases pins 3/6.
`sys/sys_top.v` excludes the `SW[1]` HDMI-audio override only under
`INTELLIVISION_LLAPI`, so the platform cannot also drive LLAPI pins 2/4/5. Normal
HDMI audio remains on its original outputs. The ordinary build retains the
original USER_IO/audio-switch code.

## Reproduce the source and input checks

From the repository root, with Icarus Verilog and `vvp` available:

```sh
python3 llapi/tests/run_intv_checks.py --output /tmp/intv-llapi-checks
```

Explicit tool paths can be supplied with `--iverilog` and `--vvp`. The check
compares both changed native wrappers with the exact base after preprocessing
with LLAPI disabled, verifies enabled bridge/consumer/native wiring, and checks
the unchanged menu, driver and native controller/DIR16 files. It simulates the
actual target and registered input module across all type IDs, every raw button,
all HAT bytes, every axis value, all native DIR16 input cells, released buttons,
USB complements and mixed-port validity changes. A separate simulation executes
the actual preprocessed USER_IO assignments with open-drain peers and both
audio-switch positions.

The common transport tests and physical-report tooling are separate checks.
These source/input checks do not elaborate the complete mixed-language core or
replace a Quartus fit and timing analysis. The dedicated project entry point is
`Intv_LLAPI.qpf`; its existing native constraints plus the LLAPI-specific
constraints must be evaluated on the fitted implementation. Physical CDC,
both video clock configurations, hardware controllers and both ports remain
pending until their actual results are recorded.

## Experimental build evidence

The raw mailbox retains all 104 payload bits for the physical CDC audit, even
when this target does not use a particular source field. Quartus 20 can omit
fanout-free registers from its timing netlist despite preserving the physical
registers with `noprune`. A preserved destination-clock parity observer consumes
every captured payload bit, with self-feedback and an update enable. It does
not feed the handshake or any gameplay output. The strict register inventory
also requires this observer; the 210 data-path and four handshake bounds remain
unchanged. This establishes observability for the real fitted check, not an
automatic CDC pass.

The workflow runs native-input, transport and gate regressions before compiling
`Intv_LLAPI` in a pinned Quartus container. A local build uses:

```sh
python3 llapi/build_candidate.py --revision Intv_LLAPI --output /tmp/intv-build-new
```

The output directory must be new or empty, and source files must be committed.
`BUILD.json` records the commit/tree, hashes of all tracked files, tool log,
original reports, actual compiled settings and generated build ID. A new RBF
is retained under `experimental/` even if compilation or a later gate fails;
its accompanying receipt records that failure. An old or empty RBF is never
packaged as a new result.

Nominal candidate acceptance requires successful compilation with a fresh RBF,
a fresh full-core STA report with nonnegative setup, hold, recovery, removal
and minimum-pulse-width results, and the structured 210-path physical CDC gate
bound to this revision and its common RTL hashes. Full-core STA retains the
native project's operating-condition configuration; the CDC reporter separately
checks every available corner. Neither gate accepts Intellivision's runtime
PAL 48 MHz mode as a consequence of a nominal NTSC fit. Runtime-clock coverage
and hardware validation remain pending, `stable_accepted` remains false, and
the workflow does not publish to Update All.

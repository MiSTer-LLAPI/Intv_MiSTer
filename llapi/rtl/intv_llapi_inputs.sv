// SPDX-License-Identifier: GPL-2.0-or-later
// Intellivision consumer of two coherent reports already in clk_sys.
// Compose each physical port with the corresponding HPS player, then register
// the complete native word and axes. The native core performs its existing swap.
// The dedicated variant adds one clk_sys input cycle to LLAPI and USB alike.
module intv_llapi_inputs (
    input wire clk_sys,
    input wire [1:0] report_valid,
    input wire [103:0] report0, report1,
    input wire [31:0] usb_joy0, usb_joy1,
    input wire [15:0] usb_axes0, usb_axes1,
    output reg [31:0] joy0 = 0, joy1 = 0,
    output reg [15:0] axes0 = 0, axes1 = 0,
    output reg [1:0] active = 0
);
    wire [31:0] next_joy0, next_joy1;
    wire [15:0] next_axes0, next_axes1;
    wire [1:0] next_active;
    llapi_keypad_target #(.TARGET(0)) port0 (
        .report_valid(report_valid[0]), .report(report0),
        .usb_joy(usb_joy0), .usb_axes(usb_axes0),
        .joy(next_joy0), .axes(next_axes0), .active(next_active[0])
    );
    llapi_keypad_target #(.TARGET(0)) port1 (
        .report_valid(report_valid[1]), .report(report1),
        .usb_joy(usb_joy1), .usb_axes(usb_axes1),
        .joy(next_joy1), .axes(next_axes1), .active(next_active[1])
    );
    always @(posedge clk_sys) begin
        joy0 <= next_joy0; joy1 <= next_joy1;
        axes0 <= next_axes0; axes1 <= next_axes1;
        active <= next_active;
    end
endmodule

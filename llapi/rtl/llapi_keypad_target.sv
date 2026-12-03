// SPDX-License-Identifier: GPL-2.0-or-later
// TARGET=0: native Intellivision joystick word; TARGET=1: Atari5200 JOY word.
// USB complements are selected per function and before the core's player swap.
module llapi_keypad_target #(parameter integer TARGET = 0) (
    input wire report_valid,
    input wire [103:0] report,
    input wire [31:0] usb_joy,
    input wire [15:0] usb_axes,
    output wire [31:0] joy,
    output wire [15:0] axes,
    output wire active
);
    wire supported, has_keypad, has_motion, has_analog;
    wire [3:0] directions;
    wire [2:0] actions, action_mask, functions, function_mask;
    wire [11:0] keypad;
    wire [15:0] source_axes;
    llapi_keypad_source source (
        .report(report), .supported(supported), .has_keypad(has_keypad),
        .has_motion(has_motion), .has_analog(has_analog), .directions(directions),
        .actions(actions), .actions_present(action_mask),
        .functions(functions), .functions_present(function_mask),
        .keypad(keypad), .axes(source_axes)
    );
    reg [31:0] mapped, owned;
    always @* begin
        mapped = 0; owned = 0;
        mapped[3:0] = directions; owned[3:0] = {4{has_motion}};
        if (TARGET == 0) begin
            mapped[6:4] = actions; owned[6:4] = action_mask;
            mapped[7] = keypad[9]; mapped[8] = keypad[11]; mapped[9] = keypad[10];
            mapped[18:10] = keypad[8:0]; owned[18:7] = {12{has_keypad}};
        end else if (TARGET == 1) begin
            mapped[5:4] = actions[1:0]; owned[5:4] = action_mask[1:0];
            mapped[6] = keypad[9]; mapped[7] = keypad[11];
            mapped[10:8] = functions; owned[10:8] = function_mask;
            mapped[11] = keypad[10]; mapped[20:12] = keypad[8:0];
            owned[7:6] = {2{has_keypad}}; owned[20:11] = {10{has_keypad}};
        end
    end
    assign active = report_valid && supported && (TARGET == 0 || TARGET == 1);
    assign joy = active ? ((usb_joy & ~owned) | (mapped & owned)) : usb_joy;
    assign axes = active && has_motion ? (has_analog ? source_axes : 16'd0) : usb_axes;
endmodule

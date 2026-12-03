// SPDX-License-Identifier: GPL-2.0-or-later
// Source capabilities, before any destination-console button assignments.
// IDs and keypad: manufacturer DeviceBuddy ebebde0 and FW3/4 mapping table.
module llapi_keypad_source (
    input wire [103:0] report,
    output reg supported, has_keypad, has_motion, has_analog,
    output reg [3:0] directions,
    output reg [2:0] actions, actions_present,
    output reg [2:0] functions, functions_present,
    output wire [11:0] keypad,
    output wire [15:0] axes
);
    wire [7:0] kind = report[103:96];
    wire [23:0] buttons = report[95:72];
    wire [7:0] hat = report[71:64];
    // Signed 8-bit target axes: preserve all256 values, midpoint128 -> zero.
    assign axes = report[15:0] ^ 16'h8080;
    // Positions1..9, Star/Clear/key10, Zero/key11, Hash/Enter/key12.
    assign keypad = buttons[19:8];
    always @* begin
        supported = 1; has_keypad = 1; has_motion = 1; has_analog = 0;
        directions = 0; actions = 0; actions_present = 0;
        functions = 0; functions_present = 0;
        case (kind)
            8'd11: begin // Jaguar: A, B, C; Option, Pause.
                actions = {buttons[0],buttons[1],buttons[7]}; actions_present = 3'b111;
                functions[1:0] = {buttons[5],buttons[4]}; functions_present = 3'b011;
            end
            8'd47: begin // SNES NTT: Y, B, A; Select, Start.
                actions = {buttons[1],buttons[0],buttons[2]}; actions_present = 3'b111;
                functions[1:0] = {buttons[5],buttons[4]}; functions_present = 3'b011;
            end
            8'd1: begin // Coleco left/right.
                actions[1:0] = buttons[1:0]; actions_present = 3'b011;
            end
            8'd34: begin // SAC yellow/red/purple, blue as first function.
                actions = buttons[2:0]; actions_present = 3'b111;
                functions[0] = buttons[3]; functions_present = 3'b001;
            end
            8'd6: begin // Atari5200 top/bottom; Start, Pause, keypad Reset.
                actions[1:0] = buttons[1:0]; actions_present = 3'b011;
                functions = {buttons[2],buttons[5],buttons[4]}; functions_present = 3'b111;
                has_analog = 1;
            end
            8'd14: begin // Intellivision top/bottom-left/bottom-right.
                actions = {buttons[2],buttons[0],buttons[1]}; actions_present = 3'b111;
                has_analog = 1;
            end
            8'd43: has_motion = 0; // Atari keypad; USB supplies missing functions.
            8'd4: begin // Atari7800, distinct from Flashback ID77.
                has_keypad = 0; actions[1:0] = buttons[1:0]; actions_present = 3'b011;
            end
            default: begin supported = 0; has_keypad = 0; has_motion = 0; end
        endcase
        // Axis controllers retain full XY; they do not generate duplicate D-pad
        // events, so the Intellivision native DIR16 path keeps its resolution.
        if (supported && has_motion && !has_analog) begin
            case (hat)
                0: directions = 4'b1000;
                1: directions = 4'b1001;
                2: directions = 4'b0001;
                3: directions = 4'b0101;
                4: directions = 4'b0100;
                5: directions = 4'b0110;
                6: directions = 4'b0010;
                7: directions = 4'b1010;
                default: directions = 0;
            endcase
        end
    end
endmodule

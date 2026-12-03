// SPDX-License-Identifier: GPL-2.0-or-later
// A complete manufacturer report: {type[7:0], buttons[23:0], analog[71:0]}.
// Keep axes, HAT, slider and dial; consumers decide which functions they use.
module llapi_report_snapshot #(parameter integer TIMEOUT_CYCLES = 5000000) (
    input wire clk, reset, enable,
    input wire status_valid, status_update, link_fault,
    input wire [7:0] raw_type,
    input wire [31:0] raw_buttons,
    input wire [71:0] raw_analog,
    output reg valid, update,
    output reg [103:0] report
);
    localparam integer AGE_WIDTH = TIMEOUT_CYCLES > 1 ? $clog2(TIMEOUT_CYCLES+1) : 1;
    reg [AGE_WIDTH-1:0] age;
    always @(posedge clk or posedge reset) begin
        if (reset) begin
            valid <= 0; update <= 0; report <= 0; age <= 0;
        end else begin
            update <= 0;
            if (!enable || !status_valid || link_fault || raw_type == 0 || raw_type == 8'hff) begin
                update <= valid; valid <= 0; report <= 0; age <= 0;
            end else if (status_update) begin
                valid <= 1; update <= 1;
                report <= {raw_type, raw_buttons[23:0], raw_analog}; age <= 0;
            end else if (valid) begin
                if (age >= TIMEOUT_CYCLES-1) begin
                    valid <= 0; update <= 1; report <= 0;
                end else age <= age + 1'b1;
            end
        end
    end
`ifndef SYNTHESIS
    initial if (TIMEOUT_CYCLES < 1) $fatal(1, "TIMEOUT_CYCLES must be positive");
`endif
endmodule

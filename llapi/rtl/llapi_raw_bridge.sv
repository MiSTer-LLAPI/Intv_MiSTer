// SPDX-License-Identifier: GPL-2.0-or-later
// Two independent Enhanced1.2 ports; only complete reports cross clock domains.
// Dedicated LLAPI projects must give USER_IO exclusively to this bridge.
module llapi_raw_bridge #(parameter integer TIMEOUT_CYCLES = 5000000) (
    input wire clk_50m, clk_sys, reset_async, osd_active, vblank,
    input wire [6:0] user_in,
    output reg [6:0] user_out,
    output wire [1:0] report_valid,
    output wire [103:0] report0, report1
);
    wire reset_request = reset_async || osd_active;
    (* async_reg = "true" *) reg [1:0] reset50_pipe = 2'b11;
    (* async_reg = "true" *) reg [1:0] reset_sys_pipe = 2'b11;
    wire reset50 = reset50_pipe[1], reset_sys = reset_sys_pipe[1];
    always @(posedge clk_50m or posedge reset_request)
        if (reset_request) reset50_pipe <= 2'b11;
        else reset50_pipe <= {reset50_pipe[0],1'b0};
    always @(posedge clk_sys or posedge reset_request)
        if (reset_request) reset_sys_pipe <= 2'b11;
        else reset_sys_pipe <= {reset_sys_pipe[0],1'b0};
    (* async_reg = "true" *) reg vblank_meta, vblank_sync;
    always @(posedge clk_50m or posedge reset50)
        if (reset50) begin vblank_meta <= 0; vblank_sync <= 0; end
        else begin vblank_meta <= vblank; vblank_sync <= vblank_meta; end
    wire driver_enable = !reset50;
    wire [1:0] latch_out, data_out, raw_valid, raw_update, raw_fault;
    wire [1:0] snapshot_valid, snapshot_update, received_valid;
    wire [7:0] raw_type [0:1];
    wire [31:0] raw_buttons [0:1];
    wire [71:0] raw_analog [0:1];
    wire [103:0] snapshot [0:1], received [0:1];
    genvar p;
    generate for (p=0; p<2; p=p+1) begin : port
        localparam integer LATCH_PIN = p == 0 ? 0 : 4;
        localparam integer DATA_PIN = p == 0 ? 1 : 5;
        LLAPI_Enhanced #(
            .AUTO_MODES(0), .COMMAND_INTERFACE(0), .ALLOW_MODE_WRITES(0),
            .RAW_COMMANDS(0), .IMMEDIATE_REPOLL(1), .EXTENDED_POLL_ACK(p == 0)
        ) protocol (
            .CLK_50M(clk_50m), .REPOLL_OFF(1'b0), .ENABLE(driver_enable),
            .IO_LATCH_IN(user_in[LATCH_PIN]), .IO_LATCH_OUT(latch_out[p]),
            .IO_DATA_IN(user_in[DATA_PIN]), .IO_DATA_OUT(data_out[p]),
            .LLAPI_SYNC(vblank_sync), .LLAPI_EN(), .LLAPI_TYPE(raw_type[p]), .LLAPI_MODES(),
            .LLAPI_BUTTONS(raw_buttons[p]), .LLAPI_ANALOG(raw_analog[p]),
            .CMD_VALID(1'b0), .CMD_OPCODE(8'd0), .CMD_PAYLOAD(16'd0),
            .CMD_RAW(1'b0), .CMD_TX_LENGTH(5'd0), .CMD_RX_LENGTH(4'd0), .CMD_TX_DATA(192'd0),
            .CMD_READY(), .CMD_DONE(), .CMD_ERROR(), .CMD_REPLY(), .CMD_REPLY_LENGTH(),
            .MODES_VALID(), .STATUS_VALID(raw_valid[p]), .STATUS_UPDATE(raw_update[p]),
            .LINK_FAULT(raw_fault[p]), .FAULT_REASON(), .TYPE_CHANGED(),
            .LAST_FAULT_REASON(), .poll_timing_us()
        );
        llapi_report_snapshot #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) snapshot_port (
            .clk(clk_50m), .reset(reset50), .enable(driver_enable),
            .status_valid(raw_valid[p]), .status_update(raw_update[p]), .link_fault(raw_fault[p]),
            .raw_type(raw_type[p]), .raw_buttons(raw_buttons[p]), .raw_analog(raw_analog[p]),
            .valid(snapshot_valid[p]), .update(snapshot_update[p]), .report(snapshot[p])
        );
        llapi_report_cdc transfer (
            .src_clk(clk_50m), .src_reset(reset50), .src_valid(snapshot_valid[p]),
            .src_update(snapshot_update[p]), .src_data(snapshot[p]),
            .dst_clk(clk_sys), .dst_reset(reset_sys), .dst_valid(received_valid[p]),
            .dst_update(), .dst_data(received[p])
        );
    end endgenerate
    assign report_valid = reset_sys ? 2'b00 : received_valid;
    assign report0 = received[0];
    assign report1 = received[1];
    always @* begin
        user_out = 7'h7f;
        if (!reset50) begin
            user_out[0] = latch_out[0]; user_out[1] = data_out[0];
            user_out[2] = 1'b0;
            user_out[4] = latch_out[1]; user_out[5] = data_out[1];
        end
    end
endmodule

// SPDX-License-Identifier: GPL-2.0-or-later
`timescale 1ps/1ps
module tb_raw_cdc #(
    parameter integer DST_HALF_PS = 11640
);
    reg src_clk = 0, dst_clk = 0, reset = 1;
    always #10000 src_clk = ~src_clk;
    always #(DST_HALF_PS) dst_clk = ~dst_clk;
    reg src_valid = 0, src_update = 0;
    reg [103:0] src_data = 0;
    wire dst_valid, dst_update;
    wire [103:0] dst_data;
    llapi_report_cdc dut (
        .src_clk(src_clk), .src_reset(reset), .src_valid(src_valid), .src_update(src_update),
        .src_data(src_data), .dst_clk(dst_clk), .dst_reset(reset),
        .dst_valid(dst_valid), .dst_update(dst_update), .dst_data(dst_data));

    reg [104:0] expected [0:4095];
    integer written = 0, consumed = 0, checks = 0, transferred = 0;
    reg previous_request = 0;
    reg old_free;
    reg [104:0] old_holding;
    reg check_barrier = 0, saw_invalidation = 0;
    function [103:0] pattern(input [15:0] value);
        pattern = {value[7:0], value, ~value, value, ~value, value, ~value};
    endfunction

    // Observe the handshake boundary, not a duplicated model of its scheduling.
    // Every destination delivery must be the exact next source-held bundle.
    always @(posedge src_clk) begin
        old_free = dut.request == dut.ack_sync;
        old_holding = dut.holding;
        #1;
        if (reset) begin
            written = 0;
            previous_request = 0;
        end else begin
            if (!old_free && old_holding !== dut.holding)
                $fatal(1, "source changed a bundle before acknowledgement");
            if (dut.request != previous_request) begin
                expected[written] = dut.holding;
                written = written + 1;
                previous_request = dut.request;
            end
            checks = checks + 1;
        end
    end
    always @(negedge dst_clk) begin
        if (reset) consumed = 0;
        else if (dst_update) begin
            if (consumed >= written || {dst_valid, dst_data} !== expected[consumed])
                $fatal(1, "torn, lost-order, or invented destination bundle at %0d", consumed);
            consumed = consumed + 1;
            transferred = transferred + 1;
            if (dst_valid && dst_data[31:16] !== ~dst_data[15:0])
                $fatal(1, "multi-bit data is not coherent");
            if (!dst_valid && dst_data !== 0) $fatal(1, "invalid sample retained buttons");
            if (check_barrier && !dst_valid) saw_invalidation = 1;
            if (check_barrier && dst_valid && dst_data == pattern(701) && !saw_invalidation)
                $fatal(1, "rapid reconnection erased the invalidation barrier");
        end
    end
    task put(input [15:0] value);
        @(negedge src_clk);
        src_valid = 1; src_update = 1; src_data = pattern(value);
    endtask
    task settle(input [15:0] value);
        integer attempts;
        begin
            attempts = 0;
            while ((!dst_valid || dst_data != pattern(value)) && attempts < 100) begin
                @(negedge dst_clk); attempts = attempts + 1;
            end
            if (!dst_valid || dst_data != pattern(value)) $fatal(1, "latest sample not delivered: %0d", value);
            repeat (10) @(negedge src_clk);
        end
    endtask
    initial begin
        repeat (4) @(negedge src_clk);
        reset = 0;
        put(1);
        @(negedge src_clk); src_update = 0;
        settle(1);
        for (integer n = 2; n <= 600; n = n + 1) put(n);
        @(negedge src_clk); src_update = 0;
        settle(600);
        check_barrier = 1;
        put(700);
        @(negedge src_clk); src_valid = 0; src_update = 1; src_data = 0;
        put(701);
        @(negedge src_clk); src_update = 0;
        settle(701);
        if (!saw_invalidation) $fatal(1, "invalidation never crossed the clock domain");
        check_barrier = 0;

        // Assert reset away from both clock edges while data is in flight.
        put(750);
        @(negedge src_clk); src_update = 0;
        #1234; reset = 1; src_valid = 0; src_data = 0;
        #1;
        if (dst_valid !== 0 || dst_data !== 0) $fatal(1, "async reset failed");
        repeat (4) @(negedge src_clk);
        reset = 0;
        repeat (10) @(negedge dst_clk);
        if (dst_valid || dst_data !== 0) $fatal(1, "reset resurrected an old sample");
        put(800);
        @(negedge src_clk); src_update = 0;
        settle(800);
        if (consumed != written) $fatal(1, "mailbox did not drain");
        $display("RESULT {\"test\":\"snapshot_cdc\",\"destination_half_period_ps\":%0d,\"checks\":%0d,\"transferred\":%0d,\"status\":\"PASS\"}",
            DST_HALF_PS, checks, transferred);
        $finish;
    end
    initial begin #100000000; $fatal(1, "CDC bench timeout"); end
endmodule

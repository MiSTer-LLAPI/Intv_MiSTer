// SPDX-License-Identifier: GPL-2.0-or-later
// Bundled-data request/acknowledge mailbox. The source holding register cannot
// change until the destination has captured it and its ACK has returned.
// Both resets must originate from the same asynchronously asserted reset, with
// independent synchronous release. The data path needs physical CDC/STA review;
// async_reg attributes alone do not establish a bundled-data timing bound.
module llapi_report_cdc #(parameter integer WIDTH = 104) (
    input  wire        src_clk,
    input  wire        src_reset,
    input  wire        src_valid,
    input  wire        src_update,
    input  wire [WIDTH-1:0] src_data,
    input  wire        dst_clk,
    input  wire        dst_reset,
    output reg         dst_valid,
    output reg         dst_update,
    (* preserve, noprune *) output reg  [WIDTH-1:0] dst_data
);
    (* preserve, noprune *) reg [WIDTH:0] holding;
    reg request;
    reg acknowledge;
    (* async_reg = "true" *) reg ack_meta, ack_sync;
    (* async_reg = "true" *) reg request_meta, request_sync;
    reg previous_valid;
    reg invalid_pending;
    reg data_pending;
    reg [WIDTH-1:0] latest_data;
    // TimeQuest omits registers with no fanout even when noprune keeps them
    // physically. Consume the full captured report in a destination-clock
    // observer so every preserved payload bit remains visible to the strict
    // CDC inventory. Feedback keeps the observer itself in the timing graph.
    // This state never feeds the mailbox handshake or any gameplay output.
    (* preserve, noprune *) reg audit_parity;
    wire invalidate_now = previous_valid && !src_valid;
    wire data_now = src_valid && (src_update || !previous_valid);

    always @(posedge src_clk or posedge src_reset) begin
        if (src_reset) begin
            holding <= {(WIDTH+1){1'b0}};
            request <= 1'b0;
            ack_meta <= 1'b0;
            ack_sync <= 1'b0;
            previous_valid <= 1'b0;
            invalid_pending <= 1'b0;
            data_pending <= 1'b0;
            latest_data <= {WIDTH{1'b0}};
        end else begin
            ack_meta <= acknowledge;
            ack_sync <= ack_meta;
            previous_valid <= src_valid;
            if (data_now) begin
                latest_data <= src_data;
                data_pending <= 1'b1;
            end
            if (!src_valid) data_pending <= 1'b0;
            if (invalidate_now) invalid_pending <= 1'b1;

            if (request == ack_sync) begin
                // Preserve the invalidation barrier through rapid reconnection.
                // New valid data waits until the invalid sample is acknowledged.
                if (invalid_pending || invalidate_now) begin
                    holding <= {(WIDTH+1){1'b0}};
                    request <= ~request;
                    invalid_pending <= 1'b0;
                end else if (src_valid && (data_pending || data_now)) begin
                    holding <= {1'b1, data_now ? src_data : latest_data};
                    request <= ~request;
                    data_pending <= 1'b0;
                end
            end
        end
    end

    always @(posedge dst_clk or posedge dst_reset) begin
        if (dst_reset) audit_parity <= 1'b0;
        else if (dst_update) audit_parity <= audit_parity ^ (^dst_data);
    end

    always @(posedge dst_clk or posedge dst_reset) begin
        if (dst_reset) begin
            request_meta <= 1'b0;
            request_sync <= 1'b0;
            acknowledge <= 1'b0;
            dst_valid <= 1'b0;
            dst_update <= 1'b0;
            dst_data <= {WIDTH{1'b0}};
        end else begin
            request_meta <= request;
            request_sync <= request_meta;
            dst_update <= 1'b0;
            if (request_sync != acknowledge) begin
                dst_valid <= holding[WIDTH];
                dst_data <= holding[WIDTH-1:0];
                dst_update <= 1'b1;
                acknowledge <= request_sync;
            end
        end
    end
endmodule

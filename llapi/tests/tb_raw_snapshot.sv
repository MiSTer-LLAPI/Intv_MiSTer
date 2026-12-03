// SPDX-License-Identifier: GPL-2.0-or-later
`timescale 1ns/1ps
module tb_raw_snapshot;
reg clk=0, reset=1, enable=1, status_valid=0, status_update=0, link_fault=0;
always #10 clk=~clk;
reg [7:0] kind=11;
reg [31:0] buttons=32'hab123456;
reg [71:0] analog=72'hff123456789abcdef0;
wire valid, update;
wire [103:0] report;
integer checks=0;
llapi_report_snapshot #(.TIMEOUT_CYCLES(8)) dut (
 .clk(clk),.reset(reset),.enable(enable),.status_valid(status_valid),
 .status_update(status_update),.link_fault(link_fault),.raw_type(kind),
 .raw_buttons(buttons),.raw_analog(analog),.valid(valid),.update(update),.report(report));
task tick; @(posedge clk); #1; checks=checks+1; endtask
task publish;
 @(negedge clk);status_valid=1;status_update=1;tick;
 if(!valid || !update || report!=={kind,buttons[23:0],analog})$fatal(1,"incomplete report published");
 @(negedge clk);status_update=0;
endtask
initial begin
 tick;reset=0;tick;if(valid || report!==0)$fatal(1,"initial input");
 publish;
 // New fields without a completed-report pulse must not tear the old sample.
 kind=14;buttons=32'hfedcba98;analog=72'h07123456789abcdef0;tick;
 if(report!=={8'd11,24'h123456,72'hff123456789abcdef0} || update)$fatal(1,"torn partial report");
 publish;
 repeat(7)begin tick;if(!valid)$fatal(1,"timeout too early");end
 tick;if(valid || !update || report!==0)$fatal(1,"held input did not expire");
 publish;
 @(negedge clk);link_fault=1;status_update=1;tick;
 if(valid || report!==0)$fatal(1,"fault lost to completion");
 @(negedge clk);link_fault=0;status_update=0;
 publish;@(negedge clk);enable=0;tick;if(valid || report!==0)$fatal(1,"disable retained input");
 @(negedge clk);enable=1;status_update=0;tick;if(valid)$fatal(1,"enable revived old report");
 publish;@(negedge clk);kind=0;status_update=1;tick;if(valid)$fatal(1,"type0 accepted");
 @(negedge clk);kind=8'hff;tick;if(valid)$fatal(1,"type255 accepted");
 @(negedge clk);kind=4;publish;
 #3;reset=1;#1;if(valid || report!==0)$fatal(1,"async reset retained input");
 $display("RESULT {\"test\":\"raw_snapshot\",\"checks\":%0d,\"status\":\"PASS\"}",checks);$finish;
end
initial begin #100000;$fatal(1,"snapshot bench timeout");end
endmodule

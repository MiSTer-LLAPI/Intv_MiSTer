// SPDX-License-Identifier: GPL-2.0-or-later
// Actual Enhanced1.2 serial engines + coherent104-bit two-port transfer.
// Documentary fixtures only; not captures from physical adapters.
`timescale 1ps/1ps
module tb_raw_serial #(parameter integer DST_HALF_PS=11640);
reg clk_50m=0,clk_sys=0,reset=1,osd=0;
always #10000 clk_50m=~clk_50m;
always #(DST_HALF_PS) clk_sys=~clk_sys;
reg [6:0] remote_out=7'h7f;
wire [6:0] user_out;
wire [6:0] user_in=remote_out & user_out;
wire [1:0] valid;
wire [103:0] report0,report1;
llapi_raw_bridge dut(.clk_50m(clk_50m),.clk_sys(clk_sys),.reset_async(reset),
 .osd_active(osd),.vblank(1'b0),.user_in(user_in),.user_out(user_out),
 .report_valid(valid),.report0(report0),.report1(report1));
integer checks=0,reports=0,atomic_checks=0;
reg [103:0] previous[0:1],expected[0:1];
reg pending[0:1],publishable[0:1];
reg monitor=0;
reg [103:0] observed;
always @(negedge clk_sys) if(monitor && !reset && !osd) begin
 for(integer p=0;p<2;p=p+1) if(valid[p]) begin
  observed=p==0?report0:report1;
  if(observed!==previous[p] && !(pending[p] && publishable[p] && observed===expected[p]))
   $fatal(1,"mixed/invented rawreport port%0d got%h old%h new%h",p,observed,previous[p],expected[p]);
  atomic_checks=atomic_checks+1;
 end
end
    task automatic ticks(input integer n);
        repeat (n) @(negedge clk_50m);
    endtask
    task automatic expect_opcode(input integer port_id, input [7:0] wanted);
        reg [7:0] decoded;
        integer latch_pin, data_pin;
        begin
            latch_pin = port_id == 0 ? 0 : 4;
            data_pin = port_id == 0 ? 1 : 5;
            @(negedge user_out[latch_pin]);
            ticks(251);
            for (integer i = 0; i < 8; i = i + 1) begin
                decoded[i] = ~user_out[data_pin];
                if (i < 7) ticks(224);
            end
            if (decoded !== wanted)
                $fatal(1, "port %0d expected opcode %h, got %h", port_id, wanted, decoded);
            @(posedge user_out[latch_pin]);
            checks = checks + 1;
        end
    endtask
    task automatic remote_reply(input integer port_id, input [103:0] payload);
        integer latch_pin, data_pin;
        begin
            latch_pin = port_id == 0 ? 0 : 4;
            data_pin = port_id == 0 ? 1 : 5;
            ticks(600);
            remote_out[latch_pin] = 0;
            remote_out[data_pin] = 1;
            ticks(100);
            for (integer n = 0; n < 13; n = n + 1) begin
                for (integer i = 0; i < 8; i = i + 1) begin
                    remote_out[data_pin] = 1; ticks(109);
                    remote_out[data_pin] = ~payload[n*8+i]; ticks(115);
                end
                remote_out[data_pin] = 1; ticks(49);
                remote_out[data_pin] = 0; ticks(50);
            end
            remote_out[latch_pin] = 1;
            remote_out[data_pin] = 1;
        end
    endtask
task automatic send_report(input integer p,input [7:0] id,input [23:0] buttons,input [71:0] analog);
 reg [103:0] serial;
 integer lp,dp;
 begin
  lp=p==0?0:4;dp=p==0?1:5;
  serial={analog,buttons,id};
  expected[p]={id,buttons,analog};pending[p]=1;publishable[p]=0;
  expect_opcode(p,8'h00);ticks(152);
  remote_out[lp]=0;remote_out[dp]=0;ticks(200);
  remote_out[lp]=1;remote_out[dp]=1;
  expect_opcode(p,8'h01);remote_reply(p,serial);
  if(id==0 || id==8'hff) ticks(2000);
  else @(posedge dut.raw_update[p]);
  publishable[p]=1;
  repeat(30) @(negedge clk_sys);
  if(id==0 || id==8'hff) begin
   if(valid[p]) $fatal(1,"invalid report not released");
   previous[p]=0;
  end else begin
   if(!valid[p] || (p==0?report0:report1)!==expected[p])
    $fatal(1,"complete104bit report differs port%0d",p);
   previous[p]=expected[p];
  end
  pending[p]=0;publishable[p]=0;reports=reports+1;
 end
endtask
initial begin
 for(integer p=0;p<2;p=p+1)begin previous[p]=0;expected[p]=0;pending[p]=0;publishable[p]=0;end
 ticks(10);
 if(user_out!==7'h7f || valid!==0)$fatal(1,"reset did not release pins/reports");
 reset=0;monitor=1;
 fork
 begin
  send_report(0,11,24'ha12345,72'hff123456789abc807f);
  send_report(0,14,24'h563a01,72'hfefedcba98765412ef);
  send_report(0,6,24'h019ade,72'h0755aa33cc00ff00ff);
  send_report(0,4,24'hffff03,72'h02ffeeddccbbaa1122);
  send_report(0,43,24'h080000,72'hff0102030405060780);
  send_report(0,0,24'hffffff,72'hffffffffffffffffff);
  send_report(0,47,24'h123456,72'h0089abcdef127f8080);
 end
 begin
  send_report(1,1,24'h092311,72'h031032547698ba1020);
  send_report(1,34,24'h085b23,72'h0fcdefabcdefabfefe);
  send_report(1,43,24'h0fffff,72'hff1122334455667788);
  send_report(1,11,24'h010201,72'h02123456789abcdef0);
  send_report(1,6,24'h000001,72'h000001020304058080);
  send_report(1,0,24'hffffff,72'hffffffffffffffffff);
  send_report(1,14,24'h050407,72'hff0123456789ab00ff);
 end
 join
 osd=1;ticks(5);
 if(valid!==0 || user_out!==7'h7f)$fatal(1,"OSD did not release bothports");
 remote_out=7'h7f;for(integer p=0;p<2;p=p+1)previous[p]=0;
 osd=0;ticks(5);
 if(valid!==0)$fatal(1,"OSD resurrected oldreport");
 fork send_report(0,4,0,72'hff0000000000008080); send_report(1,43,0,72'hff0000000000008080); join
 reset=1;ticks(4);
 if(valid!==0 || user_out!==7'h7f)$fatal(1,"reset retained input");
 $display("RESULT {\"test\":\"raw_serial\",\"destination_half_period_ps\":%0d,\"reports\":%0d,\"checks\":%0d,\"atomic_checks\":%0d,\"status\":\"PASS\"}",DST_HALF_PS,reports,checks,atomic_checks);
 $finish;
end
initial begin #50000000000;$fatal(1,"serialbench timeout");end
endmodule

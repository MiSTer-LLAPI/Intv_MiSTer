// SPDX-License-Identifier: GPL-2.0-or-later
// Documentary source reports and native Intellivision control names. This tests
// actual target RTL and its consumer registers, not physical controller reports.
`timescale 1ns/1ps
module tb_intv_inputs;
    reg clk_sys = 0;
    always #10 clk_sys = ~clk_sys;
    reg [1:0] valid = 0;
    reg [103:0] report0 = 0, report1 = 0;
    reg [31:0] usb0 = 32'ha5f81234, usb1 = 32'h5af85678;
    reg [15:0] usb_axes0 = 16'h7142, usb_axes1 = 16'h9e31;
    wire [31:0] joy0, joy1;
    wire [15:0] axes0, axes1;
    wire [1:0] active;
    integer checks = 0;

    intv_llapi_inputs dut (
        .clk_sys(clk_sys), .report_valid(valid), .report0(report0), .report1(report1),
        .usb_joy0(usb0), .usb_joy1(usb1), .usb_axes0(usb_axes0), .usb_axes1(usb_axes1),
        .joy0(joy0), .joy1(joy1), .axes0(axes0), .axes1(axes1), .active(active)
    );

    localparam integer UP_ACTION=4, LEFT_ACTION=5, RIGHT_ACTION=6,
        CLEAR=7, ENTER=8, ZERO=9, ONE=10;

    function integer supported(input integer id);
        case (id)
            1,4,6,11,14,34,43,47: supported=1;
            default: supported=0;
        endcase
    endfunction
    function integer axis_controller(input integer id);
        axis_controller = id==6 || id==14;
    endfunction
    function integer owns(input integer id, input integer control);
        begin
            owns=0;
            if (control<4) owns=id!=43;
            else if (control<7) begin
                if (id==11 || id==14 || id==34 || id==47) owns=1;
                else if (id==1 || id==4 || id==6) owns=control!=RIGHT_ACTION;
            end else if (control<=18) owns=id!=4;
        end
    endfunction
    // Enumerate labelled source buttons and the native destination slots.
    function integer action_for_raw(input integer id, input integer bit_number);
        begin
            action_for_raw=-1;
            if (id!=4 && bit_number>=8 && bit_number<=16)
                action_for_raw=ONE+bit_number-8;
            else if (id!=4 && bit_number==17) action_for_raw=CLEAR;
            else if (id!=4 && bit_number==18) action_for_raw=ZERO;
            else if (id!=4 && bit_number==19) action_for_raw=ENTER;
            else case(id)
                11: case(bit_number)
                    7: action_for_raw=UP_ACTION;
                    1: action_for_raw=LEFT_ACTION;
                    0: action_for_raw=RIGHT_ACTION;
                endcase
                47: case(bit_number)
                    2: action_for_raw=UP_ACTION;
                    0: action_for_raw=LEFT_ACTION;
                    1: action_for_raw=RIGHT_ACTION;
                endcase
                14: case(bit_number)
                    1: action_for_raw=UP_ACTION;
                    0: action_for_raw=LEFT_ACTION;
                    2: action_for_raw=RIGHT_ACTION;
                endcase
                34: case(bit_number)
                    0: action_for_raw=UP_ACTION;
                    1: action_for_raw=LEFT_ACTION;
                    2: action_for_raw=RIGHT_ACTION;
                endcase
                1,4,6: case(bit_number)
                    0: action_for_raw=UP_ACTION;
                    1: action_for_raw=LEFT_ACTION;
                endcase
            endcase
        end
    endfunction
    function [3:0] hat_directions(input integer hat);
        begin
            hat_directions=0;
            if (hat==1 || hat==2 || hat==3) hat_directions[0]=1;
            if (hat==5 || hat==6 || hat==7) hat_directions[1]=1;
            if (hat==3 || hat==4 || hat==5) hat_directions[2]=1;
            if (hat==0 || hat==1 || hat==7) hat_directions[3]=1;
        end
    endfunction
    function [103:0] packet(input integer id, input [23:0] buttons,
                           input integer hat, input integer x, input integer y);
        reg [103:0] p;
        begin
            p=104'hffffffffffffffffffffffffff;
            p[103:96]=id; p[95:72]=buttons; p[71:64]=hat;
            p[7:0]=x; p[15:8]=y;
            packet=p;
        end
    endfunction
    function [31:0] expected_joy(input bit is_valid, input [103:0] p,
                                input [31:0] usb);
        reg [31:0] answer;
        integer id, destination;
        begin
            answer=usb; id=p[103:96];
            if (is_valid && supported(id)) begin
                for(integer c=0;c<32;c=c+1)
                    if(owns(id,c)) answer[c]=0;
                if(id!=43 && !axis_controller(id)) answer[3:0]=hat_directions(p[71:64]);
                for(integer b=0;b<24;b=b+1) begin
                    destination=action_for_raw(id,b);
                    if(destination>=0) answer[destination]=p[72+b];
                end
            end
            expected_joy=answer;
        end
    endfunction
    function [15:0] expected_axes(input bit is_valid, input [103:0] p,
                                  input [15:0] usb);
        reg [7:0] signed_x,signed_y;
        begin
            expected_axes=usb;
            if(is_valid && supported(p[103:96]) && p[103:96]!=43) begin
                expected_axes=0;
                if(axis_controller(p[103:96])) begin
                    // Arithmetic oracle, independent of RTL's sign-bit XOR.
                    signed_x=int'(p[7:0])-128; signed_y=int'(p[15:8])-128;
                    expected_axes={signed_y,signed_x};
                end
            end
        end
    endfunction
    task verify;
        reg [31:0] expected0,expected1,previous0,previous1;
        reg [15:0] expected_a0,expected_a1,previous_a0,previous_a1;
        reg [1:0] wanted_active,previous_active;
        begin
            expected0=expected_joy(valid[0],report0,usb0);
            expected1=expected_joy(valid[1],report1,usb1);
            expected_a0=expected_axes(valid[0],report0,usb_axes0);
            expected_a1=expected_axes(valid[1],report1,usb_axes1);
            wanted_active[0]=valid[0] && supported(report0[103:96]);
            wanted_active[1]=valid[1] && supported(report1[103:96]);
            previous0=joy0;previous1=joy1;
            previous_a0=axes0;previous_a1=axes1;previous_active=active;
            #1;
            if(joy0!==previous0 || joy1!==previous1 || axes0!==previous_a0 ||
               axes1!==previous_a1 || active!==previous_active)
                $fatal(1,"consumer outputs changed outside clk_sys");
            @(posedge clk_sys); #1;
            if(joy0!==expected0 || joy1!==expected1 || axes0!==expected_a0 ||
               axes1!==expected_a1 || active!==wanted_active)
                $fatal(1,"Intv types=%0d/%0d valid=%b joy=%h/%h expected=%h/%h axes=%h/%h expected=%h/%h active=%b/%b",
                    report0[103:96],report1[103:96],valid,joy0,joy1,expected0,expected1,
                    axes0,axes1,expected_a0,expected_a1,active,wanted_active);
            checks=checks+1;
            @(negedge clk_sys);
        end
    endtask

    initial begin
        @(negedge clk_sys); verify();
        valid=3;
        // Every type, including protocol/error codes and distinct SNES/NTT/FB IDs.
        for(integer id=0;id<256;id=id+1) begin
            report0=packet(id,24'hffffff,1,0,255);
            report1=packet(255-id,24'hffffff,7,255,0);
            verify();
        end
        for(integer id=0;id<256;id=id+1) if(supported(id)) begin
            for(integer polarity=0;polarity<2;polarity=polarity+1) begin
                usb0=polarity?32'hffffffff:0; usb1=polarity?0:32'hffffffff;
                for(integer b=0;b<24;b=b+1) begin
                    report0=packet(id,24'd1<<b,8,128,128);
                    report1=packet(id,24'd1<<(23-b),8,128,128); verify();
                    report0=packet(id,0,8,128,128);report1=packet(id,0,8,128,128);verify();
                end
            end
            for(integer hat=0;hat<256;hat=hat+1) begin
                report0=packet(id,0,hat,128,128);
                report1=packet(id,0,255-hat,128,128);verify();
            end
            // All unsigned values in each axis, while the other axis is centred.
            // Digital controllers ignore these; keypad-only keeps USB axes live.
            for(integer axis=0;axis<256;axis=axis+1) begin
                usb_axes0={8'd128,8'(axis)}; usb_axes1={8'(axis),8'd128};
                report0=packet(id,0,3,axis,128);
                report1=packet(id,0,5,128,axis);verify();
            end
            valid=0; verify(); valid=3; verify();
        end
        // Both ports use every supported pair, ensuring USB is never borrowed.
        usb0=32'hc9a1a155;usb1=32'h361e5eaa;usb_axes0=16'h12de;usb_axes1=16'he971;
        for(integer a=0;a<256;a=a+1) if(supported(a))
            for(integer b=0;b<256;b=b+1) if(supported(b)) begin
                report0=packet(a,24'h055182,1,31,223);
                report1=packet(b,24'h0aa241,5,191,63);verify();
                valid=2;verify();valid=1;verify();valid=3;verify();
            end
        // Every native DIR16 input cell retains its original signed coordinate
        // nibble. No four-direction reduction is introduced before that table.
        for(integer x=0;x<16;x=x+1)
            for(integer y=0;y<16;y=y+1) begin
                report0=packet(14,0,0,x*16+8,y*16+8);
                report1=packet(6,0,7,x*16+8,y*16+8);verify();
                if(((axes0[7:4]+4'd8)&4'hf)!==4'(x) ||
                   ((axes0[15:12]+4'd8)&4'hf)!==4'(y))
                    $fatal(1,"native DIR16 cell changed %0d,%0d",x,y);
            end
        $display("RESULT {\"test\":\"intv_registered_inputs\",\"checks\":%0d,\"status\":\"PASS\"}",checks);
        $finish;
    end
    initial begin #2000000; $fatal(1,"Intv input test timeout"); end
endmodule

module tb_acc_conv1_writeback;
    import accelerator_pkg::*; import acc_pkg::*;
    logic clk=0, rst_n=0, valid=0, ready=0, fvalid, fready=0, done, error;
    conv_index_t index; sum_t sums [LANES]; acc_t bias; logic [5:0] shift;
    mem_sel_e sel; logic [ACT_A_ADDR_W-1:0] addr; act_t data;
    int cycles = 0;
    always #5 clk=~clk;
    always @(posedge clk) cycles++;
    acc_conv1_writeback dut (.clk_i(clk),.rst_ni(rst_n),.result_valid_i(valid),.result_ready_o(ready),.index_i(index),.sums_i(sums),.bias_i(bias),.shift_i(shift),.feature_valid_o(fvalid),.feature_ready_i(fready),.feature_sel_o(sel),.feature_addr_o(addr),.feature_data_o(data),.done_o(done),.error_o(error));
    task automatic tick; @(posedge clk); #1; endtask
    initial begin
        index='0; index.oc=1; index.py=2; index.px=3; bias=0; shift=0;
        sums[0]=1; sums[1]=2; sums[2]=3; sums[3]=4;
        repeat(2) tick(); rst_n=1; tick(); valid=1; tick(); valid=0;
        repeat(2) begin tick(); if(!fvalid) $fatal(1,"writeback dropped valid"); end
        fready=1;
        for(int n=0;n<4;n++) begin
            @(negedge clk); if(sel!=MEM_ACT_A || data!=8'(n+1) || addr!=11'(678+(n/2)*24+n%2)) $fatal(1,"raw write");
            tick();
        end
        @(negedge clk); if(sel!=MEM_ACT_B || addr!=11'd171 || data!=4 || !done) $fatal(1,"pool write");
        $display("tb_acc_conv1_writeback: PASS fixture cycles=%0d", cycles); $finish;
    end
endmodule

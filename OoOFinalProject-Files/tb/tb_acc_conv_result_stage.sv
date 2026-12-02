module tb_acc_conv_result_stage;
    import accelerator_pkg::*;
    import acc_pkg::*;
    logic clk = 0, rst_n = 0, valid, ready, layer2, flush, result_ready, feature_valid, feature_ready = 1;
    conv_index_t index;
    sum_t sums [LANES];
    logic [PARAM_ADDR_W-1:0] param_addr;
    logic [31:0] param_data = 0;
    mem_sel_e sel;
    logic [ACT_A_ADDR_W-1:0] addr;
    act_t data;
    logic result_done, flush_done, error;
    int writes = 0, raw_writes = 0, pool_writes = 0;
    always #5 clk = ~clk;
    acc_conv_result_stage dut (.*,
        .clk_i(clk), .rst_ni(rst_n), .result_valid_i(valid), .result_ready_o(result_ready),
        .layer2_i(layer2), .index_i(index), .sums_i(sums), .param_addr_o(param_addr), .param_data_i(param_data),
        .feature_valid_o(feature_valid), .feature_ready_i(feature_ready), .feature_sel_o(sel), .feature_addr_o(addr),
        .feature_data_o(data), .result_done_o(result_done), .pool2_flush_i(flush), .pool2_flush_done_o(flush_done), .error_o(error));
    always @(posedge clk) if (feature_valid && feature_ready) begin
        writes++;
        if (sel == MEM_ACT_A) raw_writes++; else pool_writes++;
    end
    task automatic tick; @(posedge clk); #1; endtask
    initial begin
        valid = 0; layer2 = 0; flush = 0; index = '0;
        foreach (sums[lane]) sums[lane] = 0;
        repeat (2) tick(); rst_n = 1; tick();
        valid = 1; tick(); valid = 0;
        repeat (10) tick();
        if (writes == 0 || error) $fatal(1, "conv1 result was not written");
        writes = 0; raw_writes = 0; pool_writes = 0; layer2 = 1;
        valid = 1; tick(); valid = 0;
        repeat (10) tick();
        if (raw_writes == 0 || pool_writes != 0) $fatal(1, "conv2 early pool write");
        flush = 1; tick(); flush = 0;
        repeat (50) tick();
        if (pool_writes != P2_ELEMS) $fatal(1, "pool2 flush count");
        $display("tb_acc_conv_result_stage: PASS raw, pooled, and deferred writes");
        $finish;
    end
endmodule

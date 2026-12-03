module tb_acc_conv2_writeback;
    import accelerator_pkg::*;
    import acc_pkg::*;

    logic clk = 0, rst_n = 0, valid = 0, ready, flush = 0, flush_done;
    logic fvalid, fready = 0, done, error;
    conv_index_t index;
    sum_t sums [LANES];
    acc_t bias;
    logic [5:0] shift;
    mem_sel_e sel;
    logic [ACT_A_ADDR_W-1:0] addr;
    act_t data;
    act_t expected_pool [P2_ELEMS];

    always #5 clk = ~clk;
    acc_conv2_writeback dut (
        .clk_i(clk), .rst_ni(rst_n), .result_valid_i(valid), .result_ready_o(ready),
        .index_i(index), .sums_i(sums), .bias_i(bias), .shift_i(shift),
        .flush_i(flush), .flush_done_o(flush_done),
        .feature_valid_o(fvalid), .feature_ready_i(fready), .feature_sel_o(sel),
        .feature_addr_o(addr), .feature_data_o(data), .done_o(done), .error_o(error)
    );

    task automatic tick;
        @(posedge clk); #1;
    endtask

    task automatic submit(
        input logic [OC_W-1:0] oc,
        input logic [PY_W-1:0] py,
        input logic [PX_W-1:0] px,
        input sum_t base
    );
        do tick(); while (!ready);
        @(negedge clk);
        index = '0; index.oc = oc; index.py = py; index.px = px;
        foreach (sums[lane]) sums[lane] = base + sum_t'(lane);
        valid = 1;
        tick();
        valid = 0;
        do tick(); while (!ready);
    endtask

    initial begin
        bias = 0; shift = 0; index = '0;
        repeat (2) tick(); rst_n = 1; tick();

        // A flush before all Pool2 values exist must not write Pool1 storage.
        @(negedge clk); flush = 1; tick(); flush = 0;
        if (!error || fvalid) $fatal(1, "premature flush was accepted");

        // Stall the first reduction before proving its four serialized writes.
        @(negedge clk);
        index.oc = 1; index.py = 2; index.px = 3;
        sums[0] = 1; sums[1] = 2; sums[2] = 3; sums[3] = 4;
        valid = 1; tick(); valid = 0;
        repeat (2) begin tick(); if (!fvalid || sel != MEM_ACT_A) $fatal(1, "raw valid changed while stalled"); end
        fready = 1;
        for (int lane = 0; lane < LANES; lane++) begin
            @(negedge clk);
            if (sel != MEM_ACT_A || addr != 11'(102 + (lane/2)*8 + lane%2) || data != 8'(lane+1))
                $fatal(1, "wrong Conv2 raw write");
            tick();
        end
        expected_pool[1*P2_H*P2_W + 2*P2_W + 3] = 4;

        // Fill every other Pool2 entry.  No Pool2 write may touch MEM_ACT_B yet.
        for (int oc = 0; oc < C2_OC; oc++) begin
            for (int py = 0; py < P2_H; py++) begin
                for (int px = 0; px < P2_W; px++) begin
                    int pool_addr;
                    pool_addr = oc*P2_H*P2_W + py*P2_W + px;
                    if (pool_addr != 1*P2_H*P2_W + 2*P2_W + 3) begin
                        expected_pool[pool_addr] = 8'(pool_addr + 3);
                        submit(OC_W'(oc), PY_W'(py), PX_W'(px), sum_t'(pool_addr));
                    end
                end
            end
        end
        if (fvalid || !ready) $fatal(1, "writeback did not return idle");

        @(negedge clk); flush = 1; tick(); flush = 0;
        for (int pool_addr = 0; pool_addr < P2_ELEMS; pool_addr++) begin
            @(negedge clk);
            if (!fvalid || sel != MEM_ACT_B || addr != ACT_A_ADDR_W'(pool_addr) || data != expected_pool[pool_addr])
                $fatal(1, "wrong Pool2 flush at %0d", pool_addr);
            if ((pool_addr == P2_ELEMS-1) != flush_done) $fatal(1, "wrong flush completion");
            tick();
        end
        if (!ready) $fatal(1, "writeback did not return idle after flush");

        // A successful flush clears the count; a second premature flush is rejected.
        @(negedge clk); flush = 1; tick(); flush = 0;
        if (!error || fvalid) $fatal(1, "flush count did not reset");
        $display("tb_acc_conv2_writeback: PASS");
        $finish;
    end
endmodule

module tb_acc_conv2_pipeline;
    `include "phase2_fixture.svh"

    logic result_pending;
    conv_index_t result_index;
    logic wb_ready, wb_valid, wb_done, wb_error, flush, flush_done;
    mem_sel_e wb_sel;
    logic [ACT_A_ADDR_W-1:0] wb_addr;
    act_t wb_data;
    act_t raw_lanes [LANES];
    act_t expected_pool [P2_ELEMS];
    int raw_count, pool_count, raw_lane;
    bit schedule_finished;

    assign result_done = wb_done;
    acc_conv2_writeback writeback (
        .clk_i(clk), .rst_ni(rst_n), .result_valid_i(result_pending), .result_ready_o(wb_ready),
        .index_i(result_index), .sums_i(sums), .bias_i('0), .shift_i('0),
        .flush_i(flush), .flush_done_o(flush_done),
        .feature_valid_o(wb_valid), .feature_ready_i(feature_client_ready),
        .feature_sel_o(wb_sel), .feature_addr_o(wb_addr), .feature_data_o(wb_data),
        .done_o(wb_done), .error_o(wb_error)
    );
    assign feature_client_valid = wb_valid;
    assign feature_client_sel = wb_sel;
    assign feature_client_addr = wb_addr;
    assign feature_client_data = wb_data;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            result_pending <= 0;
            result_index <= '0;
        end else if (out_valid && out_ready && out_last) begin
            result_pending <= 1;
            result_index <= out_index;
        end else if (result_pending && wb_ready) result_pending <= 0;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            raw_count = 0;
            pool_count = 0;
            raw_lane = 0;
            schedule_finished = 0;
        end else begin
            if (schedule_done) schedule_finished = 1;
            if (wb_valid && feature_client_ready) begin
                if (wb_sel == MEM_ACT_A) begin
                    if (schedule_finished) $fatal(1, "raw write after schedule completion");
                    raw_lanes[raw_lane] = wb_data;
                    raw_lane++;
                    raw_count++;
                    if (raw_lane == LANES) begin
                        int pool_addr;
                        pool_addr = int'(result_index.oc)*P2_H*P2_W
                                  + int'(result_index.py)*P2_W + int'(result_index.px);
                        expected_pool[pool_addr] = raw_lanes[0];
                        foreach (raw_lanes[lane]) if (raw_lanes[lane] > expected_pool[pool_addr]) expected_pool[pool_addr] = raw_lanes[lane];
                        raw_lane = 0;
                    end
                end else if (wb_sel == MEM_ACT_B) begin
                    if (!schedule_finished) $fatal(1, "Pool1 overwritten before Conv2 completed");
                    if (wb_addr != ACT_A_ADDR_W'(pool_count) || wb_data != expected_pool[pool_count])
                        $fatal(1, "wrong flushed Pool2 entry %0d", pool_count);
                    pool_count++;
                end else $fatal(1, "unexpected feature target");
            end
        end
    end

    initial begin
        flush = 0;
        reset_local();
        load_caches();
        fill_features();
        @(negedge clk);
        feature_client_enable = 1;
        layer2 = 1;
        schedule = 1;
        start = 1;
        while (!schedule_done) @(negedge clk);
        if (raw_count != A2_ELEMS || raw_lane != 0 || wb_error)
            $fatal(1, "Conv2 pipeline raw writes=%0d lane=%0d error=%b", raw_count, raw_lane, wb_error);
        @(negedge clk);
        start = 0;
        schedule = 0;
        flush = 1;
        @(negedge clk);
        flush = 0;
        while (!flush_done) @(negedge clk);
        @(negedge clk);
        if (pool_count != P2_ELEMS || wb_error)
            $fatal(1, "Conv2 pipeline Pool2 writes=%0d error=%b", pool_count, wb_error);
        $display("tb_acc_conv2_pipeline: PASS raw Conv2, preserved Pool1, flushed Pool2; fixture cycles=%0d", cycles);
        $finish;
    end
endmodule

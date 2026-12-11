// Derived from tb_acc_top.sv at RTL revision 00fadd2. Measure controller-state
// durations for one job, then run the same job again without a reset. Check all
// 12 local result writes occur in order and agree across the two runs.
// The cycle boundaries are controller states, not independent block latencies.
module tb_acc_report_timing;
    import accelerator_pkg::*;
    logic clk = 0, rst_n = 0;
    csr_accelerator_if csr ();
    acc_load_if bus ();
    logic pending = 0;
    logic [31:0] pending_data;
    int cycles = 0;
    int job_start_cycles;
    int job_number = 0;
    int result_writes = 0;
    logic [31:0] first_results [0:RES_MAGIC];
    int unsigned state_cycles [8] = '{default: 0};
    always @(posedge clk) begin
        if (rst_n && csr.activate && !csr.done && job_number == 0) begin
            // Fail if the controller's enum order changes so the printed labels
            // cannot silently describe the wrong state after a future edit.
            case (dut.controller.state_q)
                0: if (dut.busy) $fatal(1, "unexpected IDLE state mapping");
                1: if (!dut.load_valid) $fatal(1, "unexpected LOAD state mapping");
                2: if (!dut.conv_start || dut.conv_layer2) $fatal(1, "unexpected CONV1 state mapping");
                3: if (!dut.pool_start || dut.pool_layer2) $fatal(1, "unexpected POOL1 state mapping");
                4: if (!dut.conv_start || !dut.conv_layer2) $fatal(1, "unexpected CONV2 state mapping");
                5: if (!dut.pool_start || !dut.pool_layer2) $fatal(1, "unexpected POOL2 state mapping");
                6: if (!dut.fc_start) $fatal(1, "unexpected FC state mapping");
                default: $fatal(1, "unexpected active controller state");
            endcase
            state_cycles[int'(dut.controller.state_q)]++;
        end
        if (rst_n && dut.result_wr_valid && dut.result_wr_ready) begin
            if (result_writes > RES_MAGIC || int'(dut.result_wr_addr) != result_writes)
                $fatal(1, "unexpected result write %0d at address %0d", result_writes, dut.result_wr_addr);
            if (job_number == 0)
                first_results[result_writes] = dut.result_wr_data;
            else if (dut.result_wr_data !== first_results[result_writes])
                $fatal(1, "repeat result mismatch at address %0d", result_writes);
            result_writes++;
        end
    end

    always #5 clk = ~clk;
    assign bus.request_ready = !pending;

    function automatic logic [31:0] read_word(input logic [31:0] addr);
        logic [31:0] value;
        int offset;
        value = '0;
        if (addr >= 32'h1000 && addr < 32'h1800) begin
            offset = int'(addr - 32'h1000);
            for (int lane = 0; lane < 4; lane++) value[8*lane +: 8] = act_t'((offset + lane)*3 + 1);
        end else if (addr >= 32'h3000 && addr < 32'h3400) begin
            offset = int'(addr - 32'h3000);
            for (int lane = 0; lane < 4; lane++) value[8*lane +: 8] = wgt_t'((offset + lane)%13 - 6);
        end else if (addr >= 32'h4000 && addr < 32'h4080) begin
            offset = int'((addr - 32'h4000)/4);
            if (offset == PAR_MAGIC) value = MAGIC;
            else if (offset == PAR_VERSION) value = VERSION;
            else value = 32'(offset);
        end else $fatal(1, "unexpected external address %h", addr);
        return value;
    endfunction

    always_ff @(posedge clk) begin
        cycles <= cycles + 1;
        if (!rst_n) begin
            pending <= 0;
            bus.response_valid <= 0;
            bus.read_data <= '0;
            bus.error <= 0;
        end else begin
            if (bus.response_valid && bus.response_ready) begin
                bus.response_valid <= 0;
                pending <= 0;
            end
            if (bus.request_valid && bus.request_ready) begin
                if (bus.write || bus.address[1:0] != 0) $fatal(1, "invalid external request");
                pending <= 1;
                pending_data <= read_word(bus.address);
            end
            if (pending && !bus.response_valid) begin
                bus.response_valid <= 1;
                bus.read_data <= pending_data;
                bus.error <= 0;
            end
        end
    end

    accelerator_top dut (.clk_i(clk), .rst_ni(rst_n), .csr(csr), .source(bus));

    task automatic run_job(input int number);
        @(negedge clk);
        job_number = number;
        result_writes = 0;
        csr.length = IMG_PIXELS;
        csr.activate = 1;
        job_start_cycles = cycles;
        while (!csr.done && cycles-job_start_cycles < 300000) @(negedge clk);
        if (!csr.done || csr.error || dut.memory.res_q[RES_MAGIC] != MAGIC)
            $fatal(1, "top completion done=%b error=%b magic=%h", csr.done, csr.error, dut.memory.res_q[RES_MAGIC]);
        if (result_writes != RES_MAGIC+1)
            $fatal(1, "job %0d wrote %0d result words, expected %0d", number, result_writes, RES_MAGIC+1);
        if (number == 0) begin
            if (state_cycles.sum() != (cycles-job_start_cycles))
                $fatal(1, "state cycle total does not match end-to-end interval");
            $display("tb_acc_report_timing: first job cycles=%0d", cycles-job_start_cycles);
            $display("Controller state cycles: IDLE=%0d LOAD=%0d CONV1=%0d POOL1=%0d CONV2=%0d POOL2=%0d FC=%0d DONE=%0d",
                     state_cycles[0], state_cycles[1], state_cycles[2], state_cycles[3],
                     state_cycles[4], state_cycles[5], state_cycles[6], state_cycles[7]);
        end else begin
            $display("tb_acc_report_timing: repeat job cycles=%0d", cycles-job_start_cycles);
        end
        repeat (2) @(posedge clk);
        if (!csr.done) $fatal(1, "done did not hold");
        @(negedge clk);
        csr.activate = 0;
        repeat (3) @(negedge clk);
        if (csr.done) $fatal(1, "done did not clear");
    endtask

    initial begin
        csr.activate = 0;
        csr.memory_location = 0;
        csr.length = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        run_job(0);
        run_job(1);
        $display("tb_acc_report_timing: PASS two jobs, state timing and matching result writes");
        $finish;
    end
    initial begin #40000000; $fatal(1, "top timeout"); end
endmodule

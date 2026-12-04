module tb_acc_top;
    import accelerator_pkg::*;
    logic clk = 0, rst_n = 0;
    csr_accelerator_if csr ();
    acc_load_if bus ();
    logic pending = 0;
    logic [31:0] pending_data;
    int cycles = 0;
    int job_start_cycles;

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

    initial begin
        csr.activate = 0;
        csr.memory_location = 0;
        csr.length = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        csr.length = IMG_PIXELS;
        csr.activate = 1;
        job_start_cycles = cycles;
        while (!csr.done && cycles < 300000) @(negedge clk);
        if (!csr.done || csr.error || dut.memory.res_q[RES_MAGIC] != MAGIC)
            $fatal(1, "top completion done=%b error=%b magic=%h", csr.done, csr.error, dut.memory.res_q[RES_MAGIC]);
        $display("tb_acc_top: E2E cycles=%0d", cycles-job_start_cycles);
        repeat (2) @(posedge clk);
        if (!csr.done) $fatal(1, "done did not hold");
        @(negedge clk);
        csr.activate = 0;
        repeat (3) @(posedge clk);
        if (csr.done) $fatal(1, "done did not clear");
        $display("tb_accelerator_top: PASS full dataflow and CSR completion");
        $finish;
    end
    initial begin #40000000; $fatal(1, "top timeout"); end
endmodule

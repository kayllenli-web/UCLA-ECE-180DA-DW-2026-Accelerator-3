// Run the current CSR/load interface against the supplied CNN vector files.
// Compare all ten logits, the predicted class, and the completion marker.
module tb_acc_vectors;
    import accelerator_pkg::*;

    localparam logic [31:0] IMG_BASE = 32'h1000;
    localparam logic [31:0] WGT_BASE = 32'h3000;
    localparam logic [31:0] PARAM_BASE = 32'h4000;
    logic clk = 0, rst_n = 0;
    csr_accelerator_if csr ();
    acc_load_if bus ();
    logic [7:0] image_mem [0:IMG_MEM_BYTES-1];
    logic [7:0] weight_mem [0:WGT_MEM_BYTES-1];
    logic [31:0] param_mem [0:PARAM_WORDS-1];
    logic [31:0] expected_mem [0:RES_WORDS-1];
    logic pending = 0;
    logic [31:0] pending_data;
    int cycles = 0;
    int failed_vectors = 0;
    int incorrect_predictions = 0;

    always #5 clk = ~clk;
    assign bus.request_ready = !pending;

    function automatic logic [31:0] read_word(input logic [31:0] addr);
        logic [31:0] value;
        int unsigned offset;
        value = '0;
        if (addr >= IMG_BASE && addr < IMG_BASE + IMG_MEM_BYTES) begin
            offset = int'(addr - IMG_BASE);
            for (int lane = 0; lane < 4; lane++) value[8*lane +: 8] = image_mem[offset + lane];
        end else if (addr >= WGT_BASE && addr < WGT_BASE + WGT_MEM_BYTES) begin
            offset = int'(addr - WGT_BASE);
            for (int lane = 0; lane < 4; lane++) value[8*lane +: 8] = weight_mem[offset + lane];
        end else if (addr >= PARAM_BASE && addr < PARAM_BASE + 4*PARAM_WORDS) begin
            offset = int'((addr - PARAM_BASE) / 4);
            value = param_mem[offset];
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

    task automatic run_vector(input string name, input logic [31:0] offset);
        string base;
        int start_cycle, mismatches;
        base = {"../../tb/vectors/", name, "/"};
        $readmemh({base, "img_mem.hex"}, image_mem);
        $readmemh({base, "wgt_mem.hex"}, weight_mem);
        $readmemh({base, "param_mem.hex"}, param_mem);
        $readmemh({base, "expected.hex"}, expected_mem);
        @(negedge clk);
        csr.memory_location = offset;
        csr.length = IMG_PIXELS;
        csr.activate = 1;
        start_cycle = cycles;
        while (!csr.done && cycles-start_cycle < 300000) @(negedge clk);
        if (!csr.done || csr.error) $fatal(1, "%s completion failed done=%b error=%b", name, csr.done, csr.error);
        mismatches = 0;
        for (int i = 0; i <= RES_MAGIC; i++) begin
            if (dut.memory.res_q[i] !== expected_mem[i]) begin
                if (i < FC_O) $display("%s logit[%0d]: got=%0d expected=%0d", name, i,
                                       $signed(dut.memory.res_q[i]), $signed(expected_mem[i]));
                else $display("%s result[%0d]: got=%h expected=%h", name, i,
                              dut.memory.res_q[i], expected_mem[i]);
                mismatches++;
            end
        end
        if (dut.memory.res_q[RES_ARGMAX] !== expected_mem[RES_ARGMAX]) incorrect_predictions++;
        if (mismatches != 0) failed_vectors++;
        $display("%s: %0d mismatches, cycles=%0d", name, mismatches, cycles-start_cycle);
        @(negedge clk); csr.activate = 0;
        repeat (3) @(negedge clk);
        if (csr.done) $fatal(1, "%s done did not clear", name);
    endtask

    initial begin
        csr.activate = 0;
        csr.memory_location = 0;
        csr.length = 0;
        repeat (3) @(negedge clk);
        rst_n = 1;
        run_vector("v0_box", 32'h000);
        run_vector("v1_ramp", 32'h000);
        run_vector("v2_random", 32'h000);
        run_vector("v3_zeros", 32'h000);
        run_vector("v4_ones", 32'h000);
        run_vector("v5_offset", 32'h400);
        $display("Vector summary: %0d/6 failed, %0d incorrect predictions", failed_vectors, incorrect_predictions);
        if (failed_vectors != 0) $fatal(1, "reference-vector mismatch");
        $display("tb_acc_vectors: PASS all logits, predictions and completion markers for 6 vectors");
        $finish;
    end
    initial begin #80000000; $fatal(1, "vector test timeout"); end
endmodule

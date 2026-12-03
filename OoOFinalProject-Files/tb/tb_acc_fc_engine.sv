module tb_acc_fc_engine;
    import accelerator_pkg::*;

    localparam int unsigned CLASS_W = $clog2(FC_O);
    localparam int unsigned INPUT_W = $clog2(FLAT);
    logic clk = 0, rst_n = 0, start = 0;
    logic req_valid, req_ready, rsp_valid = 0, rsp_ready, rsp_error = 0;
    logic [CLASS_W-1:0] req_class;
    logic [INPUT_W-1:0] req_input;
    act_t activation;
    wgt_t weight;
    logic [PARAM_ADDR_W-1:0] bias_addr;
    logic [31:0] bias;
    logic logit_valid, logit_ready, done, error, tie_mode = 0;
    logic [CLASS_W-1:0] logit_class, prediction;
    acc_t logit;
    int cycles = 0, logit_count = 0;

    always #5 clk = ~clk;
    assign req_ready = !rsp_valid;
    assign logit_ready = cycles % 4 != 0;

    function automatic longint signed expected_logit(input int class_index, input bit ties);
        longint signed total;
        total = ties ? 7 : 3*class_index;
        for (int input_index = 0; input_index < FLAT; input_index++)
            total += (longint'(input_index) + 64'sd1)
                * (ties ? 64'sd0 : longint'(class_index) - 64'sd4);
        return total;
    endfunction

    always_comb begin
        bias = tie_mode ? 32'(7) : 32'(3*(int'(bias_addr) - PAR_FC_B));
    end
    always_ff @(posedge clk) begin
        cycles <= cycles + 1;
        if (!rst_n) begin
            rsp_valid <= 0;
            rsp_error <= 0;
            activation <= '0;
            weight <= '0;
        end else begin
            if (rsp_valid && rsp_ready) rsp_valid <= 0;
            if (req_valid && req_ready) begin
                rsp_valid <= 1;
                rsp_error <= 0;
                activation <= act_t'(int'(req_input)+1);
                weight <= tie_mode ? '0 : wgt_t'(int'(req_class)-4);
            end
        end
    end

    acc_fc_engine dut (
        .clk_i(clk), .rst_ni(rst_n), .start_i(start),
        .fc_req_valid_o(req_valid), .fc_req_ready_i(req_ready), .fc_class_o(req_class), .fc_input_o(req_input),
        .fc_rsp_valid_i(rsp_valid), .fc_rsp_ready_o(rsp_ready), .fc_activation_i(activation),
        .fc_weight_i(weight), .fc_error_i(rsp_error), .bias_addr_o(bias_addr), .bias_i(bias),
        .logit_valid_o(logit_valid), .logit_ready_i(logit_ready), .logit_class_o(logit_class), .logit_o(logit),
        .prediction_o(prediction), .done_o(done), .error_o(error)
    );

    task automatic run_case(input bit ties, input int expected_prediction);
        logit_count = 0;
        tie_mode = ties;
        @(negedge clk); start = 1;
        while (!done) @(negedge clk);
        if (error || logit_count != FC_O || prediction != CLASS_W'(expected_prediction))
            $fatal(1, "FC result count=%0d prediction=%0d error=%b", logit_count, prediction, error);
        @(negedge clk); start = 0;
        @(negedge clk);
    endtask

    always @(posedge clk) if (rst_n && logit_valid && logit_ready) begin
        if (logit_class != CLASS_W'(logit_count) || logit !== acc_t'(expected_logit(logit_count, tie_mode)))
            $fatal(1, "wrong logit class=%0d value=%0d", logit_class, logit);
        logit_count++;
    end

    initial begin
        repeat (2) @(posedge clk);
        rst_n = 1;
        run_case(0, FC_O-1);
        run_case(1, 0);
        $display("tb_acc_fc_engine: PASS logits, backpressure, argmax and ties");
        $finish;
    end
endmodule

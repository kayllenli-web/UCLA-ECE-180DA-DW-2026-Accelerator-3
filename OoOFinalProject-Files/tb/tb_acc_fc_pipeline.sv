module tb_acc_fc_pipeline;
    `include "phase2_fixture.svh"

    localparam int unsigned CLASS_W = $clog2(FC_O);
    logic fc_start = 0, fc_done, fc_error;
    logic logit_valid, logit_ready;
    logic [CLASS_W-1:0] logit_class, prediction;
    acc_t logit;
    int fc_requests, logits;
    longint signed best_logit;
    int best_class;

    function automatic longint signed expected_logit(input int class_index);
        longint signed total;
        total = longint'(PAR_FC_B) + longint'(class_index);
        for (int input_index = 0; input_index < FLAT; input_index++) begin
            int feature_index;
            // Flattened FC indices are HWC, while the fixture stores CHW.
            feature_index = (input_index % C2_OC)*P2_H*P2_W + input_index/C2_OC;
            total += longint'(feature_byte(feature_index)) * longint'(weight_byte(WGT_FC_BASE + class_index*FLAT + input_index));
        end
        return total;
    endfunction

    assign logit_ready = cycles % 4 != 0;
    acc_fc_engine engine (
        .clk_i(clk), .rst_ni(rst_n), .start_i(fc_start),
        .fc_req_valid_o(fc_req), .fc_req_ready_i(fc_req_ready), .fc_class_o(fc_class), .fc_input_o(fc_input),
        .fc_rsp_valid_i(fc_rsp_valid), .fc_rsp_ready_o(fc_rsp_ready), .fc_activation_i(fc_activation),
        .fc_weight_i(fc_weight), .fc_error_i(fc_rsp_error), .bias_addr_o(param_addr), .bias_i(param_data),
        .logit_valid_o(logit_valid), .logit_ready_i(logit_ready), .logit_class_o(logit_class), .logit_o(logit),
        .prediction_o(prediction), .done_o(fc_done), .error_o(fc_error)
    );

    always @(posedge clk) if (rst_n) begin
        if (fc_req && fc_req_ready) begin
            if (fc_class != CLASS_W'(fc_requests/FLAT) || fc_input != $clog2(FLAT)'(fc_requests%FLAT))
                $fatal(1, "wrong FC read request %0d", fc_requests);
            fc_requests++;
        end
        if (logit_valid && logit_ready) begin
            longint signed expected;
            expected = expected_logit(logits);
            if (logit_class != CLASS_W'(logits) || logit !== acc_t'(expected))
                $fatal(1, "wrong FC logit class=%0d data=%0d", logit_class, logit);
            if (logits == 0 || expected > best_logit) begin
                best_logit = expected;
                best_class = logits;
            end
            logits++;
        end
    end

    initial begin
        reset_local();
        load_caches();
        fill_features();
        fc_requests = 0;
        logits = 0;
        best_logit = '0;
        best_class = 0;
        @(negedge clk); fc_start = 1;
        while (!fc_done) @(negedge clk);
        if (fc_error || fc_requests != FC_O*FLAT || logits != FC_O || prediction != CLASS_W'(best_class))
            $fatal(1, "FC pipeline requests=%0d logits=%0d prediction=%0d error=%b",
                   fc_requests, logits, prediction, fc_error);
        @(negedge clk); fc_start = 0;
        $display("tb_acc_fc_pipeline: PASS Pool2 reads, FC weights, logits and argmax; fixture cycles=%0d", cycles);
        $finish;
    end
endmodule

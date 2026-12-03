// Classify the flattened Pool2 feature map with one reused MAC and accumulator.
module acc_fc_engine
    import accelerator_pkg::*;
    import acc_pkg::*;
(
    input logic clk_i, rst_ni,
    input logic start_i,
    output logic fc_req_valid_o,
    input logic fc_req_ready_i,
    output logic [$clog2(FC_O)-1:0] fc_class_o,
    output logic [$clog2(FLAT)-1:0] fc_input_o,
    input logic fc_rsp_valid_i,
    output logic fc_rsp_ready_o,
    input act_t fc_activation_i,
    input wgt_t fc_weight_i,
    input logic fc_error_i,
    output logic [PARAM_ADDR_W-1:0] bias_addr_o,
    input logic [31:0] bias_i,
    output logic logit_valid_o,
    input logic logit_ready_i,
    output logic [$clog2(FC_O)-1:0] logit_class_o,
    output acc_t logit_o,
    output logic [$clog2(FC_O)-1:0] prediction_o,
    output logic done_o,
    output logic error_o
);
    typedef enum logic [2:0] {IDLE, CLEAR, REQUEST, WAIT_DATA, LOGIT, DONE} state_e;
    localparam int unsigned CLASS_W = $clog2(FC_O);
    localparam int unsigned INPUT_W = $clog2(FLAT);
    localparam logic [CLASS_W-1:0] LAST_CLASS = CLASS_W'(FC_O-1);
    localparam logic [INPUT_W-1:0] LAST_INPUT = INPUT_W'(FLAT-1);

    state_e state_q;
    logic [CLASS_W-1:0] class_q, best_class_q;
    logic [INPUT_W-1:0] input_q;
    logic signed [8:0] activation_extended;
    sum_t mac_result, sum_q;
    acc_t logit_q, best_logit_q;
    logic accumulator_clear, accumulator_en;

    assign activation_extended = {1'b0, fc_activation_i};
    acc_mac_unit #(.ACT_W(9), .WGT_W(8), .ACC_W(ACC_W)) mac (
        .act_i(activation_extended), .wgt_i(fc_weight_i), .acc_i(sum_q), .result_o(mac_result)
    );
    acc_accumulator #(.ACC_W(ACC_W)) accumulator (
        .clk_i(clk_i), .rst_ni(rst_ni), .clear_i(accumulator_clear),
        .en_i(accumulator_en), .d_i(mac_result), .q_o(sum_q)
    );

    always_comb begin
        fc_req_valid_o = state_q == REQUEST;
        fc_rsp_ready_o = state_q == WAIT_DATA;
        fc_class_o = class_q;
        fc_input_o = input_q;
        bias_addr_o = PARAM_ADDR_W'(PAR_FC_B) + PARAM_ADDR_W'(class_q);
        logit_valid_o = state_q == LOGIT;
        logit_class_o = class_q;
        logit_o = logit_q;
        prediction_o = best_class_q;
        done_o = state_q == DONE;
        accumulator_clear = state_q == CLEAR;
        accumulator_en = state_q == WAIT_DATA && fc_rsp_valid_i && !fc_error_i;
    end

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE;
            class_q <= '0;
            input_q <= '0;
            logit_q <= '0;
            best_logit_q <= '0;
            best_class_q <= '0;
            error_o <= 0;
        end else case (state_q)
            IDLE: if (start_i) begin
                class_q <= '0;
                input_q <= '0;
                best_logit_q <= '0;
                best_class_q <= '0;
                error_o <= 0;
                state_q <= CLEAR;
            end
            CLEAR: state_q <= REQUEST;
            REQUEST: if (fc_req_ready_i) state_q <= WAIT_DATA;
            WAIT_DATA: if (fc_rsp_valid_i) begin
                if (fc_error_i) begin
                    error_o <= 1;
                    state_q <= DONE;
                end else if (input_q == LAST_INPUT) begin
                    logit_q <= acc_t'(mac_result + sum_t'($signed(bias_i)));
                    state_q <= LOGIT;
                end else begin
                    input_q <= input_q + 1'b1;
                    state_q <= REQUEST;
                end
            end
            LOGIT: if (logit_ready_i) begin
                if (class_q == '0 || logit_q > best_logit_q) begin
                    best_logit_q <= logit_q;
                    best_class_q <= class_q;
                end
                if (class_q == LAST_CLASS) state_q <= DONE;
                else begin
                    class_q <= class_q + 1'b1;
                    input_q <= '0;
                    state_q <= CLEAR;
                end
            end
            DONE: if (!start_i) state_q <= IDLE;
            default: state_q <= IDLE;
        endcase
    end
endmodule

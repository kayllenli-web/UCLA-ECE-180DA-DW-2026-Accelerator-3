// Sequential 10x48 fully-connected classifier. Memory timing is explicit.
module acc_fc_engine
    import accelerator_pkg::*;
(
    input logic clk_i, rst_ni, start_i,
    output logic feature_rd_en_o,
    output logic [ACT_A_ADDR_W-1:0] feature_rd_addr_o,
    input logic feature_rd_valid_i,
    input act_t feature_rd_data_i,
    output logic weight_req_valid_o,
    output logic [WGT_ADDR_W-1:0] weight_addr_o,
    input logic weight_req_ready_i,
    input logic weight_valid_i,
    output logic weight_ready_o,
    input wgt_t weight_i,
    input logic weight_error_i,
    output logic [PARAM_ADDR_W-1:0] param_addr_o,
    input logic [31:0] param_data_i,
    output logic signed [31:0] logits_o [FC_O],
    output logic [3:0] argmax_o,
    output logic done_o, error_o
);
    typedef enum logic [2:0] {IDLE, BIAS, FEATURE, WEIGHT_REQ, WEIGHT_WAIT, NEXT, DONE} state_e;
    state_e state_q;
    logic [3:0] class_q;
    logic [5:0] feature_q;
    logic signed [31:0] accum_q, best_q;
    act_t feature_q_data;
    logic error_q;
    assign feature_rd_en_o = state_q == FEATURE;
    assign feature_rd_addr_o = ACT_A_ADDR_W'(feature_q);
    assign weight_req_valid_o = state_q == WEIGHT_REQ;
    assign weight_addr_o = WGT_ADDR_W'(WGT_FC_BASE + int'(class_q)*FLAT + int'(feature_q));
    assign weight_ready_o = state_q == WEIGHT_WAIT;
    assign param_addr_o = PARAM_ADDR_W'(PAR_FC_B + int'(class_q));
    assign done_o = state_q == DONE;
    assign error_o = error_q;
    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin state_q <= IDLE; class_q <= 0; feature_q <= 0; accum_q <= 0; best_q <= -32'sh80000000; argmax_o <= 0; error_q <= 0; end
        else case (state_q)
            IDLE: if (start_i) begin class_q <= 0; feature_q <= 0; best_q <= -32'sh80000000; argmax_o <= 0; error_q <= 0; state_q <= BIAS; end
            BIAS: begin accum_q <= $signed(param_data_i); feature_q <= 0; state_q <= FEATURE; end
            FEATURE: if (feature_rd_valid_i) begin feature_q_data <= feature_rd_data_i; state_q <= WEIGHT_REQ; end
            WEIGHT_REQ: if (weight_req_ready_i) state_q <= WEIGHT_WAIT;
            WEIGHT_WAIT: if (weight_valid_i) begin
                if (weight_error_i) begin error_q <= 1; state_q <= DONE; end
                else begin accum_q <= accum_q + $signed({1'b0, feature_q_data}) * $signed(weight_i); state_q <= NEXT; end
            end
            NEXT: if (feature_q == FLAT-1) begin
                logits_o[class_q] <= accum_q;
                if (class_q == 0 || accum_q > best_q) begin best_q <= accum_q; argmax_o <= class_q; end
                if (class_q == FC_O-1) state_q <= DONE;
                else begin class_q <= class_q + 1'b1; state_q <= BIAS; end
            end else begin feature_q <= feature_q + 1'b1; state_q <= FEATURE; end
            DONE: if (!start_i) state_q <= IDLE;
            default: state_q <= IDLE;
        endcase
    end
endmodule

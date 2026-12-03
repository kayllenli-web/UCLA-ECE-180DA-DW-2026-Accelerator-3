// Store FC logits, then argmax and completion magic in accelerator-local results.
module acc_result_store
    import accelerator_pkg::*;
(
    input logic clk_i, rst_ni,
    input logic start_i,
    input logic fc_done_i,
    input logic fc_error_i,
    input logic logit_valid_i,
    output logic logit_ready_o,
    input logic [$clog2(FC_O)-1:0] logit_class_i,
    input acc_t logit_i,
    input logic [$clog2(FC_O)-1:0] prediction_i,
    output logic result_valid_o,
    input logic result_ready_i,
    output logic [RES_ADDR_W-1:0] result_addr_o,
    output logic [31:0] result_data_o,
    output logic done_o,
    output logic error_o
);
    typedef enum logic [2:0] {IDLE, LOGITS, ARGMAX, MAGIC, DONE} state_e;
    localparam logic [$clog2(FC_O+1)-1:0] FC_COUNT = $clog2(FC_O+1)'(FC_O);
    state_e state_q;
    logic [$clog2(FC_O+1)-1:0] logit_count_q;

    always_comb begin
        logit_ready_o = state_q == LOGITS && result_ready_i;
        result_valid_o = (state_q == LOGITS && logit_valid_i) || state_q == ARGMAX || state_q == MAGIC;
        result_addr_o = '0;
        result_data_o = '0;
        if (state_q == LOGITS) begin
            result_addr_o = RES_ADDR_W'(logit_class_i);
            result_data_o = logit_i;
        end else if (state_q == ARGMAX) begin
            result_addr_o = RES_ADDR_W'(RES_ARGMAX);
            result_data_o = 32'(prediction_i);
        end else if (state_q == MAGIC) begin
            result_addr_o = RES_ADDR_W'(RES_MAGIC);
            result_data_o = accelerator_pkg::MAGIC;
        end
        done_o = state_q == DONE;
    end

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE;
            logit_count_q <= '0;
            error_o <= 0;
        end else case (state_q)
            IDLE: if (start_i) begin
                logit_count_q <= '0;
                error_o <= 0;
                state_q <= LOGITS;
            end
            LOGITS: begin
                if (fc_error_i) begin
                    error_o <= 1;
                    state_q <= DONE;
                end else if (logit_valid_i && result_ready_i) logit_count_q <= logit_count_q + 1'b1;
                if (fc_done_i) begin
                    if (logit_count_q == FC_COUNT) state_q <= ARGMAX;
                    else begin
                        error_o <= 1;
                        state_q <= DONE;
                    end
                end
            end
            ARGMAX: if (result_ready_i) state_q <= MAGIC;
            MAGIC: if (result_ready_i) state_q <= DONE;
            DONE: if (!start_i) state_q <= IDLE;
            default: state_q <= IDLE;
        endcase
    end
endmodule

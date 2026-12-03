// Capture a completed PE reduction after its final accumulator update.
module acc_conv_result_link
    import acc_pkg::*;
(
    input logic clk_i, rst_ni,
    input logic issue_last_i,
    input conv_index_t issue_index_i,
    input sum_t sums_i [LANES],
    output logic result_valid_o,
    input logic result_ready_i,
    output conv_index_t result_index_o,
    output sum_t result_sums_o [LANES]
);
    typedef enum logic [1:0] {IDLE, CAPTURE, VALID} state_e;
    state_e state_q;

    assign result_valid_o = state_q == VALID;
    assign result_index_o = index_q;

    conv_index_t index_q;
    sum_t sums_q [LANES];
    for (genvar lane = 0; lane < LANES; lane++) assign result_sums_o[lane] = sums_q[lane];

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE;
            index_q <= '0;
            foreach (sums_q[lane]) sums_q[lane] <= '0;
        end else case (state_q)
            IDLE: if (issue_last_i) begin
                index_q <= issue_index_i;
                state_q <= CAPTURE;
            end
            CAPTURE: begin
                foreach (sums_q[lane]) sums_q[lane] <= sums_i[lane];
                state_q <= VALID;
            end
            VALID: if (result_ready_i) state_q <= IDLE;
            default: state_q <= IDLE;
        endcase
    end
endmodule

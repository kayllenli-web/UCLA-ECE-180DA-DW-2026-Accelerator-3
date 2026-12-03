// Serialize one completed four-lane Conv1 reduction into local feature memory.
module acc_conv1_writeback
    import accelerator_pkg::*;
    import acc_pkg::*;
(
    input logic clk_i, rst_ni,
    input logic result_valid_i,
    output logic result_ready_o,
    input conv_index_t index_i,
    input sum_t sums_i [LANES],
    input acc_t bias_i,
    input logic [5:0] shift_i,
    output logic feature_valid_o,
    input logic feature_ready_i,
    output mem_sel_e feature_sel_o,
    output logic [ACT_A_ADDR_W-1:0] feature_addr_o,
    output act_t feature_data_o,
    output logic done_o,
    output logic error_o
);
    typedef enum logic [1:0] {IDLE, RAW, POOL} state_e;
    state_e state_q;
    conv_index_t index_q;
    sum_t sums_q [LANES];
    acc_t bias_q;
    logic [5:0] shift_q;
    logic [1:0] lane_q;
    act_t lanes [LANES], pooled;
    int unsigned row, col, raw_addr, pool_addr;
    for (genvar lane = 0; lane < LANES; lane++) begin : g_requant
        acc_requant_relu u_requant (.sum_i(sums_q[lane]), .bias_i(bias_q), .shift_i(shift_q), .data_o(lanes[lane]));
    end
    acc_pool2x2 u_pool (.x_i(lanes), .max_o(pooled));
    always_comb begin
        result_ready_o = state_q == IDLE;
        feature_valid_o = state_q != IDLE;
        feature_sel_o = state_q == RAW ? MEM_ACT_A : MEM_ACT_B;
        row = 2*int'(index_q.py) + int'(lane_q)/2;
        col = 2*int'(index_q.px) + int'(lane_q)%2;
        raw_addr = int'(index_q.oc)*A1_H*A1_W + row*A1_W + col;
        pool_addr = int'(index_q.oc)*P1_H*P1_W + int'(index_q.py)*P1_W + int'(index_q.px);
        feature_addr_o = ACT_A_ADDR_W'(state_q == RAW ? raw_addr : pool_addr);
        feature_data_o = state_q == RAW ? lanes[lane_q] : pooled;
        done_o = state_q == POOL && feature_ready_i;
    end
    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE;
            lane_q <= '0;
            index_q <= '0;
            bias_q <= '0;
            shift_q <= '0;
            error_o <= 0;
        end
        else case (state_q)
            IDLE: if (result_valid_i) begin
                error_o <= int'(index_i.oc) >= C1_OC || int'(index_i.py) >= P1_H || int'(index_i.px) >= P1_W;
                if (!(int'(index_i.oc) >= C1_OC || int'(index_i.py) >= P1_H || int'(index_i.px) >= P1_W)) begin
                    index_q <= index_i; bias_q <= bias_i; shift_q <= shift_i; lane_q <= '0;
                    foreach (sums_q[lane]) sums_q[lane] <= sums_i[lane];
                    state_q <= RAW;
                end
            end
            RAW: if (feature_ready_i) begin
                if (int'(lane_q) == LANES-1) state_q <= POOL;
                else lane_q <= lane_q + 1'b1;
            end
            POOL: if (feature_ready_i) state_q <= IDLE;
            default: state_q <= IDLE;
        endcase
    end
endmodule

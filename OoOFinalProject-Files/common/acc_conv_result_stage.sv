// Convert one four-lane convolution reduction into raw and pooled features.
module acc_conv_result_stage
    import accelerator_pkg::*;
    import acc_pkg::*;
(
    input logic clk_i, rst_ni,
    input logic result_valid_i,
    output logic result_ready_o,
    input logic layer2_i,
    input conv_index_t index_i,
    input sum_t sums_i [LANES],
    output logic [PARAM_ADDR_W-1:0] param_addr_o,
    input logic [31:0] param_data_i,
    output logic feature_valid_o,
    input logic feature_ready_i,
    output mem_sel_e feature_sel_o,
    output logic [ACT_A_ADDR_W-1:0] feature_addr_o,
    output act_t feature_data_o,
    output logic result_done_o,
    input logic pool2_flush_i,
    output logic pool2_flush_done_o,
    output logic error_o
);
    typedef enum logic [2:0] {IDLE, SHIFT, BIAS, RAW, POOL1, WAIT_FLUSH, FLUSH} state_e;
    state_e state_q;
    conv_index_t index_q;
    logic layer2_q, error_q;
    logic [5:0] shift_q;
    acc_t bias_q;
    sum_t sums_q [LANES];
    act_t lane_data [LANES], pool_data;
    act_t pool2_q [P2_ELEMS];
    logic [1:0] raw_lane_q;
    logic [5:0] flush_index_q;
    int unsigned raw_row, raw_col, raw_addr, pool_addr;

    for (genvar lane = 0; lane < LANES; lane++) begin : g_requant
        acc_requant_relu u_requant (.sum_i(sums_q[lane]), .bias_i(bias_q),
                                    .shift_i(shift_q), .data_o(lane_data[lane]));
    end
    acc_pool2x2 u_pool (.x_i(lane_data), .max_o(pool_data));

    always_comb begin
        param_addr_o = '0;
        if (state_q == SHIFT)
            param_addr_o = layer2_q ? PARAM_ADDR_W'(PAR_SHIFT2) : PARAM_ADDR_W'(PAR_SHIFT1);
        else if (state_q == BIAS)
            param_addr_o = layer2_q ? PARAM_ADDR_W'(PAR_CONV2_B + int'(index_q.oc))
                                    : PARAM_ADDR_W'(PAR_CONV1_B + int'(index_q.oc));
        result_ready_o = state_q == IDLE;
        feature_valid_o = 1'b0;
        feature_sel_o = MEM_ACT_A;
        feature_addr_o = '0;
        feature_data_o = '0;
        result_done_o = 1'b0;
        pool2_flush_done_o = 1'b0;
        raw_row = 2*int'(index_q.py) + int'(raw_lane_q)/2;
        raw_col = 2*int'(index_q.px) + int'(raw_lane_q)%2;
        raw_addr = layer2_q ? int'(index_q.oc)*A2_H*A2_W + raw_row*A2_W + raw_col
                            : int'(index_q.oc)*A1_H*A1_W + raw_row*A1_W + raw_col;
        pool_addr = layer2_q ? int'(index_q.oc)*P2_H*P2_W + int'(index_q.py)*P2_W + int'(index_q.px)
                             : int'(index_q.oc)*P1_H*P1_W + int'(index_q.py)*P1_W + int'(index_q.px);
        if (state_q == RAW) begin
            feature_valid_o = 1'b1;
            feature_addr_o = ACT_A_ADDR_W'(raw_addr);
            feature_data_o = lane_data[raw_lane_q];
            result_done_o = feature_ready_i && int'(raw_lane_q) == LANES-1 && layer2_q;
        end else if (state_q == POOL1) begin
            feature_valid_o = 1'b1;
            feature_sel_o = MEM_ACT_B;
            feature_addr_o = ACT_A_ADDR_W'(pool_addr);
            feature_data_o = pool_data;
            result_done_o = feature_ready_i;
        end else if (state_q == FLUSH) begin
            feature_valid_o = 1'b1;
            feature_sel_o = MEM_ACT_B;
            feature_addr_o = ACT_A_ADDR_W'(flush_index_q);
            feature_data_o = pool2_q[flush_index_q];
            pool2_flush_done_o = feature_ready_i && int'(flush_index_q) == P2_ELEMS-1;
        end
    end

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE; index_q <= '0; layer2_q <= 0; error_q <= 0;
            shift_q <= '0; bias_q <= '0; raw_lane_q <= '0; flush_index_q <= '0;
        end else begin
            case (state_q)
                IDLE: if (result_valid_i) begin
                    index_q <= index_i; layer2_q <= layer2_i;
                    error_q <= (layer2_i ? (int'(index_i.py) >= P2_H || int'(index_i.px) >= P2_W)
                                         : (int'(index_i.py) >= P1_H || int'(index_i.px) >= P1_W)) || int'(index_i.oc) >= C1_OC;
                    foreach (sums_q[lane]) sums_q[lane] <= sums_i[lane];
                    state_q <= SHIFT;
                end
                SHIFT: begin shift_q <= param_data_i[5:0]; state_q <= BIAS; end
                BIAS: begin bias_q <= acc_t'(param_data_i); raw_lane_q <= '0; state_q <= error_q ? IDLE : RAW; end
                RAW: if (feature_ready_i) begin
                    if (int'(raw_lane_q) == LANES-1) begin
                        if (layer2_q) begin pool2_q[pool_addr] <= pool_data; state_q <= IDLE; end
                        else state_q <= POOL1;
                    end else raw_lane_q <= raw_lane_q + 1'b1;
                end
                POOL1: if (feature_ready_i) state_q <= IDLE;
                WAIT_FLUSH: if (pool2_flush_i) begin flush_index_q <= '0; state_q <= FLUSH; end
                FLUSH: if (feature_ready_i) begin
                    if (int'(flush_index_q) == P2_ELEMS-1) state_q <= IDLE;
                    else flush_index_q <= flush_index_q + 1'b1;
                end
                default: state_q <= IDLE;
            endcase
            if (state_q == IDLE && pool2_flush_i) begin flush_index_q <= '0; state_q <= FLUSH; end
        end
    end
    assign error_o = error_q;
endmodule

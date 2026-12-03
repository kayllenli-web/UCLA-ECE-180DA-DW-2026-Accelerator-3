// Serialize Conv2 reductions and defer Pool2 writes until Pool1 is no longer read.
module acc_conv2_writeback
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
    input logic flush_i,
    output logic flush_done_o,
    output logic feature_valid_o,
    input logic feature_ready_i,
    output mem_sel_e feature_sel_o,
    output logic [ACT_A_ADDR_W-1:0] feature_addr_o,
    output act_t feature_data_o,
    output logic done_o,
    output logic error_o
);
    typedef enum logic [1:0] {IDLE, RAW, FLUSH} state_e;
    state_e state_q;

    conv_index_t index_q;
    sum_t sums_q [LANES];
    acc_t bias_q;
    logic [5:0] shift_q;
    logic [1:0] lane_q;
    localparam int unsigned CAPTURE_W = $clog2(P2_ELEMS+1);
    localparam int unsigned FLUSH_ADDR_W = $clog2(P2_ELEMS);
    localparam logic [1:0] LAST_LANE = 2'(LANES-1);
    localparam logic [CAPTURE_W-1:0] FULL_CAPTURE = CAPTURE_W'(P2_ELEMS);
    localparam logic [FLUSH_ADDR_W-1:0] LAST_FLUSH_ADDR = FLUSH_ADDR_W'(P2_ELEMS-1);
    logic [CAPTURE_W-1:0] captured_q;
    logic [FLUSH_ADDR_W-1:0] flush_addr_q;
    act_t pool_q [P2_ELEMS];
    act_t lanes [LANES], pooled;
    int unsigned row, col, raw_addr, pool_addr;

    for (genvar lane = 0; lane < LANES; lane++) begin : g_requant
        acc_requant_relu u_requant (.sum_i(sums_q[lane]), .bias_i(bias_q),
                                    .shift_i(shift_q), .data_o(lanes[lane]));
    end
    acc_pool2x2 u_pool (.x_i(lanes), .max_o(pooled));

    always_comb begin
        result_ready_o = state_q == IDLE && !flush_i;
        feature_valid_o = state_q == RAW || state_q == FLUSH;
        feature_sel_o = state_q == FLUSH ? MEM_ACT_B : MEM_ACT_A;
        row = 2*int'(index_q.py) + int'(lane_q)/2;
        col = 2*int'(index_q.px) + int'(lane_q)%2;
        raw_addr = int'(index_q.oc)*A2_H*A2_W + row*A2_W + col;
        pool_addr = int'(index_q.oc)*P2_H*P2_W + int'(index_q.py)*P2_W + int'(index_q.px);
        feature_addr_o = state_q == FLUSH ? ACT_A_ADDR_W'(flush_addr_q) : ACT_A_ADDR_W'(raw_addr);
        feature_data_o = state_q == FLUSH ? pool_q[flush_addr_q] : lanes[lane_q];
        done_o = state_q == RAW && lane_q == LAST_LANE && feature_ready_i;
        flush_done_o = state_q == FLUSH && flush_addr_q == LAST_FLUSH_ADDR && feature_ready_i;
    end

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE;
            index_q <= '0;
            bias_q <= '0;
            shift_q <= '0;
            lane_q <= '0;
            captured_q <= '0;
            flush_addr_q <= '0;
            error_o <= 0;
        end else case (state_q)
            IDLE: if (flush_i) begin
                if (captured_q == FULL_CAPTURE) begin
                    flush_addr_q <= '0;
                    state_q <= FLUSH;
                end else error_o <= 1'b1;
            end else if (result_valid_i) begin
                if (captured_q == FULL_CAPTURE || int'(index_i.oc) >= C2_OC
                    || int'(index_i.py) >= P2_H || int'(index_i.px) >= P2_W)
                    error_o <= 1'b1;
                else begin
                    index_q <= index_i;
                    bias_q <= bias_i;
                    shift_q <= shift_i;
                    lane_q <= '0;
                    foreach (sums_q[lane]) sums_q[lane] <= sums_i[lane];
                    state_q <= RAW;
                end
            end
            RAW: if (feature_ready_i) begin
                if (lane_q == LAST_LANE) begin
                    pool_q[pool_addr] <= pooled;
                    captured_q <= captured_q + 1'b1;
                    state_q <= IDLE;
                end else lane_q <= lane_q + 1'b1;
            end
            FLUSH: if (feature_ready_i) begin
                if (flush_addr_q == LAST_FLUSH_ADDR) begin
                    captured_q <= '0;
                    state_q <= IDLE;
                end else flush_addr_q <= flush_addr_q + 1'b1;
            end
            default: state_q <= IDLE;
        endcase
    end
endmodule

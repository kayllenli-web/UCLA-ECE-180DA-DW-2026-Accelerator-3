// Sequence one accelerator job. The top level owns the external CSR interface;
// this block owns only the internal protocol between job stages.
module acc_job_controller
    import accelerator_pkg::*;
(
    input  logic        clk_i,
    input  logic        rst_ni,

    input  logic        activate_i,
    input  logic [31:0] memory_location_i,
    input  logic [31:0] length_i,
    output logic [31:0] image_offset_o,

    output logic        load_valid_o,
    input  logic        load_done_i,
    input  logic        load_error_i,

    output logic        conv_start_o,
    output logic        conv_layer2_o,
    input  logic        conv_done_i,
    input  logic        conv_error_i,
    output logic        pool_start_o,
    output logic        pool_layer2_o,
    input  logic        pool_done_i,
    input  logic        pool_error_i,
    output logic        fc_start_o,
    input  logic        fc_done_i,
    input  logic        fc_error_i,

    output logic        busy_o,
    output logic        done_o,
    output logic        error_o
);
    typedef enum logic [3:0] {
        IDLE, LOAD, CONV1, POOL1, CONV2, POOL2, FC, DONE
    } state_e;

    state_e state_q;
    logic [31:0] image_offset_q;
    logic error_q;

    assign image_offset_o = image_offset_q;
    assign busy_o = state_q != IDLE && state_q != DONE;
    assign done_o = state_q == DONE;
    assign error_o = error_q;
    // The loader owns request acceptance/backpressure. Keep this request high
    // until its single completion event arrives.
    assign load_valid_o = state_q == LOAD;
    assign conv_start_o = state_q == CONV1 || state_q == CONV2;
    assign conv_layer2_o = state_q == CONV2;
    assign pool_start_o = state_q == POOL1 || state_q == POOL2;
    assign pool_layer2_o = state_q == POOL2;
    assign fc_start_o = state_q == FC;

    always_ff @(posedge clk_i) begin
        if (!rst_ni) begin
            state_q <= IDLE;
            image_offset_q <= '0;
            error_q <= 1'b0;
        end else begin
            case (state_q)
                IDLE: if (activate_i) begin
                    image_offset_q <= memory_location_i;
                    error_q <= length_i != IMG_PIXELS || memory_location_i[1:0] != 2'b00
                        || memory_location_i > IMG_MEM_BYTES-IMG_PIXELS;
                    state_q <= (length_i == IMG_PIXELS && memory_location_i[1:0] == 2'b00
                                && memory_location_i <= IMG_MEM_BYTES-IMG_PIXELS) ? LOAD : DONE;
                end
                LOAD: if (load_done_i) begin
                          error_q <= error_q || load_error_i;
                          state_q <= load_error_i ? DONE : CONV1;
                      end
                CONV1: if (conv_error_i || conv_done_i) begin
                    error_q <= error_q || conv_error_i;
                    state_q <= conv_error_i ? DONE : POOL1;
                end
                POOL1: if (pool_error_i || pool_done_i) begin
                    error_q <= error_q || pool_error_i;
                    state_q <= pool_error_i ? DONE : CONV2;
                end
                CONV2: if (conv_error_i || conv_done_i) begin
                    error_q <= error_q || conv_error_i;
                    state_q <= conv_error_i ? DONE : POOL2;
                end
                POOL2: if (pool_error_i || pool_done_i) begin
                    error_q <= error_q || pool_error_i;
                    state_q <= pool_error_i ? DONE : FC;
                end
                FC: if (fc_error_i || fc_done_i) begin
                    error_q <= error_q || fc_error_i;
                    state_q <= DONE;
                end
                DONE: if (!activate_i) state_q <= IDLE;
                default: state_q <= IDLE;
            endcase
        end
    end
endmodule

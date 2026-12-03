// quiz review comments based on top-implementation commit 848f99b
// quiz idea: save one tap so delayed pixels and weights still belong to the same operation
// requests and responses have separate flags because sending a request does not mean its data arrived
// the first tap clears sums on a separate edge before its multiply and add
// the consumer must check the error flag and issue only when valid and ready are both high

// one buffered tap with independent pixel and weight responses
// define this hardware block
module acc_operand_stage
    // use the shared accelerator types and dimensions
    import accelerator_pkg::act_t;
    // use the shared accelerator types and dimensions
    import accelerator_pkg::wgt_t;
    // use the local accelerator coordinate type and constants
    import acc_pkg::conv_index_t;
(
    // use a rising edge clock and a synchronous active low reset
    input logic clk_i, rst_ni,
    // the scheduler has a tap ready for us to accept
    input logic tap_valid_i,
    // tell the scheduler when our one tap buffer is free
    output logic tap_ready_o,
    // these coordinates identify exactly which tap we are accepting
    input conv_index_t index_i,
    // carry the layer and reduction boundary flags with the tap
    input logic layer2_i, first_i, last_i,
    // send one read pulse for this tap's four pixels
    output logic rd_en_o,
    // give each bank the address of the pixel it must return
    output logic [4:0] rd_addr_o [4],
    // the four bank response values are ready to capture
    input logic rd_valid_i,
    // incoming pixel bytes arrive in bank order
    input act_t rd_data_i [4],
    // hold the weight request until the memory block accepts it
    output logic weight_req_valid_o,
    // the memory block can accept our requested weight index
    input logic weight_req_ready_i,
    // send the saved tap coordinates to choose the right weight
    output conv_index_t weight_index_o,
    // select the weight region for the saved convolution layer
    output logic weight_layer2_o,
    // the memory block is presenting a weight response
    input logic weight_valid_i,
    // accept a response only after we sent a request and still need its weight
    output logic weight_ready_o,
    // the returned weight is a signed eight bit value
    input wgt_t weight_i,
    // remember whether the weight request failed
    input logic weight_error_i,
    // clear all lane sums before issuing the first tap of a reduction
    output logic clear_o,
    // we have the complete pixel and weight bundle ready
    output logic out_valid_o,
    // the next stage can accept the complete bundle
    input logic out_ready_i,
    // four pixels leave in spatial lane order
    output act_t act_o [4],
    // all four lanes use this same saved signed weight
    output wgt_t weight_o,
    // send the saved tile, output channel, input channel and kernel coordinates
    output conv_index_t index_o,
    // keep boundary and error flags aligned with the saved tap
    output logic first_o, last_o, error_o
);
    // four states handle accepting a tap, fetching data, clearing sums and issuing
    typedef enum logic [1:0] {IDLE, FETCH, CLEAR, OUTPUT} state_e;
    // remember which operand stage state we are in
    state_e state_q;
    // save the tap index so later scheduler changes cannot affect this request
    conv_index_t index_q;
    // save metadata and remember whether each request has already been sent
    logic layer2_q, first_q, last_q, rd_sent_q, weight_sent_q;
    // these flags mean pixels arrived, weight arrived and a weight error occurred
    logic pixels_q, weight_q, error_q;
    // buffer one response byte from each bank
    act_t pixels_data_q [4];
    // buffer the shared weight separately from the pixels
    wgt_t weight_data_q;
    // temporary combinational values for mapping each lane to its bank
    int unsigned u, v, bank;

    // accept a new tap only when idle and outside reset
    assign tap_ready_o = rst_ni && state_q == IDLE;
    // issue the bank read once then remember it was sent
    assign rd_en_o = rst_ni && state_q == FETCH && !rd_sent_q;
    // keep requesting this weight until its request handshake succeeds
    assign weight_req_valid_o = rst_ni && state_q == FETCH && !weight_sent_q;
    // do not take an unsolicited or duplicate weight response
    assign weight_ready_o = rst_ni && state_q == FETCH && weight_sent_q && !weight_q;
    // the weight request uses our saved coordinates
    assign weight_index_o = index_q;
    // the weight request uses our saved layer selection
    assign weight_layer2_o = layer2_q;
    // pulse clear only before a good first tap so the following add starts from zero
    assign clear_o = rst_ni && state_q == CLEAR && !error_q;
    // keep the completed bundle valid for as long as output waits
    assign out_valid_o = rst_ni && state_q == OUTPUT;
    // expose the saved index so it stays stable while this block waits
    assign index_o = index_q;
    // send the saved first tap flag
    assign first_o = first_q;
    // send the saved last tap flag
    assign last_o = last_q;
    // pass the saved response error to the consumer
    assign error_o = error_q;
    // drive the output from the weight register so stalls cannot change it
    assign weight_o = weight_data_q;

    // combinational logic recalculates these values when its inputs change
    always_comb begin
        // give every address a default so combinational logic never leaves one unassigned
        for (int b = 0; b < 4; b++) rd_addr_o[b] = '0;
        // map each of the four spatial lanes to a patch pixel
        for (int lane = 0; lane < 4; lane++) begin
            // lanes zero and one use the top row and lanes two and three use the next row
            u = int'(index_q.ky) + (lane / 2);
            // even lanes use the left column and odd lanes use the right column
            v = int'(index_q.kx) + (lane % 2);
            // row and column parity choose four different banks for a two by two square
            bank = 2*(u % 2) + (v % 2);
            // each channel has nine entries per bank arranged as three rows of three
            rd_addr_o[bank] = 5'(9*int'(index_q.ic) + 3*(u/2) + v/2);
            // reorder bank data back into the lane's spatial position
            act_o[lane] = pixels_data_q[bank];
        end
    end

    // sequential logic saves register updates on the rising clock edge
    always_ff @(posedge clk_i) begin
        // a low reset takes effect at this rising edge
        if (!rst_ni) begin
            // return the operand stage to its idle state
            state_q <= IDLE;
            // clear the saved coordinates
            index_q <= '0;
            // clear the saved layer and boundary flags
            layer2_q <= 0; first_q <= 0; last_q <= 0;
            // mark both requests as not sent
            rd_sent_q <= 0; weight_sent_q <= 0;
            // clear response received flags and any saved error
            pixels_q <= 0; weight_q <= 0; error_q <= 0;
            // clear the buffered weight
            weight_data_q <= '0;
            // clear the four buffered pixel values
            foreach (pixels_data_q[b]) pixels_data_q[b] <= '0;
        // outside reset, handle the current operand stage state
        end else case (state_q)
            // idle already asserts ready so a valid tap is accepted on this edge
            IDLE: if (tap_valid_i) begin
                // save the accepted coordinates before the scheduler moves on
                index_q <= index_i;
                // save which layer this accepted tap belongs to
                layer2_q <= layer2_i;
                // save both reduction flags with this tap
                first_q <= first_i; last_q <= last_i;
                // mark both requests as not sent
                rd_sent_q <= 0; weight_sent_q <= 0;
                // clear response received flags and any saved error
                pixels_q <= 0; weight_q <= 0; error_q <= 0;
                // start requesting the pixels and weight
                state_q <= FETCH;
            end
            // wait here until both independent responses have been saved
            FETCH: begin
                // remember the pixel request so we cannot issue it twice
                if (rd_en_o) rd_sent_q <= 1;
                // remember the accepted weight request
                if (weight_req_valid_o && weight_req_ready_i) weight_sent_q <= 1;
                // capture a pixel response only for an outstanding unread request
                if (rd_valid_i && rd_sent_q && !pixels_q) begin
                    // save all four bank bytes together
                    foreach (pixels_data_q[b]) pixels_data_q[b] <= rd_data_i[b];
                    // remember that the pixel response has arrived
                    pixels_q <= 1;
                end
                // capture the weight only on its response handshake
                if (weight_valid_i && weight_ready_o) begin
                    // save the returned signed weight
                    weight_data_q <= weight_i;
                    // save the response error alongside the weight
                    error_q <= weight_error_i;
                    // remember that the weight response has arrived
                    weight_q <= 1;
                end
                // use the old registered flags so a response arriving now is noticed next cycle
                if (pixels_q && weight_q)
                    // the first tap clears sums first and later taps can go straight to output
                    state_q <= first_q ? CLEAR : OUTPUT;
            end
            // spend one cycle clearing then let the first product be added on a later edge
            CLEAR: state_q <= OUTPUT;
            // output valid is high here so ready consumes this tap and frees the buffer
            OUTPUT: if (out_ready_i) state_q <= IDLE;
            // recover to idle from an unexpected operand state
            default: state_q <= IDLE;
        endcase
    end
endmodule

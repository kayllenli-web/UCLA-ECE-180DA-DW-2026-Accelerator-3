// quiz review comments based on top-implementation commit 848f99b
// quiz idea: make pixel and weight responses arrive at different times then stall the output
// check each lane directly from its expected spatial coordinates for all seventy five taps
// this test keeps the weight error input low so it proves alignment for successful responses

// define this self checking testbench
module tb_acc_operand_stage;
    // use the shared accelerator types and dimensions
    import accelerator_pkg::*;
    // use the local accelerator coordinate type and constants
    import acc_pkg::*;
    // start in reset with no tap request and observe when the stage becomes ready
    logic clk_i = 0, rst_ni = 0, tap_valid_i = 0, tap_ready_o;
    // compare the offered tap with the weight request index and completed output index
    conv_index_t index_i, weight_index_o, index_o;
    // use conv2 to exercise three input channels and drive its boundary flags
    logic layer2_i = 1, first_i = 0, last_i = 0;
    // observe the pixel request and start with no pixel response
    logic rd_en_o, rd_valid_i = 0;
    // save the four requested addresses while the fake pixel response is delayed
    logic [4:0] rd_addr_o [4], saved_addr [4];
    // drive four bank response bytes and observe four spatial lane bytes
    act_t rd_data_i [4], act_o [4];
    // wire the weight request handshake and selected layer
    logic weight_req_valid_o, weight_req_ready_i, weight_layer2_o;
    // start without a weight response and keep this test's weight error input low
    logic weight_valid_i = 0, weight_ready_o, weight_error_i = 0;
    // compare the returned signed weight with the stage's buffered output
    wgt_t weight_i, weight_o;
    // observe output flags and initially block output acceptance
    logic clear_o, out_valid_o, out_ready_i = 0, first_o, last_o, error_o;
    // track response delays and how many clear pulses the stage produces
    int cycle = 0, pixel_delay = 0, weight_delay = 0, clears = 0;
    // remember the requested test weight until its delayed response is due
    wgt_t saved_weight;
    // flip the test clock every five time units so a full period is ten
    always #5 clk_i = ~clk_i;
    // model a weight server that sometimes stalls and allows only one response at a time
    assign weight_req_ready_i = cycle%3 != 0 && weight_delay == 0 && !weight_valid_i;
    // connect the operand stage ports to matching testbench signal names
    acc_operand_stage dut (.*);

    // make a repeatable signed weight from the requested coordinates
    function automatic int weight_for(input conv_index_t idx);
        // different filters and taps produce recognizable weights for matching checks
        return -60 + 10*int'(idx.oc) + 3*int'(idx.ic) + int'(idx.ky) - int'(idx.kx);
    endfunction

    // update the fake pixel and weight responders each rising edge
    always @(posedge clk_i) begin
        // advance the cycle count that controls the delay patterns
        cycle <= cycle + 1;
        // a low reset takes effect at this rising edge
        if (!rst_ni) begin
            // reset removes both simulated responses
            rd_valid_i <= 0; weight_valid_i <= 0;
            // clear both pending response timers
            pixel_delay <= 0; weight_delay <= 0;
            // restart the count of accumulator clear pulses
            clears <= 0;
        end else begin
            // count each clear pulse so the test can detect missing or repeated clears
            if (clear_o) clears <= clears + 1;
            // make pixel valid a pulse unless a new response arrives below
            rd_valid_i <= 0;
            // the operand stage has issued its pixel request
            if (rd_en_o) begin
                // a second pixel request must not arrive while the first one is still pending
                if (pixel_delay != 0) $fatal(1, "Duplicate pixel request");
                // save the four requested addresses before delaying their response
                foreach (saved_addr[b]) saved_addr[b] <= rd_addr_o[b];
                // vary the pixel delay from one through five countdown steps
                pixel_delay <= 1 + cycle%5;
            // a pixel response is pending so keep working down its delay
            end else if (pixel_delay > 0) begin
                // move one cycle closer to returning the pixels
                pixel_delay <= pixel_delay - 1;
                // the pixel delay expires on this edge
                if (pixel_delay == 1) begin
                    // visit all four banks for this address
                    for (int bank = 0; bank < 4; bank++) begin
                        // reconstruct the channel part of a known pixel pattern from the bank address
                        rd_data_i[bank] <= 8'(36*(int'(saved_addr[bank])/9)
                            // add the row part using the bank's row parity
                            + 6*(2*((int'(saved_addr[bank])%9)/3)+bank/2)
                            // add the column part using the bank's column parity
                            + 2*(int'(saved_addr[bank])%3)+bank%2);
                    end
                    // present all four returned pixel bytes together
                    rd_valid_i <= 1;
                end
            end
            // drop the fake weight response after the operand stage accepts it
            if (weight_valid_i && weight_ready_o) weight_valid_i <= 0;
            // accept the operand stage's weight request
            if (weight_req_valid_o && weight_req_ready_i) begin
                // save the expected signed weight for this particular tap
                saved_weight <= 8'(weight_for(weight_index_o));
                // use a different delay pattern so weights and pixels can arrive in either order
                weight_delay <= 6 - cycle%5;
            // a weight response is still waiting on its timer
            end else if (weight_delay > 0) begin
                // advance the delayed weight response by one cycle
                weight_delay <= weight_delay - 1;
                // when the delay ends, present the saved weight and hold valid until accepted
                if (weight_delay == 1) begin weight_i <= saved_weight; weight_valid_i <= 1; end
            end
        end
    end

    // drive and check one input channel and kernel position
    task automatic send_tap(input int ic, ky, kx);
        // count wait cycles so a missing response becomes a test failure
        int guard;
        // wait for the falling edge so stimulus changes are away from register updates
        @(negedge clk_i);
        // build this tap's coordinates with explicit field width casts
        index_i = '0; index_i.ic = 2'(ic); index_i.ky = 3'(ky); index_i.kx = 3'(kx);
        // also vary the output filter so weight selection gets exercised
        index_i.oc = 2'(kx%3);
        // only the very first tap starts a new reduction
        first_i = ic == 0 && ky == 0 && kx == 0;
        // the last tap is the final kernel position of the third input channel
        last_i = ic == 2 && ky == 4 && kx == 4;
        // offer the tap and keep it available until accepted
        tap_valid_i = 1;
        // wait for a rising edge where the operand stage accepts our valid tap
        do @(posedge clk_i); while (!tap_ready_o);
        // remove the request after acceptance
        @(negedge clk_i); tap_valid_i = 0;
        // start counting how long this tap waits for its operands
        guard = 0;
        // allow delays but stop waiting after fifty cycles
        while (!out_valid_o && guard < 50) begin @(negedge clk_i); guard++; end
        // fail if the complete operand bundle never appears
        if (!out_valid_o) $fatal(1, "Operand timeout");
        // hold output ready low for three cycles while checking the offered bundle
        repeat (3) begin
            // the output metadata must still belong to our tap and have no error
            if (index_o !== index_i || first_o !== first_i || last_o !== last_i || error_o)
                // stop the test here if metadata mismatch
                $fatal(1, "Metadata mismatch");
            // check each spatial lane independently
            for (int lane = 0; lane < 4; lane++)
                // calculate the expected pixel directly from channel, row and column
                if (act_o[lane] !== 8'(36*ic+6*(ky+lane/2)+kx+lane%2))
                    // stop the test here if pixel route mismatch
                    $fatal(1, "Pixel route mismatch");
            // the output weight must match the original tap coordinates
            if (weight_o !== 8'(weight_for(index_i))) $fatal(1, "Weight mismatch");
            // waiting on the output must not clear the accumulators again
            if (clear_o) $fatal(1, "Clear repeated during output stall");
            // wait for the falling edge so stimulus changes are away from register updates
            @(negedge clk_i);
        end
        // allow the held operand bundle to be consumed on the next rising edge
        out_ready_i = 1;
        // lower ready after that acceptance so the next test starts stalled
        @(negedge clk_i); out_ready_i = 0;
    endtask

    // run this test sequence once when simulation starts
    initial begin
        // start the test with defined coordinates
        index_i = '0;
        // hold reset through two clock cycles then release it on a falling edge
        repeat (2) @(negedge clk_i); rst_ni = 1;
        // visit all three input channels
        for (int ic = 0; ic < 3; ic++)
            // visit all five kernel rows in each input channel
            for (int ky = 0; ky < 5; ky++)
                // visit all five kernel columns for seventy five tested taps in total
                for (int kx = 0; kx < 5; kx++) send_tap(ic, ky, kx);
        // the full reduction must have exactly one initial clear
        if (clears != 1) $fatal(1, "Expected one clear");
        // print the checked result so we can see it in the simulation log
        $display("tb_acc_operand_stage: PASS 75 routed taps with independent response delays and output stalls");
        // end the simulation after all checks passed
        $finish;
    end
    // fail the simulation if a handshake gets stuck for too long
    initial begin #100000; $fatal(1, "Timeout"); end
endmodule

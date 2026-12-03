// quiz review comments based on top-implementation commit 848f99b
// quiz idea: compare every accepted scheduler tap with a separate expected coordinate sequence
// the fake loader and consumer insert stalls so we can prove the counters hold
// conv1 needs ten thousand eight hundred taps and conv2 needs three thousand six hundred

// define this self checking testbench
module tb_acc_conv_schedule;
    // use the shared accelerator types and dimensions
    import accelerator_pkg::*;
    // use the local accelerator coordinate type and constants
    import acc_pkg::*;
    // start the clock low with reset asserted and no layer request
    logic clk_i = 0, rst_ni = 0, start_i = 0, layer2_i = 0;
    // wire the tile handshake and hold simulated acceptance and completion low initially
    logic tile_valid_o, tile_ready_i = 0, tile_loaded_i = 0;
    // wire tap acceptance and the downstream result completion pulse
    logic tap_valid_o, tap_ready_i = 0, result_done_i = 0;
    // observe all scheduler coordinates as one packed struct
    conv_index_t index_o;
    // observe reduction boundary flags and layer completion
    logic first_o, last_o, done_o;
    // flip the test clock every five time units so a full period is ten
    always #5 clk_i = ~clk_i;
    // connect the scheduler ports to testbench signals with matching names
    acc_conv_schedule dut (.*);

    // run one whole layer with local task variables that are separate per call
    task automatic run_layer(input bit layer2);
        // count accepted taps and tiles and model loading and result delays
        int count, tiles, tick, load_wait, result_wait;
        // calculate the expected geometry and tap total for this layer
        int pmax, channels, expected_count;
        // keep a reference index and the index seen before a stall
        conv_index_t expected, held;
        // remember whether the previous edge stalled a tile or tap request
        bit tile_stalled, tap_stalled;
        // use four tile positions per side for conv2 or twelve for conv1
        pmax = layer2 ? P2_W : P1_W;
        // use three input channels for conv2 or one for conv1
        channels = layer2 ? C1_OC : IMG_C;
        // multiply tiles, filters, input channels and kernel positions for the expected tap total
        expected_count = pmax*pmax*C1_OC*channels*C1_K*C1_K;
        // clear all counters and delay timers before this layer
        count = 0; tiles = 0; tick = 0; load_wait = 0; result_wait = 0;
        // the first expected tap has all zero coordinates and no previous stall
        expected = '0; tile_stalled = 0; tap_stalled = 0;
        // choose the layer and raise start away from the rising sampling edge
        @(negedge clk_i); layer2_i = layer2; start_i = 1;
        // keep checking until completion with a cycle limit to catch a stuck scheduler
        while (!done_o && tick < 100000) begin
            // wait for the falling edge so stimulus changes are away from register updates
            @(negedge clk_i);
            // only accept tile requests every fourth cycle to force backpressure
            tile_ready_i = tick%4 == 0;
            // stall one out of every three tap opportunities
            tap_ready_i = tick%3 != 0;
            // pulse patch completion on the final modeled loading cycle
            tile_loaded_i = load_wait == 1;
            // pulse result completion on the final modeled result wait
            result_done_i = result_wait == 1;
            // count down the patch loading delay
            if (load_wait > 0) load_wait--;
            // count down the downstream result delay
            if (result_wait > 0) result_wait--;
            // sample the request and handshake values at the rising edge
            @(posedge clk_i);
            // after a stall the current index must still match the saved one
            if ((tile_stalled || tap_stalled) && index_o !== held)
                // stop the test here if indices moved during stall
                $fatal(1, "Indices moved during stall");
            // count an accepted tile and model four cycles of loading
            if (tile_valid_o && tile_ready_i) begin tiles++; load_wait = 4; end
            // check a tap only when both sender and receiver accept the transfer
            if (tap_valid_o && tap_ready_i) begin
                // stop if any tile, filter, channel or kernel coordinate differs from the reference
                if (index_o !== expected) $fatal(1, "Coordinate mismatch at tap %0d", count);
                // check that only the first kernel position of channel zero marks a new reduction
                if (first_o !== (expected.ic == 0 && expected.ky == 0 && expected.kx == 0)) $fatal;
                // check that the final input channel and kernel position mark the reduction end
                if (last_o !== (int'(expected.ic) == channels-1 && expected.ky == 4 && expected.kx == 4)) $fatal;
                // count this accepted tap exactly once
                count++;
                // the reference visits kernel columns first
                if (expected.kx != 4) expected.kx++;
                else begin
                    // wrap the reference column after the fifth kernel column
                    expected.kx = 0;
                    // then advance the reference kernel row
                    if (expected.ky != 4) expected.ky++;
                    else begin
                        // wrap the reference row after the fifth kernel row
                        expected.ky = 0;
                        // then advance the reference input channel
                        if (int'(expected.ic) != channels-1) expected.ic++;
                        else begin
                            // restart channel zero and model five cycles to handle the completed reduction
                            expected.ic = 0; result_wait = 5;
                            // next filter reuses this tile until all three filters are done
                            if (expected.oc != 2) expected.oc++;
                            else begin
                                // the next tile starts with output filter zero
                                expected.oc = 0;
                                // advance the reference tile column
                                if (int'(expected.px) != pmax-1) expected.px++;
                                // wrap to the next tile row after its last column
                                else begin expected.px = 0; expected.py++; end
                            end
                        end
                    end
                end
            end
            // remember the current request payload for the next stall check
            held = index_o;
            // remember that a tile request was offered but not accepted
            tile_stalled = tile_valid_o && !tile_ready_i;
            // remember that a tap was offered but not accepted
            tap_stalled = tap_valid_o && !tap_ready_i;
            // advance the test's cycle counter
            tick++;
            // let nonblocking register updates settle before the next check
            #1;
        end
        // completion must have the right tap total and exactly one load per tile
        if (!done_o || count != expected_count || tiles != pmax*pmax)
            // stop the test here if layer counts wrong count=the checked value tiles=the checked value
            $fatal(1, "Layer counts wrong count=%0d tiles=%0d", count, tiles);
        // hold start high and prove layer done stays asserted for three more edges
        repeat (3) begin @(posedge clk_i); #1; if (!done_o) $fatal; end
        // lower start and ready signals so the scheduler can return to idle
        @(negedge clk_i); start_i = 0; tile_ready_i = 0; tap_ready_i = 0;
        // remove the modeled completion pulses
        tile_loaded_i = 0; result_done_i = 0;
        // wait through two falling edges before continuing
        repeat (2) @(negedge clk_i);
        // print the checked result so we can see it in the simulation log
        $display("layer %0d: %0d taps, %0d tiles", layer2+1, count, tiles);
    endtask

    // run this test sequence once when simulation starts
    initial begin
        // hold reset through two clock cycles then release it on a falling edge
        repeat (2) @(negedge clk_i); rst_ni = 1;
        // test both layers and then prove conv1 can run again
        run_layer(0); run_layer(1); run_layer(0);
        // print the checked result so we can see it in the simulation log
        $display("tb_acc_conv_schedule: PASS both layers, stalls and restart");
        // end the simulation after all checks passed
        $finish;
    end
endmodule

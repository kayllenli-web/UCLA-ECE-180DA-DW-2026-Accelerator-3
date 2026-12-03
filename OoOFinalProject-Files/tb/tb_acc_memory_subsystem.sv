// quiz review comments based on top-implementation commit 848f99b
// quiz idea: check patch bytes, cached data, delayed responses, error cases and reset recovery
// phase2_fixture supplies the connected blocks, memory patterns and helper tasks used below
// this test does not drive the new fully connected request or result write paths
// those paths need their own test evidence before claiming coverage here

// define this self checking testbench
module tb_acc_memory_subsystem;
    // pull in the shared test wiring, fake external memory and helper tasks
    `include "phase2_fixture.svh"
    // count each patch byte written into the tile scratchpad
    int writes = 0;
    // check every tile write at the edge that stores the byte
    always @(posedge clk) if (tile_wr) begin
        // temporary reference coordinates for the byte being checked
        int ic, u, v, addr, global_addr;
        // decode write order into channel, row and column within a six by six patch
        ic = writes/36; u = (writes%36)/6; v = writes%6;
        // independently calculate where this byte belongs inside its bank
        addr = 9*ic+3*(u/2)+v/2;
        // choose the reference source layout based on the tested layer
        global_addr = manual_layer2
            // conv2 reads channel first pooled features from memory b
            ? (ic*P1_H+2*int'(manual_index.py)+u)*P1_W+2*int'(manual_index.px)+v
            // conv1 reads the selected image with a two pixel stride between tile origins
            : int'(image_offset)+(2*int'(manual_index.py)+u)*IMG_W+2*int'(manual_index.px)+v;
        // verify the destination bank and its local address for this byte
        if (tile_bank !== 2'(2*(u%2)+v%2) || tile_addr !== 5'(addr)
            // also verify the byte matches the source pattern at the expected global address
            || tile_data !== (manual_layer2 ? feature_byte(global_addr) : image_byte(global_addr)))
            // stop the test here if patch byte mismatch at the checked value
            $fatal(1, "Patch byte mismatch at %0d", writes);
        // count the patch byte just checked
        writes++;
    end
    // request and check one patch at a chosen layer and tile position
    task automatic patch(input bit l2, input int py, px);
        // set the layer and tile coordinates before the next rising edge
        @(negedge clk); manual_layer2 = l2; manual_index.py = 4'(py); manual_index.px = 4'(px);
        // restart the byte counter and offer the patch request
        writes = 0; manual_tile = 1;
        // wait until the loader accepts the offered tile request
        do @(posedge clk); while (!tile_ready);
        // remove the request after the handshake
        @(negedge clk); manual_tile = 0;
        // wait for all patch bytes or an error completion
        while (!tile_loaded) @(negedge clk);
        // a good patch needs thirty six or one hundred eight checked writes with no error
        if (mem_error || writes != (l2 ? 108 : 36)) $fatal(1, "Tile load count");
        // continue on the falling edge away from the hardware sampling edge
        @(negedge clk);
    endtask
    // run this test sequence once when simulation starts
    initial begin
        // reset local accelerator state using the fixture helper
        reset_local();
        // load the source regions and have the helper check successful completion
        load_caches();
        // verify the exact number of external word reads for image, weights and parameters
        if (requests != IMG_PIXELS/4 + WGT_MEM_BYTES/4 + PARAM_WORDS) $fatal(1, "Source read count");
        // select the first shift parameter and let its combinational read settle
        param_addr = PARAM_ADDR_W'(PAR_SHIFT1); #1;
        // the fixture's known shift value must survive the source load
        if (param_data !== 2) $fatal(1, "Parameter cache mismatch");
        // check the first and last conv1 patches including the image boundary
        patch(0, 0, 0); patch(0, 11, 11);
        // request conv2 before any pooled features have been initialized
        @(negedge clk); manual_layer2 = 1; manual_index = '0; manual_tile = 1;
        // wait until the loader accepts the offered tile request
        do @(posedge clk); while (!tile_ready);
        // remove the request after the handshake
        @(negedge clk); manual_tile = 0;
        // wait for all patch bytes or an error completion
        while (!tile_loaded) @(negedge clk);
        // the loader must reject the unwritten feature source
        if (!mem_error) $fatal(1, "Uninitialized feature read was accepted");
        // continue on the falling edge away from the hardware sampling edge
        @(negedge clk);
        // seed known pooled features then check the first and last conv2 patches
        fill_features(); patch(1, 0, 0); patch(1, 3, 3);
        // read the final logical pooled conv1 feature
        @(negedge clk); feature_rd = 1; feature_manual_addr = ACT_A_ADDR_W'(P1_ELEMS-1);
        // wait for the edge and the registered read or error outputs to settle
        @(posedge clk); #1;
        // check the feature read valid and exact expected byte
        if (!feature_valid || feature_read !== feature_byte(P1_ELEMS-1)) $fatal(1, "Feature read");
        // stop requesting feature reads
        @(negedge clk); feature_rd = 0;
        // take manual control of weight requests and clear their coordinates
        manual_weight = 1; manual_weight_index = '0;
        // select the final conv2 filter and its final input channel
        manual_weight_index.oc = 2; manual_weight_index.ic = 2;
        // select the bottom right tap of that filter
        manual_weight_index.ky = 4; manual_weight_index.kx = 4;
        // offer the conv2 weight request
        manual_layer2 = 1; manual_weight_valid = 1;
        // wait for acceptance of the weight request
        do @(posedge clk); while (!wr_ready);
        // remove the request after it was accepted
        @(negedge clk); manual_weight_valid = 0;
        // hold weight ready low for three cycles and check that the buffered response stays correct
        repeat (3) begin
            // the last of two hundred twenty five conv2 weights must stay valid and correct
            if (!w_valid || w_error || w_data !== weight_byte(WGT_CONV2_BASE+224))
                // stop the test here if buffered weight mismatch
                $fatal(1, "Buffered weight mismatch");
            // continue on the falling edge away from the hardware sampling edge
            @(negedge clk);
        end
        // finally allow the held weight response to be consumed
        manual_weight_ready = 1;
        // stop manual weight consumption after its accepting edge
        @(negedge clk); manual_weight_ready = 0; manual_weight = 0;
        // try writing exactly one byte beyond feature memory b
        feature_manual_wr = 1; feature_manual_sel = MEM_ACT_B; feature_manual_addr = ACT_A_ADDR_W'(ACT_B_BYTES);
        // wait for the edge and the registered read or error outputs to settle
        @(posedge clk); #1;
        // the invalid feature write must raise an error
        if (!mem_error) $fatal(1, "Out of bounds feature write accepted");
        // remove the bad feature write request
        @(negedge clk); feature_manual_wr = 0;
        // inject an external read error and ask the helper to expect load failure
        fail_read = 1; load_caches(1); fail_read = 0;
        // load a bad parameter header and require rejection
        bad_magic = 1; load_caches(1); bad_magic = 0;
        // an offset of one byte is misaligned and must fail
        image_offset = 1; load_caches(1);
        // prove a valid reload and boundary patch work after the earlier failures
        image_offset = 0; load_caches(); patch(0, 11, 11);
        // keep the external response alive while resetting local state
        // start another load so we can interrupt an outstanding read
        @(negedge clk); load_valid = 1;
        // wait for the cache load request to be accepted
        do @(posedge clk); while (!load_ready);
        // remove the cache load request after acceptance
        @(negedge clk); load_valid = 0;
        // wait until the fake external server owes us a response
        while (!pending) @(negedge clk);
        // reset local accelerator state using the fixture helper
        reset_local();
        // wait while the loader drains the pre reset response
        while (!load_ready) @(negedge clk);
        // reset must invalidate cache readiness even after the old response drains
        if (loaded) $fatal(1, "Reset kept loaded state");
        // check that a new load and patch succeed after recovery
        load_caches(); patch(0, 0, 0);
        // print the checked result so we can see it in the simulation log
        $display("tb_acc_memory_subsystem: PASS loads, patches, features, errors and reset drain");
        // end the simulation after all checks passed
        $finish;
    end
endmodule

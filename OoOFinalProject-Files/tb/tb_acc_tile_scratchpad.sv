// quiz review comments based on top-implementation commit 848f99b
// quiz idea: give every stored byte a unique value so a wrong bank or address is easy to catch
// this test checks all one hundred twenty eight locations and read timing across reset
// falling edges drive stimulus and a short wait after rising edges lets register updates settle

// define this self checking testbench
module tb_acc_tile_scratchpad;
    // use the shared accelerator types and dimensions
    import accelerator_pkg::*;
    // start in reset with both memory enables off
    logic clk_i = 0, rst_ni = 0, wr_en_i = 0, rd_en_i = 0;
    // the test selects one of four write banks
    logic [1:0] wr_bank_i;
    // keep one write address and four independent read addresses
    logic [4:0] wr_addr_i, rd_addr_i [4];
    // drive one activation byte and observe four returned bank bytes
    act_t wr_data_i, rd_data_o [4];
    // observe when the registered read results are valid
    logic rd_valid_o;
    // flip the test clock every five time units so a full period is ten
    always #5 clk_i = ~clk_i;
    // connect the scratchpad ports to matching testbench signal names
    acc_tile_scratchpad dut (.*);

    // run this test sequence once when simulation starts
    initial begin
        // initialize all four read addresses
        foreach (rd_addr_i[b]) rd_addr_i[b] = '0;
        // wait through two falling edges before continuing
        repeat (2) @(negedge clk_i);
        // release the active low reset
        rst_ni = 1;
        // visit every address inside a bank
        for (int addr = 0; addr < 32; addr++) begin
            // visit all four banks for this address
            for (int bank = 0; bank < 4; bank++) begin
                // select this bank and address and enable its next clocked write
                wr_en_i = 1; wr_bank_i = 2'(bank); wr_addr_i = 5'(addr);
                // use a distinct byte for every bank and address so mixups are visible
                wr_data_i = 8'(bank*32+addr);
                // wait for the falling edge so stimulus changes are away from register updates
                @(negedge clk_i);
            end
        end
        // stop writing before the read checks begin
        wr_en_i = 0;
        // visit every address inside a bank
        for (int addr = 0; addr < 32; addr++) begin
            // request registered reads from all four banks
            rd_en_i = 1;
            // give the banks different read addresses and wrap within thirty two entries
            for (int bank = 0; bank < 4; bank++) rd_addr_i[bank] = 5'((addr+bank)%32);
            // let nonblocking register updates settle before the next check
            #1;
            // the first read must not claim valid before a rising edge samples it
            if (addr == 0 && rd_valid_o) $fatal(1, "Read returned before clock");
            // wait for the sampling edge and then let the registered outputs update
            @(posedge clk_i); #1;
            // a requested read must produce valid after the clock edge
            if (!rd_valid_o) $fatal(1, "Missing read valid");
            // do the same read operation for all four banks
            for (int bank = 0; bank < 4; bank++)
                // compare each bank output with the unique byte written to that address
                if (rd_data_o[bank] !== 8'(bank*32+(addr+bank)%32))
                    // stop the test here if bank or address mismatch
                    $fatal(1, "Bank or address mismatch");
            // wait for the falling edge so stimulus changes are away from register updates
            @(negedge clk_i);
        end
        // stop issuing reads so we can check that read valid drops
        rd_en_i = 0;
        // wait for the sampling edge and then let the registered outputs update
        @(posedge clk_i); #1;
        // read valid must go low after an edge with read enable low
        if (rd_valid_o) $fatal(1, "Valid did not clear");
        // assert reset while requesting a read to test reset priority
        @(negedge clk_i); rst_ni = 0; rd_en_i = 1;
        // wait for the sampling edge and then let the registered outputs update
        @(posedge clk_i); #1;
        // reset must suppress the read valid flag
        if (rd_valid_o) $fatal(1, "Valid survived reset");
        // release reset on a falling edge
        @(negedge clk_i); rst_ni = 1;
        // wait for the sampling edge and then let the registered outputs update
        @(posedge clk_i); #1;
        // the previous address thirty one must still hold its data after reset
        if (!rd_valid_o || rd_data_o[0] !== 31) $fatal(1, "RAM lost contents on reset");
        // print the checked result so we can see it in the simulation log
        $display("tb_acc_tile_scratchpad: PASS all 128 locations and registered reads");
        // end the simulation after all checks passed
        $finish;
    end
endmodule

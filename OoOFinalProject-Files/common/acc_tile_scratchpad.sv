// quiz review comments based on top-implementation commit 848f99b
// quiz idea: keep a six by six patch per input channel close to the four mac lanes
// four banks let a two by two group read one byte from each bank in the same cycle
// the memory block just follows bank addresses while the loader and operand stage calculate their mapping
// reset clears read valid while stored bytes remain and the caller separates loading from computation

// acc_tile_scratchpad.sv -- four banks holding a 6 x 6 x cin input patch

// define this hardware block
module acc_tile_scratchpad (
    // use a rising edge clock and a synchronous active low reset
    input logic clk_i, rst_ni,
    // write one byte when this enable is high at the clock edge
    input logic wr_en_i,
    // two bits select one of the four banks
    input logic [1:0] wr_bank_i,
    // five bits select one of the thirty two addresses inside that bank
    input logic [4:0] wr_addr_i,
    // the byte to store is an unsigned eight bit activation
    input accelerator_pkg::act_t wr_data_i,
    // request a read from all four banks on the next rising edge
    input logic rd_en_i,
    // each bank gets its own five bit read address
    input logic [4:0] rd_addr_i [4],
    // tell the consumer the registered bank outputs contain a requested read
    output logic rd_valid_o,
    // return four activation bytes in bank order
    output accelerator_pkg::act_t rd_data_o [4]
);

    // four banks of thirty two bytes give us one hundred twenty eight bytes
    accelerator_pkg::act_t mem_q [4][32];

    // caller separates tile loading from compute
    // sequential logic saves register updates on the rising clock edge
    always_ff @(posedge clk_i) begin
        // allow a write only when reset is released and write enable is high
        if (rst_ni && wr_en_i)
            // save this byte at the selected bank and address
            mem_q[wr_bank_i][wr_addr_i] <= wr_data_i;
        // sample bank contents only when a read is requested outside reset
        if (rst_ni && rd_en_i)
            // do the same read operation for all four banks
            for (int bank = 0; bank < 4; bank++)
                // register this bank's byte so it becomes visible after the edge
                rd_data_o[bank] <= mem_q[bank][rd_addr_i[bank]];
    end

    // sequential logic saves register updates on the rising clock edge
    always_ff @(posedge clk_i) begin
        // clear read valid on reset while leaving the stored memory bytes alone
        if (!rst_ni) rd_valid_o <= 1'b0;
        // mark a read valid after the edge that samples read enable
        else rd_valid_o <= rd_en_i;
    end
endmodule

module tb_acc_job_controller;
    import accelerator_pkg::*;
    logic clk = 0, rst_n = 0, activate;
    logic [31:0] location, length, offset;
    logic load_valid, load_done, load_error;
    logic conv_start, conv_layer2, conv_done, conv_error;
    logic pool_start, pool_layer2, pool_done, pool_error;
    logic fc_start, fc_done, fc_error, busy, done, error;
    always #5 clk = ~clk;

    acc_job_controller dut (
        .clk_i(clk), .rst_ni(rst_n), .memory_location_i(location), .length_i(length),
        .image_offset_o(offset), .activate_i(activate),
        .load_valid_o(load_valid), .load_done_i(load_done), .load_error_i(load_error),
        .conv_start_o(conv_start), .conv_layer2_o(conv_layer2), .conv_done_i(conv_done), .conv_error_i(conv_error),
        .pool_start_o(pool_start), .pool_layer2_o(pool_layer2), .pool_done_i(pool_done), .pool_error_i(pool_error),
        .fc_start_o(fc_start), .fc_done_i(fc_done), .fc_error_i(fc_error),
        .busy_o(busy), .done_o(done), .error_o(error));

    task automatic tick; @(posedge clk); #1; endtask
    task automatic pulse(ref logic signal); signal = 1; tick(); signal = 0; endtask
    initial begin
        activate = 0; location = 0; length = 0; load_done = 0; load_error = 0;
        conv_done = 0; conv_error = 0; pool_done = 0; pool_error = 0; fc_done = 0; fc_error = 0;
        repeat (2) tick(); rst_n = 1; tick();
        location = 32'h400; length = IMG_PIXELS; activate = 1; tick();
        if (!load_valid || offset != 32'h400 || !busy) $fatal(1, "load start");
        repeat (3) begin tick(); if (!load_valid) $fatal(1, "load valid dropped early"); end
        pulse(load_done); if (!conv_start || conv_layer2) $fatal(1, "conv1 start");
        pulse(conv_done); if (!pool_start || pool_layer2) $fatal(1, "pool1 start");
        pulse(pool_done); if (!conv_start || !conv_layer2) $fatal(1, "conv2 start");
        pulse(conv_done); if (!pool_start || !pool_layer2) $fatal(1, "pool2 start");
        pulse(pool_done); if (!fc_start) $fatal(1, "fc start");
        pulse(fc_done); if (!done || error || busy) $fatal(1, "completion");
        repeat (3) begin tick(); if (!done || error) $fatal(1, "completion did not hold"); end
        activate = 0; tick(); if (done) $fatal(1, "done clear");
        location = 2; length = IMG_PIXELS; activate = 1; tick();
        if (!done || !error) $fatal(1, "invalid configuration");
        activate = 0; tick();
        // A loader error terminates the job without starting convolution.
        location = 0; length = IMG_PIXELS; activate = 1; tick();
        load_error = 1; load_done = 1; tick(); load_error = 0; load_done = 0;
        if (!done || !error || conv_start) $fatal(1, "load error handling");
        activate = 0; tick();
        $display("tb_acc_job_controller: PASS lifecycle and invalid configuration");
        $finish;
    end
endmodule

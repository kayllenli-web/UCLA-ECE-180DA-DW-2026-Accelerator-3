// accelerator_top.sv -- Structural wrapper for the complete accelerator
module accelerator_top #(
    parameter logic [31:0] IMG_BASE_ADDR = 32'h1000,
    parameter logic [31:0] WGT_BASE_ADDR = 32'h3000,
    parameter logic [31:0] PARAM_BASE_ADDR = 32'h4000
) (
    input logic clk_i,
    input logic rst_ni,
    csr_accelerator_if.accelerator csr,
    acc_load_if.client source
);
    import accelerator_pkg::*;
    import acc_pkg::*;
    logic load_valid, load_ready, load_done, memory_error, loaded;
    logic [31:0] image_offset;
    logic conv_start, conv_layer2, conv_done, conv_error;
    logic pool_start, pool_layer2, pool_done, pool_error;
    logic fc_start, fc_done, fc_engine_done, fc_error, busy;

    logic tile_valid, tile_ready, tile_loaded, tile_wr;
    logic [1:0] tile_bank;
    logic [4:0] tile_addr;
    act_t tile_data;
    logic tap_valid, tap_ready, first, last, schedule_done;
    conv_index_t schedule_index;

    logic pixel_rd_en, pixel_rd_valid;
    logic [4:0] pixel_rd_addr [LANES];
    act_t pixel_rd_data [LANES];
    logic weight_req, weight_ready, weight_valid, weight_ready_from_operand, weight_error;
    conv_index_t weight_index;
    logic weight_layer2;
    wgt_t weight_data;
    logic pe_clear, pe_out_valid, pe_out_last, pe_out_error;
    act_t pe_operands [LANES];
    wgt_t pe_weight;
    conv_index_t pe_index;
    sum_t pe_sums [LANES];

    logic result_valid, result_ready, conv1_result_ready, conv2_result_ready;
    conv_index_t result_index;
    sum_t result_sums [LANES];
    logic conv1_feature_valid, conv1_feature_ready, conv1_done, conv1_error;
    mem_sel_e conv1_feature_sel;
    logic [ACT_A_ADDR_W-1:0] conv1_feature_addr;
    act_t conv1_feature_data;
    logic conv2_feature_valid, conv2_feature_ready, conv2_done, conv2_error, conv2_flush_done;
    mem_sel_e conv2_feature_sel;
    logic [ACT_A_ADDR_W-1:0] conv2_feature_addr;
    act_t conv2_feature_data;
    logic feature_valid, feature_ready;
    mem_sel_e feature_sel;
    logic [ACT_A_ADDR_W-1:0] feature_addr;
    act_t feature_data;

    logic fc_req, fc_req_ready, fc_rsp_valid, fc_rsp_ready, fc_rsp_error;
    logic [$clog2(FC_O)-1:0] fc_class;
    logic [$clog2(FLAT)-1:0] fc_input;
    act_t fc_activation;
    wgt_t fc_weight;
    logic [PARAM_ADDR_W-1:0] param_addr, param_aux_addr, fc_bias_addr;
    logic [31:0] param_data, param_aux_data;
    logic fc_logit_valid, fc_logit_ready;
    logic [$clog2(FC_O)-1:0] fc_logit_class, prediction;
    acc_t fc_logit;
    logic result_wr_valid, result_wr_ready;
    logic [RES_ADDR_W-1:0] result_wr_addr;
    logic [31:0] result_wr_data;

    assign feature_valid = (conv_layer2 || pool_layer2) ? conv2_feature_valid : conv1_feature_valid;
    assign feature_sel = (conv_layer2 || pool_layer2) ? conv2_feature_sel : conv1_feature_sel;
    assign feature_addr = (conv_layer2 || pool_layer2) ? conv2_feature_addr : conv1_feature_addr;
    assign feature_data = (conv_layer2 || pool_layer2) ? conv2_feature_data : conv1_feature_data;
    assign conv1_feature_ready = feature_ready && !conv_layer2 && !pool_layer2;
    assign conv2_feature_ready = feature_ready && (conv_layer2 || pool_layer2);
    assign result_ready = conv_layer2 ? conv2_result_ready : conv1_result_ready;
    assign conv_done = schedule_done;
    assign conv_error = pe_out_error || memory_error || (conv_layer2 ? conv2_error : conv1_error);
    assign pool_done = pool_layer2 ? conv2_flush_done : pool_start;
    assign pool_error = pool_layer2 && (conv2_error || memory_error);
    assign param_addr = fc_start ? fc_bias_addr : PARAM_ADDR_W'(conv_layer2 ? PAR_SHIFT2 : PAR_SHIFT1);
    assign param_aux_addr = PARAM_ADDR_W'(conv_layer2 ? PAR_CONV2_B : PAR_CONV1_B) + PARAM_ADDR_W'(result_index.oc);

    acc_job_controller controller (
        .clk_i(clk_i), .rst_ni(rst_ni), .activate_i(csr.activate),
        .memory_location_i(csr.memory_location), .length_i(csr.length), .image_offset_o(image_offset),
        .load_valid_o(load_valid), .load_done_i(load_done), .load_error_i(memory_error),
        .conv_start_o(conv_start), .conv_layer2_o(conv_layer2), .conv_done_i(conv_done), .conv_error_i(conv_error),
        .pool_start_o(pool_start), .pool_layer2_o(pool_layer2), .pool_done_i(pool_done), .pool_error_i(pool_error),
        .fc_start_o(fc_start), .fc_done_i(fc_done), .fc_error_i(fc_error),
        .busy_o(busy), .done_o(csr.done), .error_o(csr.error)
    );

    acc_memory_subsystem memory (
        .clk_i(clk_i), .rst_ni(rst_ni), .source(source),
        .load_valid_i(load_valid), .load_ready_o(load_ready),
        .img_base_i(IMG_BASE_ADDR), .wgt_base_i(WGT_BASE_ADDR), .param_base_i(PARAM_BASE_ADDR), .image_offset_i(image_offset),
        .load_done_o(load_done), .loaded_o(loaded), .error_o(memory_error),
        .tile_valid_i(tile_valid), .tile_ready_o(tile_ready), .tile_index_i(schedule_index), .tile_layer2_i(conv_layer2),
        .tile_loaded_o(tile_loaded), .tile_wr_en_o(tile_wr), .tile_wr_bank_o(tile_bank), .tile_wr_addr_o(tile_addr), .tile_wr_data_o(tile_data),
        .weight_req_valid_i(weight_req), .weight_req_ready_o(weight_ready), .weight_index_i(weight_index), .weight_layer2_i(weight_layer2),
        .weight_valid_o(weight_valid), .weight_ready_i(weight_ready_from_operand), .weight_o(weight_data), .weight_error_o(weight_error),
        .feature_wr_valid_i(feature_valid), .feature_wr_ready_o(feature_ready), .feature_wr_sel_i(feature_sel),
        .feature_wr_addr_i(feature_addr), .feature_wr_data_i(feature_data),
        .feature_rd_en_i(1'b0), .feature_rd_sel_i(MEM_ACT_B), .feature_rd_addr_i('0), .feature_rd_valid_o(), .feature_rd_data_o(),
        .fc_req_valid_i(fc_req), .fc_req_ready_o(fc_req_ready), .fc_class_i(fc_class), .fc_input_i(fc_input),
        .fc_rsp_valid_o(fc_rsp_valid), .fc_rsp_ready_i(fc_rsp_ready), .fc_activation_o(fc_activation), .fc_weight_o(fc_weight), .fc_error_o(fc_rsp_error),
        .param_addr_i(param_addr), .param_data_o(param_data), .param_aux_addr_i(param_aux_addr), .param_aux_data_o(param_aux_data),
        .result_wr_valid_i(result_wr_valid), .result_wr_ready_o(result_wr_ready), .result_wr_addr_i(result_wr_addr), .result_wr_data_i(result_wr_data)
    );

    acc_conv_schedule scheduler (
        .clk_i(clk_i), .rst_ni(rst_ni), .start_i(conv_start), .layer2_i(conv_layer2),
        .tile_valid_o(tile_valid), .tile_ready_i(tile_ready), .tile_loaded_i(tile_loaded),
        .tap_valid_o(tap_valid), .tap_ready_i(tap_ready), .result_done_i(conv_layer2 ? conv2_done : conv1_done),
        .index_o(schedule_index), .first_o(first), .last_o(last), .done_o(schedule_done)
    );
    acc_tile_scratchpad scratchpad (
        .clk_i(clk_i), .rst_ni(rst_ni), .wr_en_i(tile_wr), .wr_bank_i(tile_bank), .wr_addr_i(tile_addr), .wr_data_i(tile_data),
        .rd_en_i(pixel_rd_en), .rd_addr_i(pixel_rd_addr), .rd_valid_o(pixel_rd_valid), .rd_data_o(pixel_rd_data)
    );
    acc_operand_stage operands (
        .clk_i(clk_i), .rst_ni(rst_ni), .tap_valid_i(tap_valid), .tap_ready_o(tap_ready),
        .index_i(schedule_index), .layer2_i(conv_layer2), .first_i(first), .last_i(last),
        .rd_en_o(pixel_rd_en), .rd_addr_o(pixel_rd_addr), .rd_valid_i(pixel_rd_valid), .rd_data_i(pixel_rd_data),
        .weight_req_valid_o(weight_req), .weight_req_ready_i(weight_ready), .weight_index_o(weight_index), .weight_layer2_o(weight_layer2),
        .weight_valid_i(weight_valid), .weight_ready_o(weight_ready_from_operand), .weight_i(weight_data), .weight_error_i(weight_error),
        .clear_o(pe_clear), .out_valid_o(pe_out_valid), .out_ready_i(1'b1), .act_o(pe_operands), .weight_o(pe_weight),
        .index_o(pe_index), .first_o(), .last_o(pe_out_last), .error_o(pe_out_error)
    );
    acc_pe_array pe (
        .clk_i(clk_i), .rst_ni(rst_ni), .clear_i(pe_clear), .issue_i(pe_out_valid && !pe_out_error),
        .lane_en_i('1), .act_i(pe_operands), .wgt_i(pe_weight), .sum_o(pe_sums)
    );
    acc_conv_result_link result_link (
        .clk_i(clk_i), .rst_ni(rst_ni), .issue_last_i(pe_out_valid && pe_out_last && !pe_out_error),
        .issue_index_i(pe_index), .sums_i(pe_sums), .result_valid_o(result_valid), .result_ready_i(result_ready),
        .result_index_o(result_index), .result_sums_o(result_sums)
    );
    acc_conv1_writeback conv1_writeback (
        .clk_i(clk_i), .rst_ni(rst_ni), .result_valid_i(result_valid && !conv_layer2), .result_ready_o(conv1_result_ready),
        .index_i(result_index), .sums_i(result_sums), .bias_i(acc_t'($signed(param_aux_data))), .shift_i(param_data[5:0]),
        .feature_valid_o(conv1_feature_valid), .feature_ready_i(conv1_feature_ready), .feature_sel_o(conv1_feature_sel),
        .feature_addr_o(conv1_feature_addr), .feature_data_o(conv1_feature_data), .done_o(conv1_done), .error_o(conv1_error)
    );
    acc_conv2_writeback conv2_writeback (
        .clk_i(clk_i), .rst_ni(rst_ni), .result_valid_i(result_valid && conv_layer2), .result_ready_o(conv2_result_ready),
        .index_i(result_index), .sums_i(result_sums), .bias_i(acc_t'($signed(param_aux_data))), .shift_i(param_data[5:0]),
        .flush_i(pool_start && pool_layer2), .flush_done_o(conv2_flush_done),
        .feature_valid_o(conv2_feature_valid), .feature_ready_i(conv2_feature_ready), .feature_sel_o(conv2_feature_sel),
        .feature_addr_o(conv2_feature_addr), .feature_data_o(conv2_feature_data), .done_o(conv2_done), .error_o(conv2_error)
    );
    acc_fc_engine fc (
        .clk_i(clk_i), .rst_ni(rst_ni), .start_i(fc_start),
        .fc_req_valid_o(fc_req), .fc_req_ready_i(fc_req_ready), .fc_class_o(fc_class), .fc_input_o(fc_input),
        .fc_rsp_valid_i(fc_rsp_valid), .fc_rsp_ready_o(fc_rsp_ready), .fc_activation_i(fc_activation), .fc_weight_i(fc_weight),
        .fc_error_i(fc_rsp_error), .bias_addr_o(fc_bias_addr), .bias_i(param_data),
        .logit_valid_o(fc_logit_valid), .logit_ready_i(fc_logit_ready), .logit_class_o(fc_logit_class), .logit_o(fc_logit),
        .prediction_o(prediction), .done_o(fc_engine_done), .error_o(fc_error)
    );
    acc_result_store results (
        .clk_i(clk_i), .rst_ni(rst_ni), .start_i(fc_start), .fc_done_i(fc_engine_done), .fc_error_i(fc_error),
        .logit_valid_i(fc_logit_valid), .logit_ready_o(fc_logit_ready), .logit_class_i(fc_logit_class), .logit_i(fc_logit),
        .prediction_i(prediction), .result_valid_o(result_wr_valid), .result_ready_i(result_wr_ready),
        .result_addr_o(result_wr_addr), .result_data_o(result_wr_data), .done_o(fc_done), .error_o()
    );
endmodule

// quiz review comments based on top-implementation commit 848f99b
// quiz idea: fetch external words once then serve patch and weight requests from local storage
// this is top-implementation at commit 848f99b and it uses acc_load_if
// this branch also adds fully connected operand reads, a second parameter port and local result writes
// learn those additions as integration context and describe ownership based on what you actually wrote
// the controller must sequence clients and capture error pulses because this block does not own the full job
// a new load does not gate on a pending fully connected response so the controller must avoid that overlap

// local caches with one outstanding external word read
// define this hardware block
module acc_memory_subsystem
    // use the shared accelerator types and dimensions
    import accelerator_pkg::*;
    // use the local accelerator coordinate type and constants
    import acc_pkg::conv_index_t;
(
    // use a rising edge clock and a synchronous active low reset
    input logic clk_i, rst_ni,
    // this branch uses the accelerator load interface to request external memory words
    acc_load_if.client source,
    // the controller is offering a new cache load
    input logic load_valid_i,
    // tell the controller when we can accept that load
    output logic load_ready_o,
    // external base addresses plus the selected image's byte offset
    input logic [31:0] img_base_i, wgt_base_i, param_base_i, image_offset_i,
    // done and error are pulses while loaded stays high after a successful load
    output logic load_done_o, loaded_o, error_o,
    // a patch request is available
    input logic tile_valid_i,
    // we can accept a patch request
    output logic tile_ready_o,
    // the requested tile coordinates tell us where its patch starts
    input conv_index_t tile_index_i,
    // select image data for conv1 or pooled features for conv2
    input logic tile_layer2_i,
    // pulse when the patch request finishes and check error too
    output logic tile_loaded_o,
    // write the current patch byte into the local four bank scratchpad
    output logic tile_wr_en_o,
    // choose one of the four local tile banks
    output logic [1:0] tile_wr_bank_o,
    // choose an entry inside that tile bank
    output logic [4:0] tile_wr_addr_o,
    // send the byte we captured during the tile read state
    output act_t tile_wr_data_o,
    // the operand stage is requesting a weight
    input logic weight_req_valid_i,
    // we can accept a new weight request
    output logic weight_req_ready_o,
    // filter, input channel and kernel position select the weight
    input conv_index_t weight_index_i,
    // choose the conv1 or conv2 weight region
    input logic weight_layer2_i,
    // the buffered weight response is available
    output logic weight_valid_o,
    // the operand stage can consume the buffered weight
    input logic weight_ready_i,
    // all four lanes use this same saved signed weight
    output wgt_t weight_o,
    // flag an invalid weight coordinate or address
    output logic weight_error_o,
    // a new intermediate feature byte is ready to store
    input logic feature_wr_valid_i,
    // we can accept the feature write without overlapping a patch load
    output logic feature_wr_ready_o,
    // select feature memory a or b for this write
    input mem_sel_e feature_wr_sel_i,
    // the byte address uses the larger feature memory's width
    input logic [ACT_A_ADDR_W-1:0] feature_wr_addr_i,
    // the feature byte to store
    input act_t feature_wr_data_i,
    // request a registered feature read when the loader is idle
    input logic feature_rd_en_i,
    // select feature memory a or b for this read
    input mem_sel_e feature_rd_sel_i,
    // the feature byte address to read
    input logic [ACT_A_ADDR_W-1:0] feature_rd_addr_i,
    // pulse when a valid feature read has returned
    output logic feature_rd_valid_o,
    // the registered byte from feature memory
    output act_t feature_rd_data_o,
    // the fully connected controller requests one activation and weight pair
    input logic fc_req_valid_i,
    // the fully connected response slot can accept another request
    output logic fc_req_ready_o,
    // select one of the ten output classes using enough bits for its index
    input logic [$clog2(FC_O)-1:0] fc_class_i,
    // select one of the forty eight flattened input activations
    input logic [$clog2(FLAT)-1:0] fc_input_i,
    // a fully connected operand response is waiting to be consumed
    output logic fc_rsp_valid_o,
    // the fully connected consumer is ready for the response
    input logic fc_rsp_ready_i,
    // return the selected pooled feature as an unsigned byte
    output act_t fc_activation_o,
    // return the corresponding signed fully connected weight
    output wgt_t fc_weight_o,
    // flag an invalid fully connected request or unwritten activation
    output logic fc_error_o,
    // select a parameter word such as a shift or bias
    input logic [PARAM_ADDR_W-1:0] param_addr_i,
    // return that parameter through the first combinational read port
    output logic [31:0] param_data_o
    // the new second parameter address can select another word independently
    ,input logic [PARAM_ADDR_W-1:0] param_aux_addr_i,
    // return the second parameter word without sharing the first address
    output logic [31:0] param_aux_data_o,
    // the controller has a result word to save
    input logic result_wr_valid_i,
    // we can accept a result write in this cycle
    output logic result_wr_ready_o,
    // select the local result word to update
    input logic [RES_ADDR_W-1:0] result_wr_addr_i,
    // the full thirty two bit result word to store
    input logic [31:0] result_wr_data_i
);
    // loader states cover starting, sending, waiting and discarding an old response
    typedef enum logic [2:0] {IDLE, REQUEST, RESPONSE, DRAIN} load_e;
    // a separate state machine copies one patch byte through read and write steps
    typedef enum logic [1:0] {T_IDLE, T_READ, T_WRITE, T_DONE} tile_e;
    // the current external loader state
    load_e load_q;
    // the current patch copy state
    tile_e tile_q;
    // cache the image bytes locally
    act_t img_q [IMG_MEM_BYTES];
    // cache signed weights locally
    wgt_t wgt_q [WGT_MEM_BYTES];
    // store thirty two bit parameter words and local result words
    logic [31:0] param_q [PARAM_WORDS], res_q [RES_WORDS];
    // local feature memories hold intermediate activation bytes
    act_t a_q [ACT_A_BYTES], b_q [ACT_B_BYTES];
    // one bit per feature a byte tells us whether it has been written
    logic [ACT_A_BYTES-1:0] a_valid_q;
    // one bit per feature b byte prevents using stale pooled features
    logic [ACT_B_BYTES-1:0] b_valid_q;
    // save the accepted addresses so requests stay stable while memory stalls
    logic [31:0] img_base_q, wgt_base_q, param_base_q, offset_q;
    // zero means image, one means weights and two means parameters
    logic [1:0] region_q;
    // track the external word number and the byte number inside the current patch
    int unsigned word_q, patch_q;
    // save the tile request while we copy its bytes
    conv_index_t tile_index_q;
    // save which feature source this patch uses
    logic tile_layer2_q;
    // hold one byte between the tile read and tile write states
    act_t patch_data_q;
    // temporary address calculations for the patch and convolution weight
    int unsigned patch_u, patch_v, patch_ic, patch_addr, weight_addr;
    // calculate how many words to load and which fully connected weight to read
    int unsigned limit_words, fc_weight_addr;
    // combinational flags collect invalid addresses or missing data
    logic feature_bad, patch_bad, weight_bad, fc_bad;

    // a load can start when the loader and tile copier are idle and no convolution weight is pending
    assign load_ready_o = rst_ni && load_q == IDLE && tile_q == T_IDLE && !weight_valid_o;
    // accept a patch only after loading succeeded and no new load takes priority
    assign tile_ready_o = rst_ni && loaded_o && load_q == IDLE && tile_q == T_IDLE && !load_valid_i;
    // the tile scratchpad writes only during the write phase
    assign tile_wr_en_o = rst_ni && tile_q == T_WRITE;
    // row and column parity pick the destination bank
    assign tile_wr_bank_o = 2'(2*(patch_u%2) + patch_v%2);
    // pack each channel's nine bytes per bank into consecutive addresses
    assign tile_wr_addr_o = 5'(9*patch_ic + 3*(patch_u/2) + patch_v/2);
    // drive the tile write from the byte saved on the previous read edge
    assign tile_wr_data_o = patch_data_q;
    // accept when the weight slot is empty or its previous response is being consumed
    assign weight_req_ready_o = rst_ni && loaded_o && load_q == IDLE && !load_valid_i && (!weight_valid_o || weight_ready_i);
    // block feature writes while loading or starting a patch copy
    assign feature_wr_ready_o = rst_ni && load_q == IDLE && tile_q == T_IDLE && !load_valid_i && !tile_valid_i;
    // only serve fully connected requests from successfully loaded caches
    assign fc_req_ready_o = rst_ni && loaded_o && load_q == IDLE && !load_valid_i
        // the response slot must be empty or consumed on this edge
        && (!fc_rsp_valid_o || fc_rsp_ready_i);
    // read a parameter combinationally and return zero before caches are loaded
    assign param_data_o = loaded_o ? param_q[param_addr_i] : '0;
    // the second parameter port reads independently with the same loaded gate
    assign param_aux_data_o = loaded_o ? param_q[param_aux_addr_i] : '0;
    // accept local result writes when no load or patch copy is active
    assign result_wr_ready_o = rst_ni && load_q == IDLE && tile_q == T_IDLE && !load_valid_i;

    // combinational logic recalculates these values when its inputs change
    always_comb begin
        // keep the external read request valid until the server accepts it
        source.request_valid = rst_ni && load_q == REQUEST;
        // the loader only issues reads on this external interface
        source.write = 0;
        // byte enables are ignored for these reads
        source.byte_enable = '0;
        // there is no store payload for the loader's read requests
        source.write_data = '0;
        // give the address a default before choosing its source region
        source.address = '0;
        // select the source region currently being loaded
        case (region_q)
            // image reads include the selected image offset and advance four bytes per word
            0: source.address = img_base_q + offset_q + 4*word_q;
            // step through the cached weight region one word at a time
            1: source.address = wgt_base_q + 4*word_q;
            // step through the parameter words
            2: source.address = param_base_q + 4*word_q;
            // use a defined address for an unexpected region value
            default: source.address = '0;
        endcase
        // consume either the expected word or an old word being drained after reset
        source.response_ready = rst_ni && (load_q == RESPONSE || load_q == DRAIN);
        // select the source region currently being loaded
        case (region_q)
            // four pixels fit in one external word so the image takes one hundred ninety six reads
            0: limit_words = IMG_PIXELS/4;
            // load the full weight region including unused spacing between layers
            1: limit_words = WGT_MEM_BYTES/4;
            // each parameter already occupies one word
            default: limit_words = PARAM_WORDS;
        endcase
        // every thirty six patch bytes belong to one input channel
        patch_ic = patch_q / 36;
        // find the row inside this channel's six by six patch
        patch_u = (patch_q % 36) / 6;
        // find the column inside the six by six patch
        patch_v = patch_q % 6;
        // choose the global source address based on the layer
        patch_addr = tile_layer2_q
            // conv2 reads channel first pooled features with a patch origin two times the tile index
            ? (patch_ic*P1_H + 2*int'(tile_index_q.py)+patch_u)*P1_W + 2*int'(tile_index_q.px)+patch_v
            // conv1 reads the selected image and uses the same two pixel tile stride
            : offset_q + (2*int'(tile_index_q.py)+patch_u)*IMG_W + 2*int'(tile_index_q.px)+patch_v;
        // reject a source address outside the layer's allowed data region
        patch_bad = tile_layer2_q ? patch_addr >= P1_ELEMS : patch_addr >= IMG_MEM_BYTES;
        // an in range conv2 feature must also have been written
        if (tile_layer2_q && patch_addr < P1_ELEMS) patch_bad |= !b_valid_q[patch_addr];
        // start from the selected convolution layer's weight base
        weight_addr = (weight_layer2_i ? WGT_CONV2_BASE : WGT_CONV1_BASE)
            // flatten output filter, input channel, kernel row and kernel column into one byte address
            + ((int'(weight_index_i.oc)*(weight_layer2_i ? C1_OC : IMG_C)+int'(weight_index_i.ic))*C1_K+int'(weight_index_i.ky))*C1_K+int'(weight_index_i.kx);
        // reject an output filter or input channel beyond this layer's range
        weight_bad = int'(weight_index_i.oc) >= C1_OC || int'(weight_index_i.ic) >= (weight_layer2_i ? C1_OC : IMG_C)
            // also reject invalid kernel coordinates or an out of range weight address
            || int'(weight_index_i.ky) >= C1_K || int'(weight_index_i.kx) >= C1_K || weight_addr >= WGT_MEM_BYTES;
        // a feature write must select memory a with a valid address
        feature_bad = !((feature_wr_sel_i == MEM_ACT_A && int'(feature_wr_addr_i) < ACT_A_BYTES)
            // or select memory b with an address that fits its smaller capacity
            || (feature_wr_sel_i == MEM_ACT_B && int'(feature_wr_addr_i) < ACT_B_BYTES));
        // each class has forty eight weights stored together
        fc_weight_addr = WGT_FC_BASE + int'(fc_class_i)*FLAT + int'(fc_input_i);
        // reject class numbers beyond nine and flattened inputs beyond forty seven
        fc_bad = int'(fc_class_i) >= FC_O || int'(fc_input_i) >= FLAT
            // also reject a missing pooled feature or a weight address outside the cache
            || fc_weight_addr >= WGT_MEM_BYTES || !b_valid_q[ACT_B_ADDR_W'(fc_input_i)];
    end

    // sequential logic saves register updates on the rising clock edge
    always_ff @(posedge clk_i) begin
        // a low reset takes effect at this rising edge
        if (!rst_ni) begin
            // drain an accepted read before allowing another load
            // an accepted read is still owed a response so remember to discard it after reset
            if (load_q == RESPONSE || load_q == DRAIN) load_q <= DRAIN;
            // if no accepted read is pending we can return straight to idle
            else load_q <= IDLE;
            // cancel the local patch copy
            tile_q <= T_IDLE;
            // clear cache readiness and completion or error flags
            loaded_o <= 0; load_done_o <= 0; tile_loaded_o <= 0; error_o <= 0;
            // discard any buffered convolution weight response
            weight_valid_o <= 0; weight_error_o <= 0; weight_o <= '0;
            // clear the feature read response
            feature_rd_valid_o <= 0; feature_rd_data_o <= '0;
            // discard the fully connected response and its saved operands
            fc_rsp_valid_o <= 0; fc_activation_o <= '0; fc_weight_o <= '0; fc_error_o <= 0;
            // mark all features unwritten while leaving their data arrays untouched
            a_valid_q <= '0; b_valid_q <= '0;
            // clear the saved source addresses
            img_base_q <= '0; wgt_base_q <= '0; param_base_q <= '0; offset_q <= '0;
            // restart region and address counters
            region_q <= 0; word_q <= 0; patch_q <= 0;
            // clear the saved patch request and byte staging register
            tile_index_q <= '0; tile_layer2_q <= 0; patch_data_q <= '0;
        end else begin
            // default completion and error signals low so events below create one cycle pulses
            load_done_o <= 0; tile_loaded_o <= 0; error_o <= 0;
            // default feature read valid low unless a good read occurs this cycle
            feature_rd_valid_o <= 0;
            // free the convolution response slot when its consumer accepts it
            if (weight_valid_o && weight_ready_i) weight_valid_o <= 0;
            // free the fully connected response slot when its consumer accepts it
            if (fc_rsp_valid_o && fc_rsp_ready_i) fc_rsp_valid_o <= 0;
            // run the external word loader state machine
            case (load_q)
                // accept a new cache load only on the request handshake
                IDLE: if (load_valid_i && load_ready_o) begin
                    // the previous cache contents cannot count as a completed new load
                    loaded_o <= 0;
                    // mark all features unwritten while leaving their data arrays untouched
                    a_valid_q <= '0; b_valid_q <= '0;
                    // all three base addresses must be aligned to four byte words
                    if (img_base_i[1:0] != 0 || wgt_base_i[1:0] != 0 || param_base_i[1:0] != 0
                        // the image offset must be aligned and leave room for the entire image
                        || image_offset_i[1:0] != 0 || image_offset_i > IMG_MEM_BYTES-IMG_PIXELS
                        // use thirty three bits to catch an image range wrapping past the address space
                        || ({1'b0, img_base_i}+{1'b0, image_offset_i}+33'(IMG_PIXELS)) > 33'h100000000
                        // check the weight range for the same address wrap
                        || ({1'b0, wgt_base_i}+33'(WGT_MEM_BYTES)) > 33'h100000000
                        // check the parameter range too with an exclusive end address
                        || ({1'b0, param_base_i}+33'(4*PARAM_WORDS)) > 33'h100000000) begin
                        // finish this invalid load immediately and report the error
                        load_done_o <= 1; error_o <= 1;
                    end else begin
                        // save valid base addresses so they stay stable during requests
                        img_base_q <= img_base_i; wgt_base_q <= wgt_base_i; param_base_q <= param_base_i;
                        // save the selected image offset and start at the first image word
                        offset_q <= image_offset_i; region_q <= 0; word_q <= 0;
                        // begin presenting the next external read
                        load_q <= REQUEST;
                    end
                end
                // request valid is high here so ready means the read was accepted
                REQUEST: if (source.request_ready) load_q <= RESPONSE;
                // response ready is high here so capture this returned word
                RESPONSE: if (source.response_valid) begin
                    // stop the load if the external memory reports a failed read
                    if (source.error) begin
                        // end the failed load and pulse both completion and error
                        load_q <= IDLE; load_done_o <= 1; error_o <= 1;
                    end else begin
                        // select the source region currently being loaded
                        case (region_q)
                            // unpack the word into four image bytes with the lowest byte first
                            0: for (int n = 0; n < 4; n++) img_q[offset_q+4*word_q+32'(n)] <= source.read_data[8*n +: 8];
                            // unpack four signed weight bit patterns using the same byte order
                            1: for (int n = 0; n < 4; n++) wgt_q[4*word_q+32'(n)] <= source.read_data[8*n +: 8];
                            // store the parameter as one full word
                            2: param_q[word_q] <= source.read_data;
                            // an unexpected region writes no cache array
                            default: ;
                        endcase
                        // check whether this response finishes the current source region
                        if (word_q == limit_words-1) begin
                            // the next region starts at word zero
                            word_q <= 0;
                            // parameters are the last region so this finishes the full load
                            if (region_q == 2) begin
                                // return to idle and pulse completion
                                load_q <= IDLE; load_done_o <= 1;
                                // accept the loaded data only if its earlier header words match our format
                                if (param_q[PAR_MAGIC] == MAGIC && param_q[PAR_VERSION] == VERSION) loaded_o <= 1;
                                // report the failed check through the one cycle error pulse
                                else error_o <= 1;
                            // move from image to weights or weights to parameters
                            end else begin region_q <= region_q + 1'b1; load_q <= REQUEST; end
                        // more words remain so advance and issue another read
                        end else begin word_q <= word_q + 1; load_q <= REQUEST; end
                    end
                end
                // discard the old response without storing it then permit a fresh load
                DRAIN: if (source.response_valid) load_q <= IDLE;
                // recover an unexpected loader state to idle
                default: load_q <= IDLE;
            endcase

            // run the separate patch copy state machine
            case (tile_q)
                // accept a new tile request when the patch copier is free
                T_IDLE: if (tile_valid_i && tile_ready_o) begin
                    // check that the requested tile row fits this layer
                    if (int'(tile_index_i.py) >= (tile_layer2_i ? P2_H : P1_H)
                        // check the tile column too
                        || int'(tile_index_i.px) >= (tile_layer2_i ? P2_W : P1_W)) begin
                        // end the bad patch request with an error so the caller must check both signals
                        tile_loaded_o <= 1; error_o <= 1;
                    end else begin
                        // save the request while we copy all of its bytes
                        tile_index_q <= tile_index_i; tile_layer2_q <= tile_layer2_i;
                        // begin with the first byte of the patch
                        patch_q <= 0; tile_q <= T_READ;
                    end
                end
                // read a source byte into the staging register
                T_READ: begin
                    // abort if the byte is out of range or has not been written
                    if (patch_bad) begin tile_q <= T_IDLE; tile_loaded_o <= 1; error_o <= 1; end
                    else begin
                        // choose the pooled conv1 feature for conv2 or the image byte for conv1
                        patch_data_q <= tile_layer2_q ? b_q[patch_addr] : img_q[patch_addr];
                        // write this saved byte to the tile bank on the following edge
                        tile_q <= T_WRITE;
                    end
                end
                // the combinational tile write enable is high in this state
                T_WRITE: begin
                    // finish after one channel's thirty six bytes or three channels' one hundred eight
                    if (patch_q == (tile_layer2_q ? 108 : 36)-1) tile_q <= T_DONE;
                    // advance the patch byte and go back to read it
                    else begin patch_q <= patch_q + 1; tile_q <= T_READ; end
                end
                // pulse patch completion and free the tile copier
                T_DONE: begin tile_loaded_o <= 1; tile_q <= T_IDLE; end
                // recover an unexpected patch state to idle
                default: tile_q <= T_IDLE;
            endcase

            // accept one new convolution weight request
            if (weight_req_valid_i && weight_req_ready_o) begin
                // mark the buffered response valid and attach its error flag
                weight_valid_o <= 1; weight_error_o <= weight_bad;
                // return the requested weight or zero for a bad request
                weight_o <= weight_bad ? '0 : wgt_q[weight_addr];
            end
            // store a feature only when both sides accept the write
            if (feature_wr_valid_i && feature_wr_ready_o) begin
                // reject an invalid feature memory selection or address
                if (feature_bad) error_o <= 1;
                // a valid write selected feature memory a
                else if (feature_wr_sel_i == MEM_ACT_A) begin
                    // save the feature byte and mark this address initialized
                    a_q[feature_wr_addr_i] <= feature_wr_data_i; a_valid_q[feature_wr_addr_i] <= 1;
                end else begin
                    // save into the smaller b memory after the earlier bounds check
                    b_q[ACT_B_ADDR_W'(feature_wr_addr_i)] <= feature_wr_data_i; b_valid_q[ACT_B_ADDR_W'(feature_wr_addr_i)] <= 1;
                end
            end
            // serve a feature read only when the external loader is idle
            if (feature_rd_en_i && load_q == IDLE && !load_valid_i) begin
                // memory a reads need an in range address with a written value
                if (feature_rd_sel_i == MEM_ACT_A && int'(feature_rd_addr_i) < ACT_A_BYTES && a_valid_q[feature_rd_addr_i]) begin
                    // register the a byte and pulse response valid
                    feature_rd_data_o <= a_q[feature_rd_addr_i]; feature_rd_valid_o <= 1;
                // memory b reads use the smaller bounds and its own written flags
                end else if (feature_rd_sel_i == MEM_ACT_B && int'(feature_rd_addr_i) < ACT_B_BYTES && b_valid_q[ACT_B_ADDR_W'(feature_rd_addr_i)]) begin
                    // register the b byte and pulse response valid
                    feature_rd_data_o <= b_q[ACT_B_ADDR_W'(feature_rd_addr_i)]; feature_rd_valid_o <= 1;
                // reject the feature read instead of presenting invalid data
                end else error_o <= 1;
            end
            // accept one activation and weight request for the fully connected layer
            if (fc_req_valid_i && fc_req_ready_o) begin
                // hold this response valid until the fully connected consumer takes it
                fc_rsp_valid_o <= 1;
                // save the address or initialization error with the response
                fc_error_o <= fc_bad;
                // return the selected flattened pooled activation or zero on error
                fc_activation_o <= fc_bad ? '0 : b_q[ACT_B_ADDR_W'(fc_input_i)];
                // return the matching class weight or zero on error
                fc_weight_o <= fc_bad ? '0 : wgt_q[fc_weight_addr];
            end
            // save a result word on its handshake with no automatic clearing of other entries
            if (result_wr_valid_i && result_wr_ready_o) res_q[result_wr_addr_i] <= result_wr_data_i;
        end
    end
endmodule

// quiz review comments based on top-implementation commit 848f99b
// quiz idea: this state machine schedules one convolution layer
// the loop order is kernel column, kernel row, input channel, output filter, tile column, tile row
// one accepted tap updates four neighboring spatial sums using one shared weight
// q is saved register state and d is the next value calculated by combinational logic

// convolution request scheduler
// define this hardware block
module acc_conv_schedule
  // use the local accelerator coordinate type and constants
  import acc_pkg::*;
(
    // clock, active low reset, layer start and which convolution layer to run
    input logic clk_i, rst_ni, start_i, layer2_i,
    // tell the loader there is a patch request to accept
    output logic tile_valid_o,
    // ready accepts the request and loaded says the patch has actually arrived
    input logic tile_ready_i, tile_loaded_i,
    // offer the current kernel position to the operand stage
    output logic tap_valid_o,
    // ready accepts a tap and result done lets us move past a completed reduction
    input logic tap_ready_i, result_done_i,
    // send the saved tile, output channel, input channel and kernel coordinates
    output conv_index_t index_o,
    // mark the first and last tap and report when this layer finishes
    output logic first_o, last_o, done_o
);
  // use three bits to encode the six scheduler states
  typedef enum logic [2:0] {S_IDLE, S_TILE_REQ, S_TILE_WAIT,
                           // finish listing the issue, result wait and layer done states
                           S_ISSUE, S_RESULT, S_DONE} state_e;
  // q holds the current state and d is the state we will save next
  state_e state_q, state_d;
  // keep current and next versions of all six convolution coordinates
  conv_index_t index_q, index_d;
  // save the selected layer so changing the input later cannot change this run
  logic layer2_q, layer2_d;
  // four bits cover pooled tile positions zero through eleven
  logic [3:0] max_py, max_px;
  // two bits cover input channels zero through two
  logic [1:0] max_ic;
  // the final tile row is three for conv2 or eleven for conv1
  assign max_py = layer2_q ? 4'(accelerator_pkg::P2_H-1) : 4'(accelerator_pkg::P1_H-1);
  // the final tile column is three for conv2 or eleven for conv1
  assign max_px = layer2_q ? 4'(accelerator_pkg::P2_W-1) : 4'(accelerator_pkg::P1_W-1);
  // conv2 visits three input channels and conv1 visits one
  assign max_ic = layer2_q ? 2'(accelerator_pkg::C1_OC-1) : 2'(accelerator_pkg::IMG_C-1);
  // expose the saved index so it stays stable while this block waits
  assign index_o = index_q;
  // combinational logic recalculates these values when its inputs change
  always_comb begin
    // default to holding the current state unless a condition below changes it
    state_d = state_q;
    // default to holding every counter so stalls cannot skip a tap
    index_d = index_q;
    // keep the saved layer unless we accept a new start
    layer2_d = layer2_q;
    // only assert a tile request in the tile request state
    tile_valid_o = 1'b0;
    // only offer a tap in the issue state
    tap_valid_o = 1'b0;
    // only assert layer completion in the done state
    done_o = 1'b0;
    // the first tap starts at channel zero and the top left of the kernel
    first_o = (index_q.ic == 0 && index_q.ky == 0 && index_q.kx == 0);
    // the last tap is the final kernel position of the final input channel
    last_o = (index_q.ic == max_ic && index_q.ky == 3'(accelerator_pkg::C1_K-1) && index_q.kx == 3'(accelerator_pkg::C1_K-1));
    // choose the behavior for the current saved state
    case (state_q)
      // wait here until the controller asks us to run a layer
      S_IDLE: if (start_i) begin
        // start at the first tile and filter, save the layer and request its patch
        index_d = '0; layer2_d = layer2_i; state_d = S_TILE_REQ;
      end
      // keep asking for this patch until the loader accepts the request
      S_TILE_REQ: begin
        // the current tile coordinates are a valid request
        tile_valid_o = 1'b1;
        // the request is accepted on this edge since valid is already high
        if (tile_ready_i) state_d = S_TILE_WAIT;
      end
      // wait for the actual patch fill before issuing any taps
      S_TILE_WAIT: if (tile_loaded_i) state_d = S_ISSUE;
      // present one kernel tap at a time
      S_ISSUE: begin
        // hold the current tap valid until the operand stage can take it
        tap_valid_o = 1'b1;
        // advance only when the receiver accepts this valid tap
        if (tap_ready_i) begin
          // after accepting the final tap, wait for its result to be handled
          if (last_o) state_d = S_RESULT;
          // at the end of a kernel row we need to wrap the column
          else if (index_q.kx == 3'(accelerator_pkg::C1_K-1)) begin
            // restart at the first kernel column
            index_d.kx = '0;
            // at the last kernel row we also need to move to the next input channel
            if (index_q.ky == 3'(accelerator_pkg::C1_K-1)) begin
              // restart the kernel rows and advance the input channel
              index_d.ky = '0; index_d.ic = index_q.ic + 2'd1;
            // otherwise move down one kernel row
            end else index_d.ky = index_q.ky + 3'd1;
          // otherwise move right one kernel column
          end else index_d.kx = index_q.kx + 3'd1;
        end
      end
      // wait until downstream logic says it has handled these four sums
      S_RESULT: if (result_done_i) begin
        // prepare the first tap of the next reduction
        index_d.ic = '0; index_d.ky = '0; index_d.kx = '0;
        // check whether another output filter can reuse this same patch
        if (index_q.oc != 2'(accelerator_pkg::C1_OC-1)) begin
          // use the next filter without loading the patch again
          index_d.oc = index_q.oc + 2'd1; state_d = S_ISSUE;
        end else begin
          // all filters used this patch so the next tile starts with filter zero
          index_d.oc = '0;
          // check whether another tile fits on this tile row
          if (index_q.px != max_px) begin
            // move one pooled tile right and request its patch
            index_d.px = index_q.px + 4'd1; state_d = S_TILE_REQ;
          // at the row end, check whether another tile row remains
          end else if (index_q.py != max_py) begin
            // restart the tile column and move down one tile row
            index_d.px = '0; index_d.py = index_q.py + 4'd1; state_d = S_TILE_REQ;
          // all tiles and filters for this layer are finished
          end else state_d = S_DONE;
        end
      end
      // hold layer done until start drops so a held start cannot retrigger the layer
      S_DONE: begin done_o = 1'b1; if (!start_i) state_d = S_IDLE; end
      // recover to idle if the state encoding is unexpected
      default: state_d = S_IDLE;
    endcase
  end
  // sequential logic saves register updates on the rising clock edge
  always_ff @(posedge clk_i) begin
    // a low reset clears the scheduler on this edge
    if (!rst_ni) begin state_q <= S_IDLE; index_q <= '0; layer2_q <= 1'b0; end
    // save the next state, counters and layer after the edge
    else begin state_q <= state_d; index_q <= index_d; layer2_q <= layer2_d; end
  end
endmodule

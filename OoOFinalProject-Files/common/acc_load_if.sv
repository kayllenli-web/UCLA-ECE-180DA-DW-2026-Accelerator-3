// Accelerator external-load interface. One outstanding aligned word transaction.
// Write data and byte enables use little-endian byte lanes.
// Every accepted request receives one response, including stores.
interface acc_load_if;

    // Request handshake and operation: write=1 means store, write=0 means load.
    logic request_valid, request_ready, write;

    // Request payload; byte_enable is ignored for reads.
    logic [31:0] address, write_data;
    logic [3:0] byte_enable;

    // Response handshake and payload.
    logic response_valid, response_ready, error;
    logic [31:0] read_data;

    // Accelerator-side requester. Hold the request stable until accepted.
    modport client(
        output request_valid,
               write,
               address,
               write_data,
               byte_enable,
               response_ready,
        input request_ready,
              response_valid,
              read_data,
              error
    );

    // External-memory-side responder. Hold a response until accepted.
    modport server(
        input request_valid,
              write,
              address,
              write_data,
              byte_enable,
              response_ready,
        output request_ready,
               response_valid,
               read_data,
               error
    );

endinterface

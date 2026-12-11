`include "waycache_defs.vh"

// 双路并行比对与读出选通器：输出命中标志、命中路号、双路重名冲突与选中数据字
module hit_arbiter (
    input  wire [`WC_TAG_W-1:0]  req_tag,
    input  wire [`WC_TAG_W-1:0]  way0_tag,
    input  wire                  way0_valid,
    input  wire [`WC_DATA_W-1:0] way0_data,
    input  wire [`WC_TAG_W-1:0]  way1_tag,
    input  wire                  way1_valid,
    input  wire [`WC_DATA_W-1:0] way1_data,

    output wire                  hit_any,
    output wire                  hit_way,
    output wire                  dual_conflict,
    output reg  [`WC_DATA_W-1:0] hit_rdata
);
    wire hit0;
    wire hit1;

    assign hit0          = way0_valid && (way0_tag == req_tag);
    assign hit1          = way1_valid && (way1_tag == req_tag);
    assign hit_any       = hit0 || hit1;
    assign hit_way       = hit1 && !hit0;
    assign dual_conflict = hit0 && hit1;

    always @(*) begin
        hit_rdata = {`WC_DATA_W{1'b0}};
        if (hit0) begin
            hit_rdata = way0_data;
        end else if (hit1) begin
            hit_rdata = way1_data;
        end
    end
endmodule

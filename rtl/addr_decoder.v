`include "waycache_defs.vh"

// 地址分段译码器：将 14 位字地址拆分为 8 位标记、4 位组号与 2 位行内字位
module addr_decoder (
    input  wire [`WC_ADDR_W-1:0] addr_in,
    output wire [`WC_TAG_W-1:0]  tag_out,
    output wire [`WC_IDX_W-1:0]  set_idx_out,
    output wire [`WC_OFF_W-1:0]  word_off_out,
    output wire [`WC_ADDR_W-1:0] line_base_addr
);
    assign word_off_out   = addr_in[`WC_OFF_W-1:0];
    assign set_idx_out    = addr_in[`WC_OFF_W + `WC_IDX_W - 1 : `WC_OFF_W];
    assign tag_out        = addr_in[`WC_ADDR_W - 1 : `WC_OFF_W + `WC_IDX_W];
    assign line_base_addr = {tag_out, set_idx_out, {`WC_OFF_W{1'b0}}};
endmodule

`include "waycache_defs.vh"

// 维护引擎：控制全片 16 组 x 2 路扫描步进与脏行检测判断
module maint_engine (
    input  wire                 clk,
    input  wire                 rst_n,

    input  wire                 scan_start,
    input  wire                 scan_advance,

    output wire [`WC_IDX_W-1:0] scan_set_idx,
    output wire                 scan_way_sel,
    output wire                 scan_at_last
);
    // 5 位指针遍历全部 32 行：高 4 位为组号，最低位为路编号
    reg [4:0] cursor;

    assign scan_set_idx = cursor[4:1];
    assign scan_way_sel = cursor[0];
    assign scan_at_last = (cursor == 5'd31);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cursor <= 5'd0;
        end else if (scan_start) begin
            cursor <= 5'd0;
        end else if (scan_advance) begin
            cursor <= cursor + 5'd1;
        end
    end
endmodule

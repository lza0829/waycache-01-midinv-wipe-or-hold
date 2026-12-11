`include "waycache_defs.vh"

// 组内替换决策器：维护每组最近使用位，优先复用无效空路，双路有效时淘汰最久未用路
module repl_lru (
    input  wire                 clk,
    input  wire                 rst_n,

    input  wire [`WC_IDX_W-1:0] qry_set_idx,
    input  wire                 way0_valid,
    input  wire                 way1_valid,
    output reg                  victim_way,

    input  wire                 touch_en,
    input  wire [`WC_IDX_W-1:0] touch_set_idx,
    input  wire                 touch_way
);
    // lru_next[set] = 下一次双路均有效时优先被替换的路编号
    reg [`WC_NUM_SETS-1:0] lru_next;

    always @(*) begin
        if (!way0_valid) begin
            victim_way = 1'b0;
        end else if (!way1_valid) begin
            victim_way = 1'b1;
        end else begin
            victim_way = lru_next[qry_set_idx];
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lru_next <= {`WC_NUM_SETS{1'b0}};
        end else if (touch_en) begin
            // 刚访问的路为最近使用，另一路变为最久未用
            lru_next[touch_set_idx] <= ~touch_way;
        end
    end
endmodule

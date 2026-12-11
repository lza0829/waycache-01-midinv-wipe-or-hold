`include "waycache_defs.vh"

// 行载荷奇偶签名单元：对最近写入或回填完成的字数据计算 4 位按字节奇偶特征，供运行态巡检
module line_checksum (
    input  wire                  clk,
    input  wire                  rst_n,
    input  wire                  sample_en,
    input  wire [`WC_DATA_W-1:0] sample_word,
    output reg  [3:0]            byte_parity,
    output reg  [15:0]           sample_count
);
    wire [3:0] calc_p;
    assign calc_p[0] = ^sample_word[7:0];
    assign calc_p[1] = ^sample_word[15:8];
    assign calc_p[2] = ^sample_word[23:16];
    assign calc_p[3] = ^sample_word[31:24];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            byte_parity  <= 4'b0000;
            sample_count <= 16'd0;
        end else if (sample_en) begin
            byte_parity  <= calc_p;
            sample_count <= sample_count + 16'd1;
        end
    end
endmodule

`include "waycache_defs.vh"

// 脏行写回暂存与突发驱动器：锁存待写回行的标记、组号与 4 字载荷，逐拍向慢存写出
module wb_buffer (
    input  wire                  clk,
    input  wire                  rst_n,

    input  wire                  load_start,
    input  wire [`WC_TAG_W-1:0]  load_tag,
    input  wire [`WC_IDX_W-1:0]  load_set_idx,
    input  wire                  load_word_en,
    input  wire [`WC_OFF_W-1:0]  load_word_idx,
    input  wire [`WC_DATA_W-1:0] load_word_data,

    input  wire                  step_advance,
    input  wire                  abort_clear,

    output wire [`WC_OFF_W-1:0]  cur_word_idx,
    output wire [`WC_ADDR_W-1:0] wb_mem_addr,
    output reg  [`WC_DATA_W-1:0] wb_mem_wdata,
    output wire                  wb_last_word
);
    reg [`WC_TAG_W-1:0]  buf_tag;
    reg [`WC_IDX_W-1:0]  buf_set;
    reg [`WC_DATA_W-1:0] buf_w0;
    reg [`WC_DATA_W-1:0] buf_w1;
    reg [`WC_DATA_W-1:0] buf_w2;
    reg [`WC_DATA_W-1:0] buf_w3;
    reg [`WC_OFF_W-1:0]  word_ptr;

    assign cur_word_idx = word_ptr;
    assign wb_mem_addr  = {buf_tag, buf_set, word_ptr};
    assign wb_last_word = (word_ptr == 2'd3);

    always @(*) begin
        wb_mem_wdata = buf_w0;
        case (word_ptr)
            2'd0: wb_mem_wdata = buf_w0;
            2'd1: wb_mem_wdata = buf_w1;
            2'd2: wb_mem_wdata = buf_w2;
            2'd3: wb_mem_wdata = buf_w3;
            default: wb_mem_wdata = buf_w0;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            buf_tag  <= {`WC_TAG_W{1'b0}};
            buf_set  <= {`WC_IDX_W{1'b0}};
            buf_w0   <= {`WC_DATA_W{1'b0}};
            buf_w1   <= {`WC_DATA_W{1'b0}};
            buf_w2   <= {`WC_DATA_W{1'b0}};
            buf_w3   <= {`WC_DATA_W{1'b0}};
            word_ptr <= {`WC_OFF_W{1'b0}};
        end else if (abort_clear) begin
            word_ptr <= {`WC_OFF_W{1'b0}};
        end else begin
            if (load_start) begin
                buf_tag  <= load_tag;
                buf_set  <= load_set_idx;
                word_ptr <= {`WC_OFF_W{1'b0}};
            end
            if (load_word_en) begin
                case (load_word_idx)
                    2'd0: buf_w0 <= load_word_data;
                    2'd1: buf_w1 <= load_word_data;
                    2'd2: buf_w2 <= load_word_data;
                    2'd3: buf_w3 <= load_word_data;
                    default: buf_w0 <= load_word_data;
                endcase
            end
            if (step_advance) begin
                word_ptr <= word_ptr + 2'd1;
            end
        end
    end
endmodule

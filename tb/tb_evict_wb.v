`timescale 1ns/1ps
`include "waycache_defs.vh"

// 同组多路冲突替换与脏行写回验证激励
module tb_evict_wb;
    reg clk;
    reg rst_n;

    reg                  req_valid;
    wire                 req_ready;
    reg  [1:0]           req_op;
    reg  [`WC_ADDR_W-1:0] req_addr;
    reg  [`WC_DATA_W-1:0] req_wdata;
    reg  [`WC_STRB_W-1:0] req_wstrb;
    wire                 rsp_valid;
    wire [`WC_DATA_W-1:0] rsp_rdata;
    wire                 rsp_hit;
    wire                 rsp_err;

    wire                 mem_req_valid;
    wire                 mem_req_write;
    wire [`WC_ADDR_W-1:0] mem_req_addr;
    wire [`WC_DATA_W-1:0] mem_req_wdata;
    reg                  mem_req_ready;
    reg                  mem_rsp_valid;
    reg  [`WC_DATA_W-1:0] mem_rsp_rdata;
    reg                  mem_rsp_err;

    wire [15:0] cnt_req, cnt_rd_hit, cnt_wr_hit, cnt_miss, cnt_wb, cnt_maint, cnt_way_conflict;
    reg  [31:0] slow_mem   [0:1023];
    reg  [31:0] golden_mem [0:1023];

    reg        mem_busy;
    reg        mem_is_wr;
    reg [13:0] mem_lat_addr;
    reg [31:0] mem_lat_wdata;
    integer    wb_beats;
    integer    errors;
    integer    i;

    waycache_top dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .req_valid        (req_valid),
        .req_ready        (req_ready),
        .req_op           (req_op),
        .req_addr         (req_addr),
        .req_wdata        (req_wdata),
        .req_wstrb        (req_wstrb),
        .rsp_valid        (rsp_valid),
        .rsp_rdata        (rsp_rdata),
        .rsp_hit          (rsp_hit),
        .rsp_err          (rsp_err),
        .mem_req_valid    (mem_req_valid),
        .mem_req_write    (mem_req_write),
        .mem_req_addr     (mem_req_addr),
        .mem_req_wdata    (mem_req_wdata),
        .mem_req_ready    (mem_req_ready),
        .mem_rsp_valid    (mem_rsp_valid),
        .mem_rsp_rdata    (mem_rsp_rdata),
        .mem_rsp_err      (mem_rsp_err),
        .err_clear        (1'b0),
        .watchdog_limit   (16'd64),
        .err_sticky       (),
        .err_timeout      (),
        .err_count        (),
        .cnt_req          (cnt_req),
        .cnt_rd_hit       (cnt_rd_hit),
        .cnt_wr_hit       (cnt_wr_hit),
        .cnt_miss         (cnt_miss),
        .cnt_wb           (cnt_wb),
        .cnt_maint        (cnt_maint),
        .cnt_way_conflict (cnt_way_conflict),
        .dbg_state        (),
        .dbg_victim_way   (),
        .dbg_hit_way      (),
        .dbg_byte_parity  (),
        .midinv_valid     (1'b0),
        .midinv_addr      (14'd0),
        .midinv_policy    (1'b0),
        .dbg_midinv_applied  (),
        .dbg_midinv_deferred ()
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_req_ready <= 1'b1;
            mem_rsp_valid <= 1'b0;
            mem_rsp_rdata <= 32'd0;
            mem_rsp_err   <= 1'b0;
            mem_busy      <= 1'b0;
            mem_is_wr     <= 1'b0;
            mem_lat_addr  <= 14'd0;
            mem_lat_wdata <= 32'd0;
            wb_beats      <= 0;
        end else begin
            mem_rsp_valid <= 1'b0;
            mem_rsp_err   <= 1'b0;
            if (!mem_busy) begin
                mem_req_ready <= 1'b1;
                if (mem_req_valid && mem_req_ready) begin
                    mem_busy      <= 1'b1;
                    mem_req_ready <= 1'b0;
                    mem_is_wr     <= mem_req_write;
                    mem_lat_addr  <= mem_req_addr;
                    mem_lat_wdata <= mem_req_wdata;
                end
            end else begin
                mem_busy      <= 1'b0;
                mem_req_ready <= 1'b1;
                mem_rsp_valid <= 1'b1;
                if (mem_is_wr) begin
                    slow_mem[mem_lat_addr[9:0]] <= mem_lat_wdata;
                    wb_beats <= wb_beats + 1;
                    $display("WB_BEAT addr=0x%04x tag=0x%02x set=%0d off=%0d data=0x%08x",
                             mem_lat_addr, mem_lat_addr[13:6], mem_lat_addr[5:2], mem_lat_addr[1:0], mem_lat_wdata);
                end else begin
                    mem_rsp_rdata <= slow_mem[mem_lat_addr[9:0]];
                end
            end
        end
    end

    task automatic step_op(input [1:0] op, input [13:0] addr, input [31:0] wdata, input [3:0] strb, input exp_hit);
        reg [31:0] exp_val;
        begin
            if (op == `WC_OP_WRITE) begin
                golden_mem[addr[9:0]] = wdata;
            end
            exp_val = golden_mem[addr[9:0]];
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = op;
            req_addr  = addr;
            req_wdata = wdata;
            req_wstrb = strb;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
            $display("EVICT_OP op=%0d addr=0x%04x tag=0x%02x set=%0d hit=%0d wb_cnt=%0d",
                     op, addr, addr[13:6], addr[5:2], rsp_hit, cnt_wb);
            if (rsp_err || (op != `WC_OP_FLUSH_ALL && rsp_hit !== exp_hit)) begin
                $display("FAIL_OP op=%0d addr=0x%04x hit=%0d exp_hit=%0d", op, addr, rsp_hit, exp_hit);
                errors = errors + 1;
            end
            if (op == `WC_OP_READ && rsp_rdata !== exp_val) begin
                $display("FAIL_RDATA addr=0x%04x got=0x%08x exp=0x%08x", addr, rsp_rdata, exp_val);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;
        req_valid = 1'b0;
        req_op = 2'd0;
        req_addr = 14'd0;
        req_wdata = 32'd0;
        req_wstrb = 4'b1111;
        for (i = 0; i < 1024; i = i + 1) begin
            slow_mem[i]   = 32'hC0DE_0000 | i;
            golden_mem[i] = 32'hC0DE_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 同属组 2 的四个不同标记：tag=0 (0x0008), tag=1 (0x0048), tag=2 (0x0088), tag=3 (0x00C8)
        // 1. 写入 tag=0 落路零并置脏；写入 tag=1 落路一并置脏
        step_op(`WC_OP_WRITE, 14'h0008, 32'h1111_0001, 4'b1111, 1'b0);
        step_op(`WC_OP_WRITE, 14'h0009, 32'h1111_0002, 4'b1111, 1'b1);
        step_op(`WC_OP_WRITE, 14'h0048, 32'h2222_0001, 4'b1111, 1'b0);

        // 2. 再次访问 tag=0，使路一(tag=1)成为最久未用
        step_op(`WC_OP_READ,  14'h0008, 32'd0, 4'b0000, 1'b1);

        // 3. 读 tag=2 引发冲突，应淘汰脏路一(tag=1)并写回慢存，路零(tag=0)保持命中
        step_op(`WC_OP_READ,  14'h0088, 32'd0, 4'b0000, 1'b0);
        step_op(`WC_OP_READ,  14'h0009, 32'd0, 4'b0000, 1'b1);

        // 4. 读 tag=3 再次引发冲突，此时最久未用的是干净路一(tag=2)，不应增加写回次数
        step_op(`WC_OP_READ,  14'h00C8, 32'd0, 4'b0000, 1'b0);

        // 5. 读回曾被淘汰写回的 tag=1，验证从慢存重新回填的数据正是修改后的 0x2222_0001
        step_op(`WC_OP_READ,  14'h0048, 32'd0, 4'b0000, 1'b0);

        // 6. 全片冲刷后核对全部主存
        step_op(`WC_OP_FLUSH_ALL, 14'd0, 32'd0, 4'b0000, 1'b0);
        for (i = 0; i < 512; i = i + 1) begin
            if (slow_mem[i] !== golden_mem[i]) begin
                $display("FAIL_MEM addr=0x%04x slow=0x%08x gold=0x%08x", i, slow_mem[i], golden_mem[i]);
                errors = errors + 1;
            end
        end

        // 至少有 2 次脏行写回（tag=1 与 tag=0）
        if (cnt_wb < 16'd2 || wb_beats != (cnt_wb * 4)) begin
            $display("FAIL_WB_COUNT cnt_wb=%0d wb_beats=%0d", cnt_wb, wb_beats);
            errors = errors + 1;
        end

        $display("SUMMARY req=%0d miss=%0d wb=%0d wb_beats=%0d errors=%0d",
                 cnt_req, cnt_miss, cnt_wb, wb_beats, errors);
        if (errors == 0) begin
            $display("SIM_PASS evict_wb");
        end else begin
            $display("SIM_FAIL evict_wb errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

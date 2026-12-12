`timescale 1ns/1ps
`include "waycache_defs.vh"

// 基础读写与双路命中验证激励（带黄金参考主存对照与节拍波形采样）
module tb_basic_rw;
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
    wire [3:0]  dbg_state;
    wire        dbg_victim_way, dbg_hit_way;
    wire [3:0]  dbg_byte_parity;
    wire        err_sticky, err_timeout;
    wire [15:0] err_count;

    // 中途清行线控脉冲（可在在途命中/回填/写回期间插入）
    reg         midinv_valid;
    reg  [13:0] midinv_addr;
    reg         midinv_policy;
    wire        dbg_midinv_applied;
    wire        dbg_midinv_deferred;

    // 慢存与黄金参考主存（覆盖前 1024 字地址空间）
    reg [31:0] slow_mem   [0:1023];
    reg [31:0] golden_mem [0:1023];

    reg        mem_busy;
    reg [2:0]  mem_delay;
    reg        mem_is_wr;
    reg [13:0] mem_lat_addr;
    reg [31:0] mem_lat_wdata;
    integer    cyc;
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
        .err_sticky       (err_sticky),
        .err_timeout      (err_timeout),
        .err_count        (err_count),
        .cnt_req          (cnt_req),
        .cnt_rd_hit       (cnt_rd_hit),
        .cnt_wr_hit       (cnt_wr_hit),
        .cnt_miss         (cnt_miss),
        .cnt_wb           (cnt_wb),
        .cnt_maint        (cnt_maint),
        .cnt_way_conflict (cnt_way_conflict),
        .dbg_state        (dbg_state),
        .dbg_victim_way   (dbg_victim_way),
        .dbg_hit_way      (dbg_hit_way),
        .dbg_byte_parity  (dbg_byte_parity),
        .midinv_valid     (midinv_valid),
        .midinv_addr      (midinv_addr),
        .midinv_policy    (midinv_policy),
        .dbg_midinv_applied  (dbg_midinv_applied),
        .dbg_midinv_deferred (dbg_midinv_deferred)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 慢存握手模型（2 拍延迟）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_req_ready <= 1'b1;
            mem_rsp_valid <= 1'b0;
            mem_rsp_rdata <= 32'd0;
            mem_rsp_err   <= 1'b0;
            mem_busy      <= 1'b0;
            mem_delay     <= 3'd0;
            mem_is_wr     <= 1'b0;
            mem_lat_addr  <= 14'd0;
            mem_lat_wdata <= 32'd0;
            cyc           <= 0;
        end else begin
            cyc <= cyc + 1;
            mem_rsp_valid <= 1'b0;
            mem_rsp_err   <= 1'b0;
            if (!mem_busy) begin
                mem_req_ready <= 1'b1;
                if (mem_req_valid && mem_req_ready) begin
                    mem_busy      <= 1'b1;
                    mem_req_ready <= 1'b0;
                    mem_delay     <= 3'd1;
                    mem_is_wr     <= mem_req_write;
                    mem_lat_addr  <= mem_req_addr;
                    mem_lat_wdata <= mem_req_wdata;
                end
            end else begin
                if (mem_delay == 3'd0) begin
                    mem_busy      <= 1'b0;
                    mem_req_ready <= 1'b1;
                    mem_rsp_valid <= 1'b1;
                    if (mem_is_wr) begin
                        slow_mem[mem_lat_addr[9:0]] <= mem_lat_wdata;
                        mem_rsp_rdata <= 32'd0;
                    end else begin
                        mem_rsp_rdata <= slow_mem[mem_lat_addr[9:0]];
                    end
                end else begin
                    mem_delay <= mem_delay - 3'd1;
                end
            end
        end
    end

    // 采样前 96 拍波形供观测页绘图
    always @(posedge clk) begin
        if (rst_n && cyc < 96) begin
            $display("WAVE cyc=%0d state=%0d req=%0d rsp=%0d hit=%0d mem_v=%0d mem_w=%0d way=%0d",
                     cyc, dbg_state, req_valid, rsp_valid, rsp_hit, mem_req_valid, mem_req_write, dbg_hit_way);
        end
    end

    task automatic do_read(input [13:0] addr, input exp_hit);
        reg [31:0] exp_val;
        begin
            exp_val = golden_mem[addr[9:0]];
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = `WC_OP_READ;
            req_addr  = addr;
            req_wdata = 32'd0;
            req_wstrb = 4'b0000;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
            $display("CASE op=READ addr=0x%04x tag=0x%02x set=%0d off=%0d hit=%0d rdata=0x%08x expect=0x%08x",
                     addr, addr[13:6], addr[5:2], addr[1:0], rsp_hit, rsp_rdata, exp_val);
            if (rsp_err || rsp_rdata !== exp_val || rsp_hit !== exp_hit) begin
                $display("FAIL_READ addr=0x%04x got=0x%08x exp=0x%08x hit=%0d exp_hit=%0d err=%0d",
                         addr, rsp_rdata, exp_val, rsp_hit, exp_hit, rsp_err);
                errors = errors + 1;
            end
        end
    endtask

    task automatic do_write(input [13:0] addr, input [31:0] wdata, input [3:0] strb, input exp_hit);
        reg [31:0] cur;
        begin
            cur = golden_mem[addr[9:0]];
            if (strb[0]) cur[7:0]   = wdata[7:0];
            if (strb[1]) cur[15:8]  = wdata[15:8];
            if (strb[2]) cur[23:16] = wdata[23:16];
            if (strb[3]) cur[31:24] = wdata[31:24];
            golden_mem[addr[9:0]] = cur;

            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = `WC_OP_WRITE;
            req_addr  = addr;
            req_wdata = wdata;
            req_wstrb = strb;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
            $display("CASE op=WRITE addr=0x%04x tag=0x%02x set=%0d off=%0d hit=%0d wdata=0x%08x strb=0x%01x",
                     addr, addr[13:6], addr[5:2], addr[1:0], rsp_hit, wdata, strb);
            if (rsp_err || rsp_hit !== exp_hit) begin
                $display("FAIL_WRITE addr=0x%04x hit=%0d exp_hit=%0d err=%0d",
                         addr, rsp_hit, exp_hit, rsp_err);
                errors = errors + 1;
            end
        end
    endtask

    task automatic do_flush;
        begin
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = `WC_OP_FLUSH_ALL;
            req_addr  = 14'd0;
            req_wdata = 32'd0;
            req_wstrb = 4'b0000;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
        end
    endtask

    initial begin
        errors    = 0;
        req_valid = 1'b0;
        req_op    = 2'b00;
        req_addr  = 14'd0;
        req_wdata = 32'd0;
        req_wstrb = 4'b0000;
        midinv_valid  = 1'b0;
        midinv_addr   = 14'd0;
        midinv_policy = 1'b0;
        for (i = 0; i < 1024; i = i + 1) begin
            slow_mem[i]   = 32'hA500_0000 | i;
            golden_mem[i] = 32'hA500_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 组 3 路零冷读缺失，再读同组行内偏移 1/2/3 全部命中
        do_read(14'h000C, 1'b0); // tag=0, set=3, off=0
        do_read(14'h000D, 1'b1); // off=1
        do_read(14'h000E, 1'b1); // off=2
        do_read(14'h000F, 1'b1); // off=3

        // 组 3 路一冷读不同标记，双路并存不淘汰
        do_read(14'h004C, 1'b0); // tag=1, set=3, off=0
        do_read(14'h000C, 1'b1); // 路零仍在
        do_read(14'h004F, 1'b1); // 路一仍在

        // 写命中与字节写掩码合并
        do_write(14'h000D, 32'hDEAD_BEEF, 4'b1111, 1'b1);
        do_write(14'h000D, 32'h0011_2200, 4'b0110, 1'b1);
        do_read(14'h000D, 1'b1);

        // 写缺失触发写分配，随后读命中
        do_write(14'h0014, 32'h55AA_1234, 4'b1101, 1'b0); // tag=0, set=5, off=0
        do_read(14'h0014, 1'b1);
        do_read(14'h0017, 1'b1);

        // 终局全片冲刷并逐字核对慢存与黄金主存
        do_flush();
        for (i = 0; i < 256; i = i + 1) begin
            if (slow_mem[i] !== golden_mem[i]) begin
                $display("FAIL_MEM addr=0x%04x slow=0x%08x gold=0x%08x", i, slow_mem[i], golden_mem[i]);
                errors = errors + 1;
            end
        end

        $display("SUMMARY req=%0d rd_hit=%0d wr_hit=%0d miss=%0d wb=%0d maint=%0d conflict=%0d errors=%0d",
                 cnt_req, cnt_rd_hit, cnt_wr_hit, cnt_miss, cnt_wb, cnt_maint, cnt_way_conflict, errors);

        if (errors == 0 && cnt_way_conflict == 0) begin
            $display("SIM_PASS basic_rw");
        end else begin
            $display("SIM_FAIL basic_rw errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

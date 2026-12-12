`timescale 1ns/1ps
`include "waycache_defs.vh"

// 双通道隔离并跑验证激励：通道甲与通道乙访问同组号不同数据时互不污染
module tb_dual_isolation;
    reg clk;
    reg rst_n;

    reg a_req_valid, b_req_valid;
    wire a_req_ready, b_req_ready;
    reg [1:0] a_req_op, b_req_op;
    reg [13:0] a_req_addr, b_req_addr;
    reg [31:0] a_req_wdata, b_req_wdata;
    reg [3:0]  a_req_wstrb, b_req_wstrb;
    wire a_rsp_valid, b_rsp_valid;
    wire [31:0] a_rsp_rdata, b_rsp_rdata;
    wire a_rsp_hit, b_rsp_hit, a_rsp_err, b_rsp_err;

    wire a_mem_req_valid, a_mem_req_write, b_mem_req_valid, b_mem_req_write;
    wire [13:0] a_mem_req_addr, b_mem_req_addr;
    wire [31:0] a_mem_req_wdata, b_mem_req_wdata;
    reg a_mem_req_ready, a_mem_rsp_valid, b_mem_req_ready, b_mem_rsp_valid;
    reg [31:0] a_mem_rsp_rdata, b_mem_rsp_rdata;
    wire [15:0] a_cnt_miss, a_cnt_wb, b_cnt_miss, b_cnt_wb;

    reg [31:0] mem_a [0:1023];
    reg [31:0] mem_b [0:1023];
    integer i;
    integer errors;

    // 双核隔墙中途清行钩：甲乙各自独立
    reg        a_midinv_valid, b_midinv_valid;
    reg [13:0] a_midinv_addr, b_midinv_addr;
    reg        a_midinv_policy, b_midinv_policy;

    dual_bank_guard dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .a_req_valid     (a_req_valid),
        .a_req_ready     (a_req_ready),
        .a_req_op        (a_req_op),
        .a_req_addr      (a_req_addr),
        .a_req_wdata     (a_req_wdata),
        .a_req_wstrb     (a_req_wstrb),
        .a_rsp_valid     (a_rsp_valid),
        .a_rsp_rdata     (a_rsp_rdata),
        .a_rsp_hit       (a_rsp_hit),
        .a_rsp_err       (a_rsp_err),
        .a_mem_req_valid (a_mem_req_valid),
        .a_mem_req_write (a_mem_req_write),
        .a_mem_req_addr  (a_mem_req_addr),
        .a_mem_req_wdata (a_mem_req_wdata),
        .a_mem_req_ready (a_mem_req_ready),
        .a_mem_rsp_valid (a_mem_rsp_valid),
        .a_mem_rsp_rdata (a_mem_rsp_rdata),
        .a_mem_rsp_err   (1'b0),
        .a_cnt_miss      (a_cnt_miss),
        .a_cnt_wb        (a_cnt_wb),
        .a_midinv_valid  (a_midinv_valid),
        .a_midinv_addr   (a_midinv_addr),
        .a_midinv_policy (a_midinv_policy),
        .a_midinv_applied  (),
        .a_midinv_deferred (),
        .b_req_valid     (b_req_valid),
        .b_req_ready     (b_req_ready),
        .b_req_op        (b_req_op),
        .b_req_addr      (b_req_addr),
        .b_req_wdata     (b_req_wdata),
        .b_req_wstrb     (b_req_wstrb),
        .b_rsp_valid     (b_rsp_valid),
        .b_rsp_rdata     (b_rsp_rdata),
        .b_rsp_hit       (b_rsp_hit),
        .b_rsp_err       (b_rsp_err),
        .b_mem_req_valid (b_mem_req_valid),
        .b_mem_req_write (b_mem_req_write),
        .b_mem_req_addr  (b_mem_req_addr),
        .b_mem_req_wdata (b_mem_req_wdata),
        .b_mem_req_ready (b_mem_req_ready),
        .b_mem_rsp_valid (b_mem_rsp_valid),
        .b_mem_rsp_rdata (b_mem_rsp_rdata),
        .b_mem_rsp_err   (1'b0),
        .b_cnt_miss      (b_cnt_miss),
        .b_cnt_wb        (b_cnt_wb),
        .b_midinv_valid  (b_midinv_valid),
        .b_midinv_addr   (b_midinv_addr),
        .b_midinv_policy (b_midinv_policy),
        .b_midinv_applied  (),
        .b_midinv_deferred ()
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 独立 1 拍响应慢存甲与乙
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_mem_req_ready <= 1'b1;
            a_mem_rsp_valid <= 1'b0;
            a_mem_rsp_rdata <= 32'd0;
            b_mem_req_ready <= 1'b1;
            b_mem_rsp_valid <= 1'b0;
            b_mem_rsp_rdata <= 32'd0;
        end else begin
            a_mem_rsp_valid <= 1'b0;
            if (a_mem_req_valid && a_mem_req_ready) begin
                a_mem_rsp_valid <= 1'b1;
                if (a_mem_req_write) mem_a[a_mem_req_addr[9:0]] <= a_mem_req_wdata;
                else a_mem_rsp_rdata <= mem_a[a_mem_req_addr[9:0]];
            end
            b_mem_rsp_valid <= 1'b0;
            if (b_mem_req_valid && b_mem_req_ready) begin
                b_mem_rsp_valid <= 1'b1;
                if (b_mem_req_write) mem_b[b_mem_req_addr[9:0]] <= b_mem_req_wdata;
                else b_mem_rsp_rdata <= mem_b[b_mem_req_addr[9:0]];
            end
        end
    end

    task automatic run_a(input [1:0] op, input [13:0] addr, input [31:0] wdata);
        begin
            @(negedge clk); while (!a_req_ready) @(negedge clk);
            a_req_valid = 1'b1; a_req_op = op; a_req_addr = addr; a_req_wdata = wdata; a_req_wstrb = 4'b1111;
            @(negedge clk); a_req_valid = 1'b0;
            while (!a_rsp_valid) @(posedge clk);
            $display("BANK_A op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, a_rsp_hit, a_rsp_rdata);
        end
    endtask

    task automatic run_b(input [1:0] op, input [13:0] addr, input [31:0] wdata);
        begin
            @(negedge clk); while (!b_req_ready) @(negedge clk);
            b_req_valid = 1'b1; b_req_op = op; b_req_addr = addr; b_req_wdata = wdata; b_req_wstrb = 4'b1111;
            @(negedge clk); b_req_valid = 1'b0;
            while (!b_rsp_valid) @(posedge clk);
            $display("BANK_B op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, b_rsp_hit, b_rsp_rdata);
        end
    endtask

    // 通道甲在查表拍为在途读注入中途清行脉冲（净空口径）
    task automatic run_a_mid(input [1:0] op, input [13:0] addr, input inj, input [13:0] maddr);
        begin
            @(negedge clk); while (!a_req_ready) @(negedge clk);
            a_req_valid = 1'b1; a_req_op = op; a_req_addr = addr; a_req_wdata = 32'd0; a_req_wstrb = 4'b1111;
            @(negedge clk); a_req_valid = 1'b0;
            if (inj) begin
                while (dut.u_bank_alpha.dbg_state !== 4'd1) @(negedge clk);
                a_midinv_valid = 1'b1; a_midinv_addr = maddr; a_midinv_policy = 1'b0;
                @(negedge clk); a_midinv_valid = 1'b0;
            end
            while (!a_rsp_valid) @(posedge clk);
            $display("BANK_A_MID op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, a_rsp_hit, a_rsp_rdata);
        end
    endtask

    initial begin
        errors = 0;
        a_req_valid = 1'b0; b_req_valid = 1'b0;
        a_req_op = 2'd0; b_req_op = 2'd0;
        a_req_addr = 14'd0; b_req_addr = 14'd0;
        a_req_wdata = 32'd0; b_req_wdata = 32'd0;
        a_req_wstrb = 4'b1111; b_req_wstrb = 4'b1111;
        a_midinv_valid = 1'b0; b_midinv_valid = 1'b0;
        a_midinv_addr = 14'd0; b_midinv_addr = 14'd0;
        a_midinv_policy = 1'b0; b_midinv_policy = 1'b0;
        for (i = 0; i < 1024; i = i + 1) begin
            mem_a[i] = 32'hAA00_0000 | i;
            mem_b[i] = 32'hBB00_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 甲乙同时访问相同字地址 0x0010（组 4），写入截然不同的数据
        run_a(`WC_OP_WRITE, 14'h0010, 32'hA1A1_0010);
        run_b(`WC_OP_WRITE, 14'h0010, 32'hB2B2_0010);

        // 甲触发组 4 三路冲突替换写回，不应影响乙的命中与数据
        run_a(`WC_OP_WRITE, 14'h0050, 32'hA1A1_0050);
        run_a(`WC_OP_WRITE, 14'h0090, 32'hA1A1_0090);

        run_b(`WC_OP_READ,  14'h0010, 32'd0);
        if (!b_rsp_hit || b_rsp_rdata !== 32'hB2B2_0010 || b_cnt_wb !== 16'd0) errors = errors + 1;

        run_a(`WC_OP_READ,  14'h0010, 32'd0);
        if (a_rsp_rdata !== 32'hA1A1_0010 || a_cnt_wb < 16'd1) errors = errors + 1;

        // ==== 邻核通道独立命中记录不得受本路中途清行波及 ====
        // 甲乙各自在组 8 装入同址不同值的私有行，先各自命中一次建立记录
        run_a(`WC_OP_WRITE, 14'h0020, 32'hAAAA_0020);
        run_b(`WC_OP_WRITE, 14'h0020, 32'hBBBB_0020);
        run_a(`WC_OP_READ,  14'h0020, 32'd0);
        if (!a_rsp_hit || a_rsp_rdata !== 32'hAAAA_0020) errors = errors + 1;
        run_b(`WC_OP_READ,  14'h0020, 32'd0);
        if (!b_rsp_hit || b_rsp_rdata !== 32'hBBBB_0020) errors = errors + 1;

        // 通道甲在其读事务在途时注入净空口径清行脉冲，专门抹除甲自己的行
        run_a_mid(`WC_OP_READ, 14'h0020, 1'b1, 14'h0020);
        // 甲行已被净空：再次读甲必缺失，读出为甲主存字
        run_a(`WC_OP_READ,  14'h0020, 32'd0);
        if (a_rsp_hit || a_rsp_rdata !== mem_a[10'h020]) begin
            $display("FAIL_DUAL_A a_hit=%0d a_rdata=0x%08x", a_rsp_hit, a_rsp_rdata);
            errors = errors + 1;
        end
        // 邻核乙的私有命中记录必须原封不动：仍直接命中且数据不变
        run_b(`WC_OP_READ,  14'h0020, 32'd0);
        if (!b_rsp_hit || b_rsp_rdata !== 32'hBBBB_0020) begin
            $display("FAIL_DUAL_B_ISOLATION b_hit=%0d b_rdata=0x%08x", b_rsp_hit, b_rsp_rdata);
            errors = errors + 1;
        end
        if (!dut.u_bank_beta.u_tag_array.valid_w0[4] && !dut.u_bank_beta.u_tag_array.valid_w1[4]) begin
            $display("FAIL_DUAL_B_VALID beta set4 lost valid bits");
            errors = errors + 1;
        end

        $display("SUMMARY a_miss=%0d a_wb=%0d b_miss=%0d b_wb=%0d errors=%0d",
                 a_cnt_miss, a_cnt_wb, b_cnt_miss, b_cnt_wb, errors);
        if (errors == 0) begin
            $display("SIM_PASS dual_isolation");
        end else begin
            $display("SIM_FAIL dual_isolation errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

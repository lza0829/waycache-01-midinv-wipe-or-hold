`timescale 1ns/1ps
`include "waycache_defs.vh"

// 下级慢存错误应答与握手迟滞守望验证激励
module tb_watchdog_err;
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

    reg                  err_clear;
    wire                 err_sticky;
    wire                 err_timeout;
    wire [15:0]          err_count;

    reg  [1:0]           fault_mode; // 0=正常 1=返回总线错 2=卡死不回触发超时
    reg  [31:0]          slow_mem [0:1023];
    reg                  mem_busy;
    reg  [13:0]          mem_lat_addr;
    integer              errors;
    integer              i;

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
        .err_clear        (err_clear),
        .watchdog_limit   (16'd12),
        .err_sticky       (err_sticky),
        .err_timeout      (err_timeout),
        .err_count        (err_count),
        .cnt_req          (),
        .cnt_rd_hit       (),
        .cnt_wr_hit       (),
        .cnt_miss         (),
        .cnt_wb           (),
        .cnt_maint        (),
        .cnt_way_conflict (),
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
            mem_lat_addr  <= 14'd0;
        end else begin
            mem_rsp_valid <= 1'b0;
            mem_rsp_err   <= 1'b0;
            if (fault_mode == 2'd2) begin
                mem_req_ready <= 1'b0;
                mem_busy      <= 1'b0;
            end else if (!mem_busy) begin
                mem_req_ready <= 1'b1;
                if (mem_req_valid && mem_req_ready) begin
                    mem_busy     <= 1'b1;
                    mem_req_ready <= 1'b0;
                    mem_lat_addr <= mem_req_addr;
                end
            end else begin
                mem_busy      <= 1'b0;
                mem_req_ready <= 1'b1;
                mem_rsp_valid <= 1'b1;
                if (fault_mode == 2'd1) begin
                    mem_rsp_err   <= 1'b1;
                    mem_rsp_rdata <= 32'hFFFF_FFFF;
                end else begin
                    mem_rsp_rdata <= slow_mem[mem_lat_addr[9:0]];
                end
            end
        end
    end

    task automatic req_read(input [13:0] addr);
        begin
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
            $display("WATCHDOG mode=%0d addr=0x%04x rsp_err=%0d sticky=%0d timeout=%0d cnt=%0d rdata=0x%08x",
                     fault_mode, addr, rsp_err, err_sticky, err_timeout, err_count, rsp_rdata);
        end
    endtask

    initial begin
        errors     = 0;
        fault_mode = 2'd0;
        err_clear  = 1'b0;
        req_valid  = 1'b0;
        req_op     = 2'd0;
        req_addr   = 14'd0;
        req_wdata  = 32'd0;
        req_wstrb  = 4'b0000;
        for (i = 0; i < 1024; i = i + 1) slow_mem[i] = 32'h9900_0000 | i;

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 1. 注入慢存错误应答，必须返回 rsp_err=1 且粘性标志置高
        fault_mode = 2'd1;
        req_read(14'h0018);
        if (!rsp_err || !err_sticky || err_timeout) errors = errors + 1;

        // 2. 注入握手卡死，超时 12 拍自动撤退并置 err_timeout=1
        fault_mode = 2'd2;
        req_read(14'h001C);
        if (!rsp_err || !err_sticky || !err_timeout) errors = errors + 1;

        // 3. 清除粘性错误标志并恢复慢存，控制器能立刻恢复正常回填读取
        fault_mode = 2'd0;
        @(negedge clk); err_clear = 1'b1;
        @(negedge clk); err_clear = 1'b0;
        @(posedge clk);
        if (err_sticky || err_timeout) errors = errors + 1;

        req_read(14'h0018);
        if (rsp_err || rsp_rdata !== 32'h9900_0018) errors = errors + 1;

        $display("SUMMARY err_count=%0d sticky=%0d timeout=%0d errors=%0d", err_count, err_sticky, err_timeout, errors);
        if (errors == 0 && err_count == 16'd2) begin
            $display("SIM_PASS watchdog_err");
        end else begin
            $display("SIM_FAIL watchdog_err errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

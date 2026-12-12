`timescale 1ns/1ps
`include "waycache_defs.vh"

// 多周期慢存回填突发与行内任意字位访问验证激励
module tb_refill_burst;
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

    wire [15:0] cnt_req, cnt_rd_hit, cnt_wr_hit, cnt_miss, cnt_wb;
    reg  [31:0] slow_mem   [0:1023];
    reg  [31:0] golden_mem [0:1023];

    reg  [3:0]  latency_cfg;
    reg         mem_busy;
    reg  [3:0]  mem_cnt;
    reg         mem_is_wr;
    reg  [13:0] mem_lat_addr;
    reg  [31:0] mem_lat_wdata;
    integer     cyc;
    integer     errors;
    integer     i;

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
            mem_cnt       <= 4'd0;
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
                    mem_cnt       <= latency_cfg;
                    mem_is_wr     <= mem_req_write;
                    mem_lat_addr  <= mem_req_addr;
                    mem_lat_wdata <= mem_req_wdata;
                end
            end else begin
                if (mem_cnt == 4'd0) begin
                    mem_busy      <= 1'b0;
                    mem_req_ready <= 1'b1;
                    mem_rsp_valid <= 1'b1;
                    if (mem_is_wr) begin
                        slow_mem[mem_lat_addr[9:0]] <= mem_lat_wdata;
                    end else begin
                        mem_rsp_rdata <= slow_mem[mem_lat_addr[9:0]];
                    end
                end else begin
                    mem_cnt <= mem_cnt - 4'd1;
                end
            end
        end
    end

    task automatic timed_read(input [13:0] addr, input [3:0] lat, input exp_hit);
        integer t0;
        begin
            latency_cfg = lat;
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            t0        = cyc;
            req_valid = 1'b1;
            req_op    = `WC_OP_READ;
            req_addr  = addr;
            req_wdata = 32'd0;
            req_wstrb = 4'b0000;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
            $display("BURST addr=0x%04x off=%0d lat=%0d cycles=%0d hit=%0d rdata=0x%08x",
                     addr, addr[1:0], lat, (cyc - t0), rsp_hit, rsp_rdata);
            if (rsp_err || rsp_hit !== exp_hit || rsp_rdata !== golden_mem[addr[9:0]]) begin
                $display("FAIL_BURST addr=0x%04x got=0x%08x exp=0x%08x", addr, rsp_rdata, golden_mem[addr[9:0]]);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors      = 0;
        latency_cfg = 4'd2;
        req_valid   = 1'b0;
        req_op      = 2'd0;
        req_addr    = 14'd0;
        req_wdata   = 32'd0;
        req_wstrb   = 4'b0000;
        for (i = 0; i < 1024; i = i + 1) begin
            slow_mem[i]   = 32'h7700_0000 ^ (i * 32'h0001_0003);
            golden_mem[i] = 32'h7700_0000 ^ (i * 32'h0001_0003);
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 不同等待拍数（1/3/6/10 拍）下从不同行内偏移触发回填，再验证同行其余偏移立即命中
        timed_read(14'h0023, 4'd1, 1'b0); // set=8, off=3
        timed_read(14'h0020, 4'd1, 1'b1); // off=0
        timed_read(14'h0026, 4'd3, 1'b0); // set=9, off=2
        timed_read(14'h0027, 4'd3, 1'b1); // off=3
        timed_read(14'h0029, 4'd6, 1'b0); // set=10, off=1
        timed_read(14'h002A, 4'd6, 1'b1); // off=2
        timed_read(14'h002C, 4'd10, 1'b0); // set=11, off=0
        timed_read(14'h002F, 4'd10, 1'b1); // off=3

        $display("SUMMARY req=%0d rd_hit=%0d miss=%0d errors=%0d", cnt_req, cnt_rd_hit, cnt_miss, errors);
        if (errors == 0 && cnt_miss == 16'd4 && cnt_rd_hit == 16'd4) begin
            $display("SIM_PASS refill_burst");
        end else begin
            $display("SIM_FAIL refill_burst errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

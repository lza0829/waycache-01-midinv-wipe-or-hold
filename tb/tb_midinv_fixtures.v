`timescale 1ns/1ps
`include "waycache_defs.vh"

// 中途清行（线控按地址脉冲）四路夹具与净空/留行双口径验证
//  夹具一：脉冲落在更靠前的拍位（受理拍）——命中事务被清行插断
//  夹具二：脉冲紧贴慢存回填时间窗——在途缺失回填被清行插断
//  夹具三：脉冲落在写回缓冲忙碌期间——脏行写回被清行插断
//  夹具四：全程无清行的完整命中对照——必须照常绿灯
// 每种插断位置各跑净空(midinv_policy=0)与留行(midinv_policy=1)两套账，
// 断言二者在“有效位是否保留 / 读出字是否照旧交付”上完全相反；
// 并做同一样本的双口径整套互换核对与黄金主存对读。
module tb_midinv_fixtures;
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

    reg         midinv_valid;
    reg  [13:0] midinv_addr;
    reg         midinv_policy;
    wire        dbg_midinv_applied;
    wire        dbg_midinv_deferred;

    reg [31:0] slow_mem   [0:1023];
    reg [31:0] golden_mem [0:1023];   // 架构最新值（脏写后即更新为新值）

    reg        mem_busy;
    reg  [2:0] mem_delay;
    reg        mem_is_wr;
    reg  [13:0] mem_lat_addr;
    reg  [31:0] mem_lat_wdata;
    integer    errors;
    integer    i;

    // 最近一次事务观测
    reg        last_hit;
    reg [31:0] last_rdata;
    reg [31:0] last_wdata_exp;

    // 状态编码别名
    localparam [3:0] ST_IDLE        = 4'd0;
    localparam [3:0] ST_LOOKUP      = 4'd1;
    localparam [3:0] ST_WB_WAIT     = 4'd4;
    localparam [3:0] ST_REFILL_WAIT = 4'd6;
    localparam [3:0] TRIG_ACCEPT    = 4'd15; // 特殊码：受理拍注入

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

    // 逐拍波形采样（供时序采样页核对中途清行四路夹具）
    integer wcyc;
    always @(posedge clk) begin
        if (rst_n) begin
            wcyc <= (wcyc === 32'bx) ? 0 : wcyc + 1;
            if (wcyc < 96) begin
                $display("WAVE cyc=%0d state=%0d req=%0d rsp=%0d hit=%0d mem_v=%0d mem_w=%0d way=%0d mid=%0d",
                         wcyc, dbg_state, req_valid, rsp_valid, rsp_hit, mem_req_valid,
                         mem_req_write, dbg_hit_way, midinv_valid);
            end
        end
    end

    // 慢存握手模型（2 拍延迟，带写回观测）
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
        end else begin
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

    // 直接探针：该行是否仍以有效状态存在（任一路有效且标记相符）
    function line_valid(input [7:0] tag, input [3:0] set);
        begin
            line_valid = (dut.u_tag_array.valid_w0[set] && (dut.u_tag_array.tag_w0[set] == tag))
                      || (dut.u_tag_array.valid_w1[set] && (dut.u_tag_array.tag_w1[set] == tag));
        end
    endfunction

    // 发起一笔读，可选在指定状态/受理拍注入中途清行脉冲
    task automatic rc_read(
        input [13:0] addr,
        input        do_inj,
        input [3:0]  trig,
        input        pol,
        input [13:0] maddr
    );
        begin
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = `WC_OP_READ;
            req_addr  = addr;
            req_wdata = 32'd0;
            req_wstrb = 4'b0000;
            if (do_inj && (trig == TRIG_ACCEPT)) begin
                midinv_valid  = 1'b1;
                midinv_addr   = maddr;
                midinv_policy = pol;
            end
            @(negedge clk);
            req_valid = 1'b0;
            if (do_inj) begin
                if (trig == TRIG_ACCEPT) begin
                    midinv_valid = 1'b0;
                end else begin
                    while (dbg_state !== trig) @(negedge clk);
                    midinv_valid  = 1'b1;
                    midinv_addr   = maddr;
                    midinv_policy = pol;
                    @(negedge clk);
                    midinv_valid = 1'b0;
                end
            end
            while (!rsp_valid) @(posedge clk);
            last_hit   = rsp_hit;
            last_rdata = rsp_rdata;
        end
    endtask

    // 发起一笔写（命中置脏或写缺失分配）
    task automatic rc_write(input [13:0] addr, input [31:0] wdata);
        begin
            golden_mem[addr[9:0]] = wdata;
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = `WC_OP_WRITE;
            req_addr  = addr;
            req_wdata = wdata;
            req_wstrb = 4'b1111;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
        end
    endtask

    task check(input cond, input [255:0] msg);
        begin
            if (!cond) begin
                $display("FAIL_MIDINV %0s", msg);
                errors = errors + 1;
            end
        end
    endtask

    // 装载一个“有效且脏、缓存字 W 与慢存字 O 不同”的命中行
    task automatic setup_dirty_line(input [7:0] tag, input [3:0] set, input [31:0] wval);
        reg [13:0] a;
        begin
            a = {tag, set, 2'b00};
            rc_read(a, 1'b0, 4'd0, 1'b0, 14'd0);   // 冷读缺失，回填慢存字 O
            rc_write(a, wval);                      // 命中写，缓存字变 W，置脏
        end
    endtask

    integer v_hold, v_wipe;
    reg [31:0] w_hold, w_wipe;
    reg [13:0] a_early, a_ctrl, a_mid;
    reg [31:0] slow_early, slow_ctrl;

    initial begin
        errors        = 0;
        wcyc          = 0;
        req_valid     = 1'b0;
        req_op        = 2'b00;
        req_addr      = 14'd0;
        req_wdata     = 32'd0;
        req_wstrb     = 4'b0000;
        midinv_valid  = 1'b0;
        midinv_addr   = 14'd0;
        midinv_policy = 1'b0;
        a_early = {8'h11, 4'd2, 2'b00};
        a_ctrl  = {8'h55, 4'd9, 2'b00};
        a_mid   = {8'h12, 4'd3, 2'b00};
        slow_early = 32'd0;
        slow_ctrl  = 32'd0;
        for (i = 0; i < 1024; i = i + 1) begin
            slow_mem[i]   = 32'h5A00_0000 | i;
            golden_mem[i] = 32'h5A00_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 冷启动：全部有效位必须从全灭起步
        for (i = 0; i < 16; i = i + 1) begin
            check(dut.u_tag_array.valid_w0[i] == 1'b0, "coldstart valid_w0 all clear");
            check(dut.u_tag_array.valid_w1[i] == 1'b0, "coldstart valid_w1 all clear");
        end

        // ============ 夹具一：脉冲落在更靠前的拍位（受理拍），命中事务插断 ============
        // 样本一：留行口径
        setup_dirty_line(8'h11, 4'd2, 32'hAAAA_0001);
        // 此刻 line(set2,tag11) 有效脏，缓存字=0xAAAA0001，慢存字=0x5A000000|addr
        rc_read({8'h11, 4'd2, 2'b00}, 1'b1, TRIG_ACCEPT, 1'b1, {8'h11, 4'd2, 2'b00});
        v_hold = line_valid(8'h11, 4'd2);
        w_hold = last_rdata;
        $display("MIDCASE fixture=early policy=hold hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_hold);
        check(last_hit === 1'b1, "early/hold: rsp_hit must stay 1");
        check(last_rdata === 32'hAAAA_0001, "early/hold: retained cache word");
        check(v_hold == 1'b1, "early/hold: valid bit retained");

        // 样本二：净空口径（同一份样本：仍为有效脏行，缓存字=0xAAAA0001，慢存字不变）
        v_hold = line_valid(8'h11, 4'd2);
        rc_read({8'h11, 4'd2, 2'b00}, 1'b1, TRIG_ACCEPT, 1'b0, {8'h11, 4'd2, 2'b00});
        v_wipe = line_valid(8'h11, 4'd2);
        w_wipe = last_rdata;
        $display("MIDCASE fixture=early policy=wipe hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_wipe);
        check(last_hit === 1'b0, "early/wipe: rsp_hit must be 0 (re-walk as miss)");
        check(last_rdata === slow_mem[a_early[9:0]], "early/wipe: re-walk yields slow word");
        check(last_rdata !== 32'hAAAA_0001, "early/wipe: must not return stale cache hit word");
        check(v_wipe == 1'b0, "early/wipe: valid bit must be cleared");
        // 黄金主存对读：净空口径丢弃脏行，不得把缓存字伪写回主存（下级主存仍为原字）
        check(slow_mem[a_early[9:0]] === (32'h5A00_0000 | {24'd0, a_early[9:0]}),
              "early/wipe: golden memory keeps original word, no fake writeback");

        // 整套互换核对：留行(有效=1,字=W) 与 净空(有效=0,字=O) 完全相反
        $display("SWAP fixture=early hold_valid=%0d hold_word=0x%08x wipe_valid=%0d wipe_word=0x%08x",
                 v_hold, w_hold, v_wipe, w_wipe);
        check(v_hold === 1'b1 && v_wipe === 1'b0, "swap: valid sets complement");
        check(w_hold === 32'hAAAA_0001 && w_wipe === slow_mem[a_early[9:0]],
              "swap: read-word sets complement");
        check(w_hold !== w_wipe, "swap: two ledgers differ");

        // ============ 夹具一之二：脉冲落在半途查表拍（刚点亮命中指示即被插断） ============
        // 留行口径
        setup_dirty_line(8'h12, 4'd3, 32'hBBBB_0002);
        rc_read({8'h12, 4'd3, 2'b00}, 1'b1, ST_LOOKUP, 1'b1, {8'h12, 4'd3, 2'b00});
        v_hold = line_valid(8'h12, 4'd3);
        w_hold = last_rdata;
        $display("MIDCASE fixture=midflight policy=hold hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_hold);
        check(last_hit === 1'b1, "midflight/hold: rsp_hit stays 1");
        check(last_rdata === 32'hBBBB_0002, "midflight/hold: retained cache word");
        check(v_hold == 1'b1, "midflight/hold: valid retained");

        // 净空口径（同一份样本重建后）
        setup_dirty_line(8'h12, 4'd3, 32'hBBBB_0002);
        rc_read({8'h12, 4'd3, 2'b00}, 1'b1, ST_LOOKUP, 1'b0, {8'h12, 4'd3, 2'b00});
        v_wipe = line_valid(8'h12, 4'd3);
        w_wipe = last_rdata;
        $display("MIDCASE fixture=midflight policy=wipe hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_wipe);
        check(last_hit === 1'b0, "midflight/wipe: rsp_hit 0");
        check(last_rdata === slow_mem[a_mid[9:0]], "midflight/wipe: slow word");
        check(last_rdata !== 32'hBBBB_0002, "midflight/wipe: no stale hit word");
        check(v_wipe == 1'b0, "midflight/wipe: valid cleared");
        $display("SWAP fixture=midflight hold_valid=%0d hold_word=0x%08x wipe_valid=%0d wipe_word=0x%08x",
                 v_hold, w_hold, v_wipe, w_wipe);
        check(v_hold === 1'b1 && v_wipe === 1'b0, "swap(midflight): valid complement");
        check(w_hold === 32'hBBBB_0002 && w_wipe === slow_mem[a_mid[9:0]],
              "swap(midflight): read-word complement");

        // ============ 夹具二：脉冲紧贴慢存回填时间窗 ============
        // 留行：冷缺失回填期间注入留行脉冲，回填应照常落定有效位
        rc_read({8'h22, 4'd4, 2'b00}, 1'b1, ST_REFILL_WAIT, 1'b1, {8'h22, 4'd4, 2'b00});
        v_hold = line_valid(8'h22, 4'd4);
        w_hold = last_rdata;
        $display("MIDCASE fixture=refill policy=hold hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_hold);
        check(last_hit === 1'b0, "refill/hold: miss stays miss");
        check(v_hold == 1'b1, "refill/hold: refilled line valid");

        // 净空：同型冷缺失，回填期间注入净空脉冲，回填不得落有效位
        rc_read({8'h23, 4'd5, 2'b00}, 1'b1, ST_REFILL_WAIT, 1'b0, {8'h23, 4'd5, 2'b00});
        v_wipe = line_valid(8'h23, 4'd5);
        w_wipe = last_rdata;
        $display("MIDCASE fixture=refill policy=wipe hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_wipe);
        check(last_hit === 1'b0, "refill/wipe: miss stays miss");
        check(v_wipe == 1'b0, "refill/wipe: refilled line must stay invalid");
        $display("SWAP fixture=refill hold_valid=%0d hold_word=0x%08x wipe_valid=%0d wipe_word=0x%08x",
                 v_hold, w_hold, v_wipe, w_wipe);
        check(v_hold === 1'b1 && v_wipe === 1'b0, "swap(refill): valid complement");

        // ============ 夹具三：脉冲落在写回缓冲忙碌期间 ============
        // 组 6 填满两路脏行（tag31 路零、tag32 路一），再读 tag33 触发脏行写回
        rc_read({8'h31, 4'd6, 2'b00}, 1'b0, 4'd0, 1'b0, 14'd0);
        rc_write({8'h31, 4'd6, 2'b00}, 32'h3131_0001);
        rc_read({8'h32, 4'd6, 2'b00}, 1'b0, 4'd0, 1'b0, 14'd0);
        rc_write({8'h32, 4'd6, 2'b00}, 32'h3232_0002);
        // 留行：写回忙碌时注入留行脉冲，回填落定有效位
        rc_read({8'h33, 4'd6, 2'b00}, 1'b1, ST_WB_WAIT, 1'b1, {8'h33, 4'd6, 2'b00});
        v_hold = line_valid(8'h33, 4'd6);
        w_hold = last_rdata;
        $display("MIDCASE fixture=wbbusy policy=hold hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_hold);
        check(v_hold == 1'b1, "wbbusy/hold: refilled line valid");

        // 净空：组 7 同型，写回忙碌时注入净空脉冲，回填不得落有效位
        rc_read({8'h41, 4'd7, 2'b00}, 1'b0, 4'd0, 1'b0, 14'd0);
        rc_write({8'h41, 4'd7, 2'b00}, 32'h4141_0001);
        rc_read({8'h42, 4'd7, 2'b00}, 1'b0, 4'd0, 1'b0, 14'd0);
        rc_write({8'h42, 4'd7, 2'b00}, 32'h4242_0002);
        rc_read({8'h43, 4'd7, 2'b00}, 1'b1, ST_WB_WAIT, 1'b0, {8'h43, 4'd7, 2'b00});
        v_wipe = line_valid(8'h43, 4'd7);
        w_wipe = last_rdata;
        $display("MIDCASE fixture=wbbusy policy=wipe hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, v_wipe);
        check(v_wipe == 1'b0, "wbbusy/wipe: refilled line must stay invalid");
        $display("SWAP fixture=wbbusy hold_valid=%0d hold_word=0x%08x wipe_valid=%0d wipe_word=0x%08x",
                 v_hold, w_hold, v_wipe, w_wipe);
        check(v_hold === 1'b1 && v_wipe === 1'b0, "swap(wbbusy): valid complement");

        // ============ 夹具四：全程无清行的完整命中对照（必须绿灯） ============
        setup_dirty_line(8'h55, 4'd9, 32'h5555_0009);
        rc_read({8'h55, 4'd9, 2'b00}, 1'b0, 4'd0, 1'b0, 14'd0);
        $display("MIDCASE fixture=control policy=none hit=%0d rdata=0x%08x valid=%0d",
                 last_hit, last_rdata, line_valid(8'h55, 4'd9));
        check(last_hit === 1'b1, "control: plain hit must be 1");
        check(last_rdata === 32'h5555_0009, "control: returns cache word");
        check(line_valid(8'h55, 4'd9) == 1'b1, "control: valid retained");

        // 黄金主存对读：无清行对照行在终局冲刷后须与慢存一致且等于最新脏写值
        // （先触发全片冲刷把残留脏行落盘）
        begin : flush_tail
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1; req_op = `WC_OP_FLUSH_ALL; req_addr = 14'd0;
            req_wdata = 32'd0; req_wstrb = 4'b0000;
            @(negedge clk); req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
        end
        slow_ctrl = slow_mem[a_ctrl[9:0]];
        // 被净空丢弃的脏行不应写回：slow 应保持原慢存字；留行行应写回缓存字
        $display("GOLDEN addr_hold=0x%08x slow=0x%08x golden=0x%08x",
                 a_ctrl, slow_ctrl, golden_mem[a_ctrl[9:0]]);
        check(slow_ctrl === golden_mem[a_ctrl[9:0]],
              "golden: retained dirty line written back == golden");

        // ============ 冷启动重跑后仍锚定同一清行口径 ============
        // 全片冲刷后再做一次冷启动复位，同一样本按同一口径重跑，账目必须复现
        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);
        for (i = 0; i < 16; i = i + 1) begin
            check(dut.u_tag_array.valid_w0[i] == 1'b0, "restart valid_w0 all clear");
            check(dut.u_tag_array.valid_w1[i] == 1'b0, "restart valid_w1 all clear");
        end
        // 留行口径重跑：有效位保留、原字交付
        setup_dirty_line(8'h11, 4'd2, 32'hAAAA_0001);
        rc_read({8'h11, 4'd2, 2'b00}, 1'b1, TRIG_ACCEPT, 1'b1, {8'h11, 4'd2, 2'b00});
        check(last_hit === 1'b1 && last_rdata === 32'hAAAA_0001 && line_valid(8'h11, 4'd2) == 1'b1,
              "restart/hold: same policy re-anchored");
        // 净空口径重跑：有效位抹除、按缺失重走
        setup_dirty_line(8'h11, 4'd2, 32'hAAAA_0001);
        rc_read({8'h11, 4'd2, 2'b00}, 1'b1, TRIG_ACCEPT, 1'b0, {8'h11, 4'd2, 2'b00});
        check(last_hit === 1'b0 && last_rdata === slow_mem[a_early[9:0]] && line_valid(8'h11, 4'd2) == 1'b0,
              "restart/wipe: same policy re-anchored");

        $display("SUMMARY req=%0d rd_hit=%0d wr_hit=%0d miss=%0d wb=%0d errors=%0d",
                 cnt_req, cnt_rd_hit, cnt_wr_hit, cnt_miss, cnt_wb, errors);
        if (errors == 0) begin
            $display("SIM_PASS midinv_fixtures");
        end else begin
            $display("SIM_FAIL midinv_fixtures errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule

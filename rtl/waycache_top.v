`include "waycache_defs.vh"

// 顶层二路组相联片上缓存控制器
module waycache_top (
    input  wire                  clk,
    input  wire                  rst_n,

    // 处理器侧请求与应答
    input  wire                  req_valid,
    output wire                  req_ready,
    input  wire [1:0]            req_op,
    input  wire [`WC_ADDR_W-1:0] req_addr,
    input  wire [`WC_DATA_W-1:0] req_wdata,
    input  wire [`WC_STRB_W-1:0] req_wstrb,

    output reg                   rsp_valid,
    output reg  [`WC_DATA_W-1:0] rsp_rdata,
    output reg                   rsp_hit,
    output reg                   rsp_err,

    // 下级慢存总线接口
    output reg                   mem_req_valid,
    output reg                   mem_req_write,
    output reg  [`WC_ADDR_W-1:0] mem_req_addr,
    output reg  [`WC_DATA_W-1:0] mem_req_wdata,
    input  wire                  mem_req_ready,
    input  wire                  mem_rsp_valid,
    input  wire [`WC_DATA_W-1:0] mem_rsp_rdata,
    input  wire                  mem_rsp_err,

    // 守望与异常控制
    input  wire                  err_clear,
    input  wire [15:0]           watchdog_limit,
    output wire                  err_sticky,
    output wire                  err_timeout,
    output wire [15:0]           err_count,

    // 性能计数与状态观测
    output wire [15:0]           cnt_req,
    output wire [15:0]           cnt_rd_hit,
    output wire [15:0]           cnt_wr_hit,
    output wire [15:0]           cnt_miss,
    output wire [15:0]           cnt_wb,
    output wire [15:0]           cnt_maint,
    output wire [15:0]           cnt_way_conflict,
    output wire [3:0]            dbg_state,
    output wire                  dbg_victim_way,
    output wire                  dbg_hit_way,
    output wire [3:0]            dbg_byte_parity,

    // 中途清行（线控按地址脉冲）：可在在途命中/回填/写回期间插入
    input  wire                  midinv_valid,
    input  wire [`WC_ADDR_W-1:0] midinv_addr,
    input  wire                  midinv_policy,   // 1=留行续办  0=净空失效
    output wire                  dbg_midinv_applied,
    output wire                  dbg_midinv_deferred
);
    reg [3:0]            state;
    reg [1:0]            lat_op;
    reg [`WC_ADDR_W-1:0] lat_addr;
    reg [`WC_DATA_W-1:0] lat_wdata;
    reg [`WC_STRB_W-1:0] lat_wstrb;
    reg                  lat_victim_way;
    reg                  wb_from_flush;
    reg [`WC_IDX_W-1:0]  wb_src_set;
    reg                  wb_src_way;
    reg [`WC_OFF_W-1:0]  wb_load_cnt;

    // 中途清行（线控按地址脉冲）跟踪寄存器
    // mid_pending 锁存一笔在途事务期间到达、且命中同一行的清行脉冲
    reg                  mid_pending;
    reg                  mid_policy_q;    // 锁存口径：1=留行续办  0=净空失效
    reg [`WC_TAG_W-1:0]  mid_tag_q;
    reg [`WC_IDX_W-1:0]  mid_set_q;
    // mid_no_alloc：本笔缺失由净空口径的命中转来，回填只供本次数据但不落有效位
    reg                  mid_no_alloc;
    // 裁定脉冲（供观测页与调试）
    reg                  mid_applied_pulse;

    wire [`WC_TAG_W-1:0] mid_tgt_tag = midinv_addr[`WC_ADDR_W-1:`WC_OFF_W+`WC_IDX_W];
    wire [`WC_IDX_W-1:0] mid_tgt_set = midinv_addr[`WC_OFF_W+`WC_IDX_W-1:`WC_OFF_W];
    // 当拍脉冲命中在途事务行：受理拍比对 req_addr，其余拍比对已锁存 lat_addr
    wire mid_match_accept = (state == `WC_ST_IDLE) && req_valid
                          && (req_op == `WC_OP_READ || req_op == `WC_OP_WRITE)
                          && (mid_tgt_tag == req_addr[`WC_ADDR_W-1:`WC_OFF_W+`WC_IDX_W])
                          && (mid_tgt_set == req_addr[`WC_OFF_W+`WC_IDX_W-1:`WC_OFF_W]);
    wire mid_match_lat    = (state != `WC_ST_IDLE)
                          && (lat_op == `WC_OP_READ || lat_op == `WC_OP_WRITE)
                          && (mid_tgt_tag == lat_addr[`WC_ADDR_W-1:`WC_OFF_W+`WC_IDX_W])
                          && (mid_tgt_set == lat_addr[`WC_OFF_W+`WC_IDX_W-1:`WC_OFF_W]);
    wire mid_pulse_now    = midinv_valid && (mid_match_accept || mid_match_lat);
    // 已锁存脉冲在本笔事务内持续有效（与已锁存请求行比对）
    wire mid_latched_live = mid_pending && (mid_tag_q == dec_tag) && (mid_set_q == dec_set);
    wire mid_evt_lookup   = (state == `WC_ST_LOOKUP) && (mid_pulse_now || mid_latched_live);
    wire mid_pol_now      = mid_latched_live ? mid_policy_q : midinv_policy;
    // 净空口径：命中被就地抹除并改按缺失重走；留行口径：原样交付（仅针对读操作）
    wire wipe_hit_now = mid_evt_lookup && hit_any && (lat_op == `WC_OP_READ) && !mid_pol_now;
    wire hold_hit_now = mid_evt_lookup && hit_any && (lat_op == `WC_OP_READ) &&  mid_pol_now;
    // 回填落定时若净空口径脉冲针对本行，则不落有效位（在途缺失不得留下命中假象）
    wire mid_wipe_line = mid_no_alloc
                       || (mid_pending && !mid_policy_q
                           && (mid_tag_q == dec_tag) && (mid_set_q == dec_set));

    // 地址译码
    wire [`WC_TAG_W-1:0]  dec_tag;
    wire [`WC_IDX_W-1:0]  dec_set;
    wire [`WC_OFF_W-1:0]  dec_off;
    wire [`WC_ADDR_W-1:0] dec_line_base;

    addr_decoder u_addr_decoder (
        .addr_in        (lat_addr),
        .tag_out        (dec_tag),
        .set_idx_out    (dec_set),
        .word_off_out   (dec_off),
        .line_base_addr (dec_line_base)
    );

    // 维护扫描引擎
    reg                  maint_start;
    reg                  maint_advance;
    wire [`WC_IDX_W-1:0] scan_set;
    wire                 scan_way;
    wire                 scan_at_last;

    maint_engine u_maint_engine (
        .clk          (clk),
        .rst_n        (rst_n),
        .scan_start   (maint_start),
        .scan_advance (maint_advance),
        .scan_set_idx (scan_set),
        .scan_way_sel (scan_way),
        .scan_at_last (scan_at_last)
    );

    // 标记阵列接口
    reg                  tag_wr_en;
    reg  [`WC_IDX_W-1:0] tag_wr_set;
    reg                  tag_wr_way;
    reg  [`WC_TAG_W-1:0] tag_wr_tag;
    reg                  tag_wr_valid;
    reg                  tag_wr_dirty;
    reg                  tag_dirty_en;
    reg  [`WC_IDX_W-1:0] tag_dirty_set;
    reg                  tag_dirty_way;
    reg                  tag_dirty_val;
    reg                  tag_inv_en;
    reg  [`WC_IDX_W-1:0] tag_inv_set;
    reg                  tag_inv_way;

    wire [`WC_IDX_W-1:0] tag_rd_set;
    wire [`WC_TAG_W-1:0] way0_tag;
    wire                 way0_valid;
    wire                 way0_dirty;
    wire [`WC_TAG_W-1:0] way1_tag;
    wire                 way1_valid;
    wire                 way1_dirty;

    assign tag_rd_set = (state == `WC_ST_FLUSH_SCAN) ? scan_set : dec_set;

    tag_array u_tag_array (
        .clk           (clk),
        .rst_n         (rst_n),
        .rd_set_idx    (tag_rd_set),
        .way0_tag      (way0_tag),
        .way0_valid    (way0_valid),
        .way0_dirty    (way0_dirty),
        .way1_tag      (way1_tag),
        .way1_valid    (way1_valid),
        .way1_dirty    (way1_dirty),
        .wr_en         (tag_wr_en),
        .wr_set_idx    (tag_wr_set),
        .wr_way_sel    (tag_wr_way),
        .wr_tag        (tag_wr_tag),
        .wr_valid      (tag_wr_valid),
        .wr_dirty      (tag_wr_dirty),
        .dirty_set_en  (tag_dirty_en),
        .dirty_set_idx (tag_dirty_set),
        .dirty_way_sel (tag_dirty_way),
        .dirty_val     (tag_dirty_val),
        .inv_line_en   (tag_inv_en),
        .inv_set_idx   (tag_inv_set),
        .inv_way_sel   (tag_inv_way)
    );

    // 数据阵列接口
    wire [`WC_IDX_W-1:0]  data_rd_set;
    wire [`WC_OFF_W-1:0]  data_rd_off;
    wire [`WC_DATA_W-1:0] way0_data;
    wire [`WC_DATA_W-1:0] way1_data;

    reg                   data_wr_en;
    reg  [`WC_IDX_W-1:0]  data_wr_set;
    reg                   data_wr_way;
    reg  [`WC_OFF_W-1:0]  data_wr_off;
    reg  [`WC_DATA_W-1:0] data_wr_val;
    reg  [`WC_STRB_W-1:0] data_wr_strb;

    assign data_rd_set = (state == `WC_ST_WB_LOAD) ? wb_src_set : dec_set;
    assign data_rd_off = (state == `WC_ST_WB_LOAD) ? wb_load_cnt : dec_off;

    data_array u_data_array (
        .clk          (clk),
        .rst_n        (rst_n),
        .rd_set_idx   (data_rd_set),
        .rd_word_off  (data_rd_off),
        .rd_way0_data (way0_data),
        .rd_way1_data (way1_data),
        .wr_en        (data_wr_en),
        .wr_set_idx   (data_wr_set),
        .wr_way_sel   (data_wr_way),
        .wr_word_off  (data_wr_off),
        .wr_data      (data_wr_val),
        .wr_strb      (data_wr_strb)
    );

    // 命中仲裁
    wire                  hit_any;
    wire                  hit_way;
    wire                  dual_conflict;
    wire [`WC_DATA_W-1:0] hit_rdata;

    hit_arbiter u_hit_arbiter (
        .req_tag       (dec_tag),
        .way0_tag      (way0_tag),
        .way0_valid    (way0_valid),
        .way0_data     (way0_data),
        .way1_tag      (way1_tag),
        .way1_valid    (way1_valid),
        .way1_data     (way1_data),
        .hit_any       (hit_any),
        .hit_way       (hit_way),
        .dual_conflict (dual_conflict),
        .hit_rdata     (hit_rdata)
    );

    // 最近最少用替换决策
    reg                  lru_touch_en;
    reg  [`WC_IDX_W-1:0] lru_touch_set;
    reg                  lru_touch_way;
    wire                 victim_way_comb;

    repl_lru u_repl_lru (
        .clk           (clk),
        .rst_n         (rst_n),
        .qry_set_idx   (dec_set),
        .way0_valid    (way0_valid),
        .way1_valid    (way1_valid),
        .victim_way    (victim_way_comb),
        .touch_en      (lru_touch_en),
        .touch_set_idx (lru_touch_set),
        .touch_way     (lru_touch_way)
    );

    // 写回缓冲
    reg                   wb_load_start;
    reg  [`WC_TAG_W-1:0]  wb_load_tag;
    reg  [`WC_IDX_W-1:0]  wb_load_set;
    reg                   wb_load_word_en;
    reg  [`WC_OFF_W-1:0]  wb_load_word_idx;
    wire [`WC_DATA_W-1:0] wb_load_word_data;
    reg                   wb_step_adv;
    reg                   wb_abort;
    wire [`WC_OFF_W-1:0]  wb_cur_idx;
    wire [`WC_ADDR_W-1:0] wb_mem_addr;
    wire [`WC_DATA_W-1:0] wb_mem_wdata;
    wire                  wb_last_word;

    assign wb_load_word_data = wb_src_way ? way1_data : way0_data;

    wb_buffer u_wb_buffer (
        .clk            (clk),
        .rst_n          (rst_n),
        .load_start     (wb_load_start),
        .load_tag       (wb_load_tag),
        .load_set_idx   (wb_load_set),
        .load_word_en   (wb_load_word_en),
        .load_word_idx  (wb_load_word_idx),
        .load_word_data (wb_load_word_data),
        .step_advance   (wb_step_adv),
        .abort_clear    (wb_abort),
        .cur_word_idx   (wb_cur_idx),
        .wb_mem_addr    (wb_mem_addr),
        .wb_mem_wdata   (wb_mem_wdata),
        .wb_last_word   (wb_last_word)
    );

    // 回填状态机
    reg                   rf_start;
    reg                   rf_beat_done;
    reg                   rf_abort;
    wire [`WC_OFF_W-1:0]  rf_cur_idx;
    wire [`WC_ADDR_W-1:0] rf_mem_addr;
    wire                  rf_last_word;
    wire [`WC_DATA_W-1:0] rf_target_word;

    refill_fsm u_refill_fsm (
        .clk                  (clk),
        .rst_n                (rst_n),
        .start_refill         (rf_start),
        .req_tag              (dec_tag),
        .req_set_idx          (dec_set),
        .target_word_off      (dec_off),
        .beat_done            (rf_beat_done),
        .beat_rdata           (mem_rsp_rdata),
        .abort_clear          (rf_abort),
        .cur_word_idx         (rf_cur_idx),
        .refill_mem_addr      (rf_mem_addr),
        .refill_last_word     (rf_last_word),
        .captured_target_word (rf_target_word)
    );

    // 总线守望
    wire bus_waiting;
    wire bus_progress;
    wire bus_err_pulse;
    wire wd_timeout_hit;

    assign bus_waiting   = (state == `WC_ST_WB_REQ) || (state == `WC_ST_WB_WAIT)
                        || (state == `WC_ST_REFILL_REQ) || (state == `WC_ST_REFILL_WAIT);
    assign bus_progress  = ((state == `WC_ST_WB_REQ || state == `WC_ST_REFILL_REQ) && mem_req_ready)
                        || ((state == `WC_ST_WB_WAIT || state == `WC_ST_REFILL_WAIT) && mem_rsp_valid);
    assign bus_err_pulse = ((state == `WC_ST_WB_WAIT || state == `WC_ST_REFILL_WAIT) && mem_rsp_valid && mem_rsp_err);

    bus_watchdog u_bus_watchdog (
        .clk           (clk),
        .rst_n         (rst_n),
        .bus_waiting   (bus_waiting),
        .bus_progress  (bus_progress),
        .bus_err_in    (bus_err_pulse),
        .err_clear     (err_clear),
        .timeout_limit (watchdog_limit),
        .timeout_hit   (wd_timeout_hit),
        .err_sticky    (err_sticky),
        .err_timeout   (err_timeout),
        .err_count     (err_count)
    );

    // 性能计数器
    reg inc_req;
    reg inc_rd_hit;
    reg inc_wr_hit;
    reg inc_miss;
    reg inc_wb;
    reg inc_maint;
    reg inc_conflict;

    perf_counters u_perf_counters (
        .clk              (clk),
        .rst_n            (rst_n),
        .inc_req          (inc_req),
        .inc_rd_hit       (inc_rd_hit),
        .inc_wr_hit       (inc_wr_hit),
        .inc_miss         (inc_miss),
        .inc_wb           (inc_wb),
        .inc_maint        (inc_maint),
        .inc_way_conflict (inc_conflict),
        .cnt_req          (cnt_req),
        .cnt_rd_hit       (cnt_rd_hit),
        .cnt_wr_hit       (cnt_wr_hit),
        .cnt_miss         (cnt_miss),
        .cnt_wb           (cnt_wb),
        .cnt_maint        (cnt_maint),
        .cnt_way_conflict (cnt_way_conflict)
    );

    // 牺牲路有效脏态组合判断
    wire victim_valid_dirty;
    wire [`WC_TAG_W-1:0] victim_tag_comb;
    wire scan_valid_dirty;
    wire [`WC_TAG_W-1:0] scan_tag_comb;

    assign victim_valid_dirty = victim_way_comb ? (way1_valid && way1_dirty) : (way0_valid && way0_dirty);
    assign victim_tag_comb    = victim_way_comb ? way1_tag : way0_tag;
    assign scan_valid_dirty   = scan_way ? (way1_valid && way1_dirty) : (way0_valid && way0_dirty);
    assign scan_tag_comb      = scan_way ? way1_tag : way0_tag;

    assign req_ready      = (state == `WC_ST_IDLE);
    assign dbg_state      = state;
    assign dbg_victim_way = lat_victim_way;
    assign dbg_hit_way    = hit_way;
    assign dbg_midinv_applied  = mid_applied_pulse;
    assign dbg_midinv_deferred = mid_wipe_line;

    line_checksum u_line_checksum (
        .clk          (clk),
        .rst_n        (rst_n),
        .sample_en    (data_wr_en),
        .sample_word  (data_wr_val),
        .byte_parity  (dbg_byte_parity),
        .sample_count ()
    );

    // 组合控制信号生成（所有信号均赋默认值，确保零锁存器）
    always @(*) begin
        mem_req_valid    = 1'b0;
        mem_req_write    = 1'b0;
        mem_req_addr     = {`WC_ADDR_W{1'b0}};
        mem_req_wdata    = {`WC_DATA_W{1'b0}};

        tag_wr_en        = 1'b0;
        tag_wr_set       = dec_set;
        tag_wr_way       = lat_victim_way;
        tag_wr_tag       = dec_tag;
        tag_wr_valid     = 1'b1;
        tag_wr_dirty     = 1'b0;

        tag_dirty_en     = 1'b0;
        tag_dirty_set    = dec_set;
        tag_dirty_way    = hit_way;
        tag_dirty_val    = 1'b0;

        tag_inv_en       = 1'b0;
        tag_inv_set      = dec_set;
        tag_inv_way      = hit_way;

        data_wr_en       = 1'b0;
        data_wr_set      = dec_set;
        data_wr_way      = hit_way;
        data_wr_off      = dec_off;
        data_wr_val      = lat_wdata;
        data_wr_strb     = lat_wstrb;

        lru_touch_en     = 1'b0;
        lru_touch_set    = dec_set;
        lru_touch_way    = hit_way;

        wb_load_start    = 1'b0;
        wb_load_tag      = victim_tag_comb;
        wb_load_set      = dec_set;
        wb_load_word_en  = 1'b0;
        wb_load_word_idx = wb_load_cnt;
        wb_step_adv      = 1'b0;
        wb_abort         = 1'b0;

        rf_start         = 1'b0;
        rf_beat_done     = 1'b0;
        rf_abort         = 1'b0;

        maint_start      = 1'b0;
        maint_advance    = 1'b0;

        inc_req          = 1'b0;
        inc_rd_hit       = 1'b0;
        inc_wr_hit       = 1'b0;
        inc_miss         = 1'b0;
        inc_wb           = 1'b0;
        inc_maint        = 1'b0;
        inc_conflict     = 1'b0;
        mid_applied_pulse = 1'b0;

        case (state)
            `WC_ST_IDLE: begin
                if (req_valid) begin
                    inc_req = 1'b1;
                    if (req_op == `WC_OP_FLUSH_ALL) begin
                        maint_start = 1'b1;
                    end
                end
            end

            `WC_ST_LOOKUP: begin
                if (dual_conflict) begin
                    inc_conflict = 1'b1;
                end
                if (hit_any && wipe_hit_now) begin
                    // 净空口径：当场抹除命中行有效位，按缺失流程重走回填
                    mid_applied_pulse = 1'b1;
                    inc_miss          = 1'b1;
                    tag_inv_en        = 1'b1;
                    tag_inv_set       = dec_set;
                    tag_inv_way       = hit_way;
                    rf_start          = 1'b1;
                end else if (hit_any) begin
                    lru_touch_en  = 1'b1;
                    lru_touch_set = dec_set;
                    lru_touch_way = hit_way;
                    if (lat_op == `WC_OP_READ) begin
                        inc_rd_hit = 1'b1;
                        // 留行口径：命中数据与路号原样交付，有效位保留，命中账目不抹除
                        if (hold_hit_now) begin
                            mid_applied_pulse = 1'b1;
                        end
                    end else begin
                        inc_wr_hit    = 1'b1;
                        data_wr_en    = 1'b1;
                        data_wr_set   = dec_set;
                        data_wr_way   = hit_way;
                        data_wr_off   = dec_off;
                        data_wr_val   = lat_wdata;
                        data_wr_strb  = lat_wstrb;
                        tag_dirty_en  = 1'b1;
                        tag_dirty_set = dec_set;
                        tag_dirty_way = hit_way;
                        tag_dirty_val = 1'b1;
                    end
                end else begin
                    inc_miss = 1'b1;
                    if (victim_valid_dirty) begin
                        wb_load_start = 1'b1;
                        wb_load_tag   = victim_tag_comb;
                        wb_load_set   = dec_set;
                    end else begin
                        rf_start = 1'b1;
                    end
                end
            end

            `WC_ST_WB_LOAD: begin
                wb_load_word_en  = 1'b1;
                wb_load_word_idx = wb_load_cnt;
            end

            `WC_ST_WB_REQ: begin
                mem_req_valid = 1'b1;
                mem_req_write = 1'b1;
                mem_req_addr  = wb_mem_addr;
                mem_req_wdata = wb_mem_wdata;
                if (wd_timeout_hit) begin
                    wb_abort = 1'b1;
                end
            end

            `WC_ST_WB_WAIT: begin
                if (wd_timeout_hit) begin
                    wb_abort = 1'b1;
                end else if (mem_rsp_valid) begin
                    if (mem_rsp_err) begin
                        wb_abort = 1'b1;
                    end else if (wb_last_word) begin
                        inc_wb = 1'b1;
                        if (wb_from_flush) begin
                            tag_dirty_en  = 1'b1;
                            tag_dirty_set = wb_src_set;
                            tag_dirty_way = wb_src_way;
                            tag_dirty_val = 1'b0;
                        end else begin
                            rf_start = 1'b1;
                        end
                    end else begin
                        wb_step_adv = 1'b1;
                    end
                end
            end

            `WC_ST_REFILL_REQ: begin
                mem_req_valid = 1'b1;
                mem_req_write = 1'b0;
                mem_req_addr  = rf_mem_addr;
                if (wd_timeout_hit) begin
                    rf_abort = 1'b1;
                end
            end

            `WC_ST_REFILL_WAIT: begin
                if (wd_timeout_hit) begin
                    rf_abort = 1'b1;
                end else if (mem_rsp_valid) begin
                    if (mem_rsp_err) begin
                        rf_abort = 1'b1;
                    end else begin
                        data_wr_en   = 1'b1;
                        data_wr_set  = dec_set;
                        data_wr_way  = lat_victim_way;
                        data_wr_off  = rf_cur_idx;
                        data_wr_val  = mem_rsp_rdata;
                        data_wr_strb = 4'b1111;
                        rf_beat_done = 1'b1;
                    end
                end
            end

            `WC_ST_REFILL_DONE: begin
                tag_wr_en     = 1'b1;
                tag_wr_set    = dec_set;
                tag_wr_way    = lat_victim_way;
                tag_wr_tag    = dec_tag;
                // 净空口径：由命中转来的缺失不落有效位，仅本次读数据仍照常交付；
                // 其余缺失照常落定有效位。
                tag_wr_valid  = !mid_wipe_line;
                tag_wr_dirty  = (lat_op == `WC_OP_WRITE);
                lru_touch_en  = 1'b1;
                lru_touch_set = dec_set;
                lru_touch_way = lat_victim_way;
                if (lat_op == `WC_OP_WRITE) begin
                    data_wr_en   = 1'b1;
                    data_wr_set  = dec_set;
                    data_wr_way  = lat_victim_way;
                    data_wr_off  = dec_off;
                    data_wr_val  = lat_wdata;
                    data_wr_strb = lat_wstrb;
                end
            end

            `WC_ST_MAINT_INV: begin
                inc_maint = 1'b1;
                if (hit_any) begin
                    tag_inv_en  = 1'b1;
                    tag_inv_set = dec_set;
                    tag_inv_way = hit_way;
                end
            end

            `WC_ST_FLUSH_SCAN: begin
                if (scan_valid_dirty) begin
                    wb_load_start = 1'b1;
                    wb_load_tag   = scan_tag_comb;
                    wb_load_set   = scan_set;
                end else if (scan_at_last) begin
                    inc_maint = 1'b1;
                end else begin
                    maint_advance = 1'b1;
                end
            end

            `WC_ST_FLUSH_NEXT: begin
                if (scan_at_last) begin
                    inc_maint = 1'b1;
                end else begin
                    maint_advance = 1'b1;
                end
            end

            `WC_ST_ERR_RSP: begin
                // 异常应答在时序块中发出
            end

            default: begin
            end
        endcase
    end

    // 主状态机时序转移
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= `WC_ST_IDLE;
            lat_op         <= `WC_OP_READ;
            lat_addr       <= {`WC_ADDR_W{1'b0}};
            lat_wdata      <= {`WC_DATA_W{1'b0}};
            lat_wstrb      <= 4'b0000;
            lat_victim_way <= 1'b0;
            wb_from_flush  <= 1'b0;
            wb_src_set     <= {`WC_IDX_W{1'b0}};
            wb_src_way     <= 1'b0;
            wb_load_cnt    <= 2'd0;
            mid_pending    <= 1'b0;
            mid_policy_q   <= 1'b0;
            mid_tag_q      <= {`WC_TAG_W{1'b0}};
            mid_set_q      <= {`WC_IDX_W{1'b0}};
            mid_no_alloc   <= 1'b0;
            rsp_valid      <= 1'b0;
            rsp_rdata      <= {`WC_DATA_W{1'b0}};
            rsp_hit        <= 1'b0;
            rsp_err        <= 1'b0;
        end else begin
            rsp_valid <= 1'b0;
            rsp_err   <= 1'b0;

            // 在途事务期间到达的中途清行脉冲：锁存口径与目标行，供本笔事务裁定
            if ((state != `WC_ST_IDLE) && midinv_valid && mid_match_lat) begin
                mid_pending  <= 1'b1;
                mid_policy_q <= midinv_policy;
                mid_tag_q    <= mid_tgt_tag;
                mid_set_q    <= mid_tgt_set;
            end

            case (state)
                `WC_ST_IDLE: begin
                    mid_pending  <= 1'b0;
                    mid_no_alloc <= 1'b0;
                    if (req_valid) begin
                        lat_op    <= req_op;
                        lat_addr  <= req_addr;
                        lat_wdata <= req_wdata;
                        lat_wstrb <= req_wstrb;
                        // 受理同拍到达的中途清行脉冲：锁存后于查表拍裁定
                        if ((req_op == `WC_OP_READ || req_op == `WC_OP_WRITE)
                            && midinv_valid && mid_match_accept) begin
                            mid_pending  <= 1'b1;
                            mid_policy_q <= midinv_policy;
                            mid_tag_q    <= mid_tgt_tag;
                            mid_set_q    <= mid_tgt_set;
                        end
                        if (req_op == `WC_OP_INV_ADDR) begin
                            state <= `WC_ST_MAINT_INV;
                        end else if (req_op == `WC_OP_FLUSH_ALL) begin
                            state <= `WC_ST_FLUSH_SCAN;
                        end else begin
                            state <= `WC_ST_LOOKUP;
                        end
                    end
                end

                `WC_ST_LOOKUP: begin
                    if (hit_any && wipe_hit_now) begin
                        // 净空口径：当场抹除命中行有效位与脏位（不落盘），按缺失流程回填重走；
                        // 回填不重新分配该行，杜绝“该行仍在命中”的假象。
                        lat_victim_way <= hit_way;
                        mid_no_alloc   <= 1'b1;
                        state          <= `WC_ST_REFILL_REQ;
                    end else if (hit_any) begin
                        rsp_valid <= 1'b1;
                        rsp_hit   <= 1'b1;
                        rsp_rdata <= (lat_op == `WC_OP_READ) ? hit_rdata : {`WC_DATA_W{1'b0}};
                        state     <= `WC_ST_IDLE;
                    end else begin
                        lat_victim_way <= victim_way_comb;
                        if (victim_valid_dirty) begin
                            wb_from_flush <= 1'b0;
                            wb_src_set    <= dec_set;
                            wb_src_way    <= victim_way_comb;
                            wb_load_cnt   <= 2'd0;
                            state         <= `WC_ST_WB_LOAD;
                        end else begin
                            state <= `WC_ST_REFILL_REQ;
                        end
                    end
                end

                `WC_ST_WB_LOAD: begin
                    if (wb_load_cnt == 2'd3) begin
                        wb_load_cnt <= 2'd0;
                        state       <= `WC_ST_WB_REQ;
                    end else begin
                        wb_load_cnt <= wb_load_cnt + 2'd1;
                    end
                end

                `WC_ST_WB_REQ: begin
                    if (wd_timeout_hit) begin
                        state <= `WC_ST_ERR_RSP;
                    end else if (mem_req_ready) begin
                        state <= `WC_ST_WB_WAIT;
                    end
                end

                `WC_ST_WB_WAIT: begin
                    if (wd_timeout_hit) begin
                        state <= `WC_ST_ERR_RSP;
                    end else if (mem_rsp_valid) begin
                        if (mem_rsp_err) begin
                            state <= `WC_ST_ERR_RSP;
                        end else if (wb_last_word) begin
                            if (wb_from_flush) begin
                                state <= `WC_ST_FLUSH_NEXT;
                            end else begin
                                state <= `WC_ST_REFILL_REQ;
                            end
                        end else begin
                            state <= `WC_ST_WB_REQ;
                        end
                    end
                end

                `WC_ST_REFILL_REQ: begin
                    if (wd_timeout_hit) begin
                        state <= `WC_ST_ERR_RSP;
                    end else if (mem_req_ready) begin
                        state <= `WC_ST_REFILL_WAIT;
                    end
                end

                `WC_ST_REFILL_WAIT: begin
                    if (wd_timeout_hit) begin
                        state <= `WC_ST_ERR_RSP;
                    end else if (mem_rsp_valid) begin
                        if (mem_rsp_err) begin
                            state <= `WC_ST_ERR_RSP;
                        end else if (rf_last_word) begin
                            state <= `WC_ST_REFILL_DONE;
                        end else begin
                            state <= `WC_ST_REFILL_REQ;
                        end
                    end
                end

                `WC_ST_REFILL_DONE: begin
                    rsp_valid <= 1'b1;
                    rsp_hit   <= 1'b0;
                    rsp_rdata <= (lat_op == `WC_OP_READ) ? rf_target_word : {`WC_DATA_W{1'b0}};
                    state     <= `WC_ST_IDLE;
                end

                `WC_ST_MAINT_INV: begin
                    rsp_valid <= 1'b1;
                    rsp_hit   <= hit_any;
                    rsp_rdata <= {`WC_DATA_W{1'b0}};
                    state     <= `WC_ST_IDLE;
                end

                `WC_ST_FLUSH_SCAN: begin
                    if (scan_valid_dirty) begin
                        wb_from_flush <= 1'b1;
                        wb_src_set    <= scan_set;
                        wb_src_way    <= scan_way;
                        wb_load_cnt   <= 2'd0;
                        state         <= `WC_ST_WB_LOAD;
                    end else if (scan_at_last) begin
                        rsp_valid <= 1'b1;
                        rsp_hit   <= 1'b0;
                        rsp_rdata <= {`WC_DATA_W{1'b0}};
                        state     <= `WC_ST_IDLE;
                    end
                end

                `WC_ST_FLUSH_NEXT: begin
                    if (scan_at_last) begin
                        rsp_valid <= 1'b1;
                        rsp_hit   <= 1'b0;
                        rsp_rdata <= {`WC_DATA_W{1'b0}};
                        state     <= `WC_ST_IDLE;
                    end else begin
                        state <= `WC_ST_FLUSH_SCAN;
                    end
                end

                `WC_ST_ERR_RSP: begin
                    rsp_valid <= 1'b1;
                    rsp_hit   <= 1'b0;
                    rsp_err   <= 1'b1;
                    rsp_rdata <= {`WC_DATA_W{1'b0}};
                    state     <= `WC_ST_IDLE;
                end

                default: begin
                    state <= `WC_ST_IDLE;
                end
            endcase
        end
    end
endmodule

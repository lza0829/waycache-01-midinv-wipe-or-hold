`include "waycache_defs.vh"

// 下级慢存总线守望单元：监测总线错误应答与握手等待超时，提供粘性异常标志
module bus_watchdog (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        bus_waiting,
    input  wire        bus_progress,
    input  wire        bus_err_in,
    input  wire        err_clear,
    input  wire [15:0] timeout_limit,

    output wire        timeout_hit,
    output reg         err_sticky,
    output reg         err_timeout,
    output reg  [15:0] err_count
);
    reg  [15:0] wait_cycles;
    wire [15:0] eff_limit;

    assign eff_limit   = (timeout_limit == 16'd0) ? `WC_WATCHDOG_LIMIT : timeout_limit;
    assign timeout_hit = bus_waiting && !bus_progress && (wait_cycles >= eff_limit);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wait_cycles <= 16'd0;
            err_sticky  <= 1'b0;
            err_timeout <= 1'b0;
            err_count   <= 16'd0;
        end else begin
            if (!bus_waiting || bus_progress) begin
                wait_cycles <= 16'd0;
            end else if (wait_cycles < 16'hFFFF) begin
                wait_cycles <= wait_cycles + 16'd1;
            end

            if (err_clear) begin
                err_sticky  <= 1'b0;
                err_timeout <= 1'b0;
            end else begin
                if (bus_err_in) begin
                    err_sticky <= 1'b1;
                    err_count  <= err_count + 16'd1;
                end
                if (timeout_hit) begin
                    err_sticky  <= 1'b1;
                    err_timeout <= 1'b1;
                    err_count   <= err_count + 16'd1;
                end
            end
        end
    end
endmodule

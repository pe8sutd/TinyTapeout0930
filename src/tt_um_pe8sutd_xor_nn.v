/*
 * XOR Artificial Neural Network on TinyTapeout (single-file submission)
 *
 * 2-2-1 MLP solving XOR with quantised Q3.2 weights and a piecewise-linear
 * sigmoid, after T. H. Teo, "A Quick Understanding of Artificial Neural
 * Network in Preparation for Integrated Circuits Design" (SSRN 5384544).
 *
 *   ui_in[0] = x1, ui_in[1] = x2
 *   uo_out   = 7-segment {dp,g,f,e,d,c,b,a}: NN output x10 rounded (0..9),
 *              DP on when the output is negative.
 *
 * Modules: tt_um_pe8sutd_xor_nn (top), zhc_to_7seg, xor_neural_network,
 *          mux_multiplier, adder1, sigmoid_a1, fp_multiplier, adder2, sigmoid_a2
 *
 * SPDX-License-Identifier: Apache-2.0
 */

`default_nettype none
/* verilator lint_off DECLFILENAME */  // single-file submission: several modules per file

// =============================================================================
// -----------------------------------------------------------------------------
// tt_um_pe8sutd_xor_nn : TinyTapeout top level for the 2-2-1 XOR ANN
//   ui_in[0] = x1, ui_in[1] = x2   (DIP switches 1 and 2)
//   uo_out   = 7-segment display {dp,g,f,e,d,c,b,a}
//              digit = XOR-NN output zhc rounded to the nearest 0.1 (x10)
//              dp    = on if zhc is negative
//   Purely combinational: clk, rst_n, ena, uio_in are unused.
//   Top module name must match top_module in info.yaml.
// -----------------------------------------------------------------------------
module tt_um_pe8sutd_xor_nn (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered
    input  wire       clk,      // clock (unused)
    input  wire       rst_n     // reset_n (unused)
);
    wire signed [13:0] zhc;     // Q3.10
    wire        [3:0]  digit;

    xor_neural_network u_xor_nn (
        .x1 (ui_in[0]),
        .x2 (ui_in[1]),
        .zhc(zhc)
    );

    zhc_to_7seg u_disp (
        .zhc  (zhc),
        .seg  (uo_out),
        .digit(digit)
    );

    assign uio_out = 8'b0;
    assign uio_oe  = 8'b0;

    // List all unused inputs to prevent warnings
    wire _unused = &{ena, clk, rst_n, ui_in[7:2], uio_in, digit, 1'b0};
endmodule

// =============================================================================
// -----------------------------------------------------------------------------
// zhc_to_7seg : convert the Q3.10 XOR-NN output to ONE seven-segment digit.
//   digit = round(|zhc| * 10)  (nearest tenth, 0..9; values >= 0.95 show 9)
//   DP    = 1 when zhc is negative (sign indicator)
//   seg   = {dp, g, f, e, d, c, b, a}  active-high, TinyTapeout uo_out order
// -----------------------------------------------------------------------------
module zhc_to_7seg (
    input  wire signed [13:0] zhc,   // Q3.10
    output wire        [7:0]  seg,   // {dp,g,f,e,d,c,b,a}
    output wire        [3:0]  digit  // displayed digit (for debug / test)
);
    wire        neg = zhc[13];
    // |zhc| in 15 bits so that -8.0 (14'h2000) does not overflow
    wire [14:0] mag = neg ? (15'd0 - {zhc[13], zhc}) : {1'b0, zhc};
    // mag*10 = (mag<<3) + (mag<<1); add 0.5 LSB (512) for rounding; >>10
    /* verilator lint_off UNUSEDSIGNAL */  // low 10 bits are dropped by the >>10
    wire [18:0] scaled = ({4'b0, mag} << 3) + ({4'b0, mag} << 1) + 19'd512;
    wire [8:0]  tenths = scaled[18:10];
    /* verilator lint_on UNUSEDSIGNAL */
    assign digit = (tenths > 9'd9) ? 4'd9 : tenths[3:0];

    reg [6:0] seg_gfedcba;
    always @(*) begin
        case (digit)
            4'd0: seg_gfedcba = 7'b0111111;
            4'd1: seg_gfedcba = 7'b0000110;
            4'd2: seg_gfedcba = 7'b1011011;
            4'd3: seg_gfedcba = 7'b1001111;
            4'd4: seg_gfedcba = 7'b1100110;
            4'd5: seg_gfedcba = 7'b1101101;
            4'd6: seg_gfedcba = 7'b1111101;
            4'd7: seg_gfedcba = 7'b0000111;
            4'd8: seg_gfedcba = 7'b1111111;
            4'd9: seg_gfedcba = 7'b1101111;
            default: seg_gfedcba = 7'b0000000;
        endcase
    end
    assign seg = {neg, seg_gfedcba};
endmodule

// =============================================================================
// Top-level module for the XOR Neural Network
module xor_neural_network (
    input x1,         // Input bit 1
    input x2,         // Input bit 2
    output signed [13:0] zhc  // Final output (Q3.10)
);

    // Layer 1 Weights and Biases (Q3.2 fixed-point)
    localparam signed [5:0] w1_L1 = 6'b001110;  // 3.50
    localparam signed [5:0] w2_L1 = 6'b011001;  // 6.25
    localparam signed [5:0] w3_L1 = 6'b001111;  // 3.75
    localparam signed [5:0] w4_L1 = 6'b011110;  // 7.50
    localparam signed [5:0] b1_L1 = 6'b101010; // -5.50
    localparam signed [5:0] b2_L1 = 6'b110101; // -2.75

    // Layer 2 Weights and Bias
    // wh1, wh2: Q3.2 (6-bit)
    localparam signed [5:0] wh1_L2 = 6'b100000; // -8.00
    localparam signed [5:0] wh2_L2 = 6'b011111; // 7.75
    // bh: Q3.2 (6-bit)
    localparam signed [5:0] bh_L2  = 6'b110010; // -3.50  (FIX: paper/notebook had 6'b110100 = -3.00)

    // Signals for Layer 1
    wire signed [5:0] x1_w1_mul_L1; // Q3.2
    wire signed [5:0] x2_w3_mul_L1; // Q3.2
    wire signed [5:0] x1_w2_mul_L1; // Q3.2
    wire signed [5:0] x2_w4_mul_L1; // Q3.2

    wire signed [7:0] y1_L1;        // Q5.2 (Output of Layer 1 Adders)
    wire signed [7:0] y2_L1;        // Q5.2

    wire signed [7:0] xh1_L1;       // Q2.5 (Output of Layer 1 Sigmoids)
    wire signed [7:0] xh2_L1;       // Q2.5

    // Signals for Layer 2
    wire signed [13:0] xh1_wh1_mul_L2; // Q6.7 (Output of Layer 2 Multipliers)
    wire signed [13:0] xh2_wh2_mul_L2; // Q6.7

    wire signed [15:0] yh_L2_sum;      // Q8.7 (Output of Layer 2 Adder)

    // Layer 1 Implementation

    // Multiplications using mux_multiplier (input Q3.2, output Q3.2)
    mux_multiplier mul1_L1 (.x(x1), .w(w1_L1), .result(x1_w1_mul_L1));
    mux_multiplier mul2_L1 (.x(x2), .w(w3_L1), .result(x2_w3_mul_L1));
    mux_multiplier mul3_L1 (.x(x1), .w(w2_L1), .result(x1_w2_mul_L1));
    mux_multiplier mul4_L1 (.x(x2), .w(w4_L1), .result(x2_w4_mul_L1));

    // Additions using Adder1 (inputs Q3.2, output Q5.2)
    adder1 adder1_L1 (.a(x1_w1_mul_L1), .b(x2_w3_mul_L1), .c(b1_L1), .sum(y1_L1));
    adder1 adder2_L1 (.a(x1_w2_mul_L1), .b(x2_w4_mul_L1), .c(b2_L1), .sum(y2_L1));


    // Sigmoid activation for Layer 1 (input Q5.2, output Q2.5)
    sigmoid_a1 sigmoid1_L1 (.x(y1_L1), .zh(xh1_L1));
    sigmoid_a1 sigmoid2_L1 (.x(y2_L1), .zh(xh2_L1));


    // Layer 2 Implementation

    // Multiplications using fp_multiplier
    // Input xh is Q2.5 (8-bit), input wh is Q3.2 (6-bit), output product is Q6.7 (14-bit)
    fp_multiplier mul1_L2 (.xh(xh1_L1), .wh(wh1_L2), .product(xh1_wh1_mul_L2));
    fp_multiplier mul2_L2 (.xh(xh2_L1), .wh(wh2_L2), .product(xh2_wh2_mul_L2));

    // Addition using adder2
    // Inputs are Q6.7 (14-bit), bias bh is Q3.2 (6-bit)
    // The adder2 takes three 14-bit inputs (Q6.7) and outputs a 16-bit sum (Q8.7).
    // We need to extend the bias bh (Q3.2, 6-bit) to match the 14-bit input format (Q6.7).
    // Q3.2 (1 sign, 3 integer, 2 fractional) needs to become Q6.7 (1 sign, 6 integer, 7 fractional).
    // This requires extending the integer part by 3 bits and the fractional part by 5 bits (padding with zeros).
    // Since it's two's complement, extend with the sign bit for the integer part.

    wire signed [13:0] bh_L2_extended; // bh extended to Q6.7 (14-bit)
    assign bh_L2_extended = {{3{bh_L2[5]}}, bh_L2, 5'b00000}; // Sign extend integer, zero pad fractional

    // Instantiate adder2 for yh = xh1*wh1 + xh2*wh2 + bh
    // The adder takes three 14-bit inputs (Q6.7). We have two products (14-bit) and one extended bias (14-bit).
    // The output sum is 16-bit (Q8.7).
    adder2 adder1_L2 (.a(xh1_wh1_mul_L2), .b(xh2_wh2_mul_L2), .c(bh_L2_extended), .sum(yh_L2_sum));


    // Sigmoid activation for Layer 2 using sigmoid_a2
    // The sigmoid_a2 module now takes a 16-bit input (Q8.7) and outputs 14-bit (Q3.10).
    // Our yh_L2_sum is 16-bit (Q8.7). This matches the expected input for sigmoid_a2.
    // The output zhc is 14-bit (Q3.10), which matches the module output.

    // Instantiate sigmoid_a2 for the final output (input Q8.7, output Q3.10)
    sigmoid_a2 sigmoid1_L2 (.x(yh_L2_sum), .zhc(zhc));


endmodule

// =============================================================================
module mux_multiplier (
    input x,                  // 1-bit control signal (0 or 1)
    input signed [5:0] w,     // 6-bit input (1 sign, 3 integer, 2 fraction)
    output signed [5:0] result // 6-bit output (same format as input)
);

    // The multiplier is implemented using a multiplexor
    // When x=0, output is 0 (which is equivalent to multiplying by 0)
    // When x=1, output is w (which is equivalent to multiplying by 1)
    assign result = x ? w : 6'b000000;

endmodule

// =============================================================================
module adder1 (
    input [5:0] a, b, c,  // 6-bit inputs: 1 sign, 3 integer, 2 fraction
    output [7:0] sum       // 8-bit output to avoid overflow
);

    // Sign-extend inputs to 8 bits (2 additional sign bits)
    wire [7:0] a_ext = {{2{a[5]}}, a};
    wire [7:0] b_ext = {{2{b[5]}}, b};
    wire [7:0] c_ext = {{2{c[5]}}, c};

    // Continuous assignment for the sum
    assign sum = a_ext + b_ext + c_ext;

endmodule

// =============================================================================
module sigmoid_a1 (
    input signed [7:0] x,  // Q5.2: 1 sign, 5 integer, 2 fractional
    output signed [7:0] zh // Q2.5: 1 sign, 2 integer, 5 fractional
);

// Constants in Q2.5 format
localparam signed [7:0] ZERO  = 8'b00000000;  // 0.0
localparam signed [7:0] HALF  = 8'b00010000;  // 0.5 (16 in decimal)
localparam signed [7:0] ONE   = 8'b00100000;  // 1.0 (32 in decimal)

// Calculate x/8 in Q2.5 format (shift right 3 bits and adjust format)
wire signed [10:0] x_over_8 = {{3{x[7]}}, x[7:0]};  // Arithmetic shift right 3 (keep sign)

// Output assignment
// 0.5 + x/8 computed at 11 bits; only the low 8 bits (Q2.5) are kept,
// which is exact because |x| < 16 in the linear region.
/* verilator lint_off UNUSEDSIGNAL */  // linear[10:8] are sign bits only
wire signed [10:0] linear = {{3{HALF[7]}},HALF} + x_over_8;
/* verilator lint_on UNUSEDSIGNAL */

assign zh = (x >= 8'sd16) ? ONE :        // x >= 4.0 -> 1.0
            (x <= -8'sd16) ? ZERO :      // x <= -4.0 -> 0.0
            linear[7:0];
            // 0.5 + x/8
            // HALF and x_over_8 have different bits
            // should add the extension manually, although will add
            // unsigned number add 0, signed number add sign bit

endmodule

// =============================================================================
module fp_multiplier (
    input signed [7:0] xh,   // 1 sign, 2 integer, 5 fraction
    input signed [5:0] wh,   // 1 sign, 3 integer, 2 fraction
    output signed [13:0] product  // 1 sign, 6 integer, 7 fraction
);

    // Perform signed multiplication (automatically sign-extends)
    assign product = xh * wh;

endmodule

// =============================================================================
module adder2 (
    input signed [13:0] a,  // 14-bit input: 1 sign, 6 integer, 7 fraction
    input signed [13:0] b,  // same format as a
    input signed [13:0] c,  // same format as a
    output signed [15:0] sum  // 16-bit output: 1 sign, 8 integer, 7 fraction
);

    // Signed addition; inputs sign-extended to 16 bits explicitly (lint clean)
    assign sum = {{2{a[13]}}, a} + {{2{b[13]}}, b} + {{2{c[13]}}, c};

endmodule

// =============================================================================
module sigmoid_a2 (
    input signed [15:0] x,  // Q8.7: 1 sign, 8 integer, 7 fractional
    output signed [13:0] zhc // Q3.10: 1 sign, 3 integer, 10 fractional
);

// Constants in Q8.7 format for comparison
localparam signed [15:0] POS_FOUR = 16'sd512;  // +4.0 in Q8.7
localparam signed [15:0] NEG_FOUR = -16'sd512; // -4.0 in Q8.7

// Constants in Q3.10 format for output
localparam signed [13:0] ZERO_Q3_10  = 14'b00000000000000;  // 0.0
localparam signed [13:0] HALF_Q3_10  = 14'b00001000000000;  // 0.5 (512 in decimal)
localparam signed [13:0] ONE_Q3_10   = 14'b00010000000000;  // 1.0 (1024 in decimal)

// The x/8 term in Q3.10 format is represented by the 14-bit value x[13:0].
wire signed [13:0] x_over_8_q3_10 = x[13:0];

// The linear calculation is 0.5 (Q3.10) + x/8 (Q3.10).
// Both terms are now in Q3.10 format (14 bits).
// We can add them directly. The sum will be in Q3.10 (14 bits).
wire signed [13:0] linear_output = HALF_Q3_10 + x_over_8_q3_10;

// Output assignment
assign zhc = (x >= POS_FOUR) ? ONE_Q3_10 :        // x >= 4.0 -> 1.0
            (x <= NEG_FOUR) ? ZERO_Q3_10 :      // x <= -4.0 -> 0.0
            linear_output;
            // 0.5 + x/8 in Q3.10

endmodule

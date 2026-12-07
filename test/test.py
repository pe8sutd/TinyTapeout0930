# SPDX-FileCopyrightText: © 2024 Tiny Tapeout
# SPDX-License-Identifier: Apache-2.0
#
# cocotb test for tt_um_pe8sutd_xor_nn: XOR ANN with a 7-segment display output.
# Runs on both RTL and the gate-level netlist (only top-level ports are used).

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer

# 7-segment patterns {g,f,e,d,c,b,a} for digits 0..9 (active high)
SEG = [0x3F, 0x06, 0x5B, 0x4F, 0x66, 0x6D, 0x7D, 0x07, 0x7F, 0x6F]
SEG_TO_DIGIT = {p: d for d, p in enumerate(SEG)}


def nn_zhc(x1, x2):
    """Bit-exact model of the fixed-point XOR network, returns Q3.10 integer."""
    y1 = 14 * x1 + 15 * x2 - 22           # Q5.2  (w1=3.50 w3=3.75 b1=-5.50)
    y2 = 25 * x1 + 30 * x2 - 11           # Q5.2  (w2=6.25 w4=7.50 b2=-2.75)
    sig1 = lambda y: 32 if y >= 16 else 0 if y <= -16 else 16 + y      # Q2.5
    h1, h2 = sig1(y1), sig1(y2)
    yh = -32 * h1 + 31 * h2 - 14 * 32     # Q8.7  (wh1=-8.00 wh2=7.75 bh=-3.50)
    return 1024 if yh >= 512 else 0 if yh <= -512 else 512 + yh       # Q3.10


def expected_display(z):
    digit = min((abs(z) * 10 + 512) // 1024, 9)   # nearest 0.1, saturate at 9
    dp = 1 if z < 0 else 0
    return digit, (dp << 7) | SEG[digit]


@cocotb.test()
async def test_project(dut):
    dut._log.info("Start")
    clock = Clock(dut.clk, 10, unit="us")
    cocotb.start_soon(clock.start())

    dut._log.info("Reset")
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1

    dut._log.info("Test XOR NN with 7-segment output")
    for x1 in (0, 1):
        for x2 in (0, 1):
            z = nn_zhc(x1, x2)
            digit, pattern = expected_display(z)
            # the unused inputs ui_in[7:2] must not change the result
            for upper in (0x00, 0x2A, 0x3F):
                dut.ui_in.value = (upper << 2) | (x2 << 1) | x1
                await ClockCycles(dut.clk, 1)
                await Timer(1, unit="us")
                uo = int(dut.uo_out.value)
                dut._log.info(f"x1={x1} x2={x2} ui_in={int(dut.ui_in.value):08b} "
                              f"zhc={z/1024:.4f} uo_out={uo:08b} "
                              f"display='{SEG_TO_DIGIT.get(uo & 0x7F, '?')}' dp={uo >> 7}")
                assert uo == pattern, f"uo_out {uo:08b} != expected {pattern:08b}"
                assert int(dut.uio_oe.value) == 0
                assert int(dut.uio_out.value) == 0
            # XOR decision: displayed digit >= 6 (i.e. zhc > ~0.55) means logic 1
            assert (digit >= 6) == bool(x1 ^ x2), f"XOR({x1},{x2}) wrong: digit {digit}"
    dut._log.info("All XOR cases passed")

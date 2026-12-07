<!---
This file is used to generate your project datasheet.
-->

## How it works

A 2-2-1 multilayer perceptron that solves XOR, built in fixed-point hardware
(after T. H. Teo, "A Quick Understanding of Artificial Neural Network in
Preparation for Integrated Circuits Design", SSRN 5384544).

- Layer 1: y = w·x + b with Q3.2 weights. Because x1 and x2 are single bits,
  the multipliers are multiplexers. The sigmoid is approximated as 0.5 + y/8,
  clamped to 0..1 (output Q2.5).
- Layer 2: yh = wh1·xh1 + wh2·xh2 + bh (Q8.7), then the same approximate
  sigmoid (output zhc in Q3.10).
- Quantised weights: w1=3.50, w2=6.25, w3=3.75, w4=7.50, b1=-5.50, b2=-2.75,
  wh1=-8.00, wh2=7.75, bh=-3.50.

The output zhc is shown as one digit on the 7-segment display:
digit = round(|zhc| × 10), so the output to the nearest 0.1 (0.95 and above show 9).
The decimal point lights if zhc is negative. The design is purely combinational.

| x1 | x2 | zhc   | Display | XOR |
|----|----|-------|---------|-----|
| 0  | 0  | 0.214 | 2       | 0   |
| 0  | 1  | 0.750 | 8       | 1   |
| 1  | 0  | 0.721 | 7       | 1   |
| 1  | 1  | 0.313 | 3       | 0   |

## How to test

Set x1 with input switch `ui[0]` and x2 with `ui[1]`, then read the 7-segment
display. A digit of 6 or more means XOR = 1; 5 or less means XOR = 0.
No clock or reset is needed.

## External hardware

None. Uses the on-board DIP switches and 7-segment display.

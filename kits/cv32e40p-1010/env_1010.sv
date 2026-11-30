// Formal environment for cv32e40p PR #1073 (issue #1010), for SymbiYosys + yosys-slang.
// One-for-one translation of the ACTIVE assumes in openhwfoundation/cv32e40p
// scripts/formal/src (dev): cv32e40p_assert.sv assume_no_scan, insn_assert.sv and
// data_assert.sv OBI assumes, insn_assert.sv assume_no_csr_write_to_hwloop.
// `ifndef MINIMAL_ENV drops the hwloop-CSR assume for the "fewer assumptions" run.
module env_upstream import cv32e40p_pkg::*; (
  input logic clk_i, rst_ni, scan_cg_en_i,
  input logic instr_req_o, instr_gnt_i, instr_rvalid_i, input logic [31:0] instr_rdata_i,
  input logic data_req_o, data_gnt_i, data_rvalid_i);
  reg init = 1'b1;
  always @(posedge clk_i) init <= 1'b0;
  always @(*) if (init) assume (!rst_ni);        // reset in cycle 0 (Questa does this itself)

  int i_cnt, d_cnt;                               // same helper counters as upstream
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) i_cnt <= 0;
    else if (instr_req_o & instr_gnt_i & instr_rvalid_i) i_cnt <= i_cnt;
    else if (instr_req_o & instr_gnt_i) i_cnt <= i_cnt + 1;
    else if (instr_rvalid_i) i_cnt <= i_cnt - 1;
  always_ff @(posedge clk_i or negedge rst_ni)
    if (!rst_ni) d_cnt <= 0;
    else if (data_req_o & data_gnt_i & data_rvalid_i) d_cnt <= d_cnt;
    else if (data_req_o & data_gnt_i) d_cnt <= d_cnt + 1;
    else if (data_rvalid_i) d_cnt <= d_cnt - 1;

  always @(*) begin
    assume (scan_cg_en_i == 1'b0);                // assume_no_scan (no disable iff upstream)
    if (rst_ni) begin
      assume (!(!instr_req_o && instr_gnt_i));
      assume (!(i_cnt < 1 && instr_rvalid_i));
      assume (!(!data_req_o && data_gnt_i));
      assume (!(d_cnt < 1 && data_rvalid_i));
`ifndef MINIMAL_ENV
      if (instr_rdata_i[6:0] == OPCODE_SYSTEM)
        assume ((instr_rdata_i[31:20] != 12'hCC0) && (instr_rdata_i[31:20] != 12'hCC1) &&
                (instr_rdata_i[31:20] != 12'hCC2) && (instr_rdata_i[31:20] != 12'hCC4) &&
                (instr_rdata_i[31:20] != 12'hCC5) && (instr_rdata_i[31:20] != 12'hCC6));
`endif
    end
  end
endmodule
bind cv32e40p_top env_upstream u_env (.*);

// The PR property, as an immediate assertion: (ctrl_fsm_cs == DECODE_HWLOOP) |-> ~(step & ~debug_mode_q)
module chk_1010 import cv32e40p_pkg::*; (
  input logic clk_i, rst_ni, debug_single_step_i, debug_mode_q, input ctrl_state_e ctrl_fsm_cs);
  always @(*) if (rst_ni) begin
    a_unreachable_ctrl_850: assert (!((ctrl_fsm_cs == DECODE_HWLOOP) && (debug_single_step_i && !debug_mode_q)));
    c_hwloop_state:        cover (ctrl_fsm_cs == DECODE_HWLOOP);            // antecedent reachable
    c_step_outside_debug:  cover (debug_single_step_i && !debug_mode_q);    // consequent's other half reachable
  end
endmodule
bind cv32e40p_controller chk_1010 u_chk_1010 (.clk_i(clk), .rst_ni(rst_n), .*);

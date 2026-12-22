-- Minimal stand-in for the two IEEE VITAL types used by unisim_VPKG.vhd,
-- for GHDL builds that ship without the VITAL packages (e.g. Ubuntu).
package vital_stub is
  type VitalTableSymbolType is ('/', '\', 'P', 'N', 'r', 'f', 'p', 'n', 'R', 'F',
                                '^', 'v', 'E', 'A', 'D', '*', 'X', '0', '1', '-',
                                'B', 'Z', 'S');
  type VitalStateTableType is array (natural range <>, natural range <>) of VitalTableSymbolType;
end package;

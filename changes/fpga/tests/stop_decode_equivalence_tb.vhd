library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity stop_decode_equivalence_tb is
end entity;

architecture test of stop_decode_equivalence_tb is
    signal DInst, IR, selected_opcode : std_logic_vector(7 downto 0);
    signal ISet : std_logic_vector(1 downto 0);
    signal MCycle : std_logic_vector(2 downto 0);
    signal updateIR, derived_stop, microcode_stop : std_logic;
begin
    selected_opcode <= DInst when updateIR = '1' else IR;
    reference_decode : entity work.T80_MCode
        generic map (Mode => 3)
        port map (IR => selected_opcode, ISet => ISet, MCycle => MCycle,
                  F => (others => '0'), NMICycle => '0', IntCycle => '0',
                  XY_State => "00", I_DJNZ => microcode_stop);
    candidate_decode : entity work.gb_stop_test_subject
        port map (DInst => DInst, IR => IR, ISet => ISet,
                  updateIR => updateIR, Stop => derived_stop);
    process
    begin
        for instruction_set in 0 to 3 loop
            ISet <= std_logic_vector(to_unsigned(instruction_set, 2));
            for use_live in std_logic range '0' to '1' loop
                updateIR <= use_live;
                for stored in 0 to 255 loop
                    IR <= std_logic_vector(to_unsigned(stored, 8));
                    for live in 0 to 255 loop
                        DInst <= std_logic_vector(to_unsigned(live, 8));
                        MCycle <= std_logic_vector(to_unsigned((stored + live) mod 8, 3));
                        wait for 1 ns;
                        assert derived_stop = microcode_stop report "STOP decode changed" severity failure;
                    end loop;
                end loop;
            end loop;
        end loop;
        report "PASS STOP decode matches Game Boy microcode for 524288 stored/live opcode and ISet selections";
        std.env.finish;
    end process;
end architecture;

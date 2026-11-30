library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_restoring_division_32bit is
end tb_restoring_division_32bit;

architecture Behavioral of tb_restoring_division_32bit is

    signal clk      : STD_LOGIC := '0';
    signal rst      : STD_LOGIC := '0';
    signal start    : STD_LOGIC := '0';

    signal a        : STD_LOGIC_VECTOR(31 downto 0) := (others => '0');
    signal b        : STD_LOGIC_VECTOR(31 downto 0) := (others => '0');

    signal q        : STD_LOGIC_VECTOR(31 downto 0);
    signal r        : STD_LOGIC_VECTOR(32 downto 0);

    signal done     : STD_LOGIC;
    signal div_zero : STD_LOGIC;
    signal overflow : STD_LOGIC;

begin

    --generez ceasul de 100 MHz
    clk <= not clk after 5 ns;

    --conectez modulul testat
    DUT: entity work.restoring_division_32bit
        port map (
            clk      => clk,
            rst      => rst,
            start    => start,

            a        => a,
            b        => b,

            q        => q,
            r        => r,

            done     => done,
            div_zero => div_zero,
            overflow => overflow
        );

    --rulez testele pentru impartire
    stimulus: process

        procedure test_impartire(
            constant nume          : in STRING;
            constant operand_a     : in STD_LOGIC_VECTOR(31 downto 0);
            constant operand_b     : in STD_LOGIC_VECTOR(31 downto 0);
            constant rezultat_q    : in STD_LOGIC_VECTOR(31 downto 0);
            constant rezultat_r    : in INTEGER;
            constant rezultat_zero : in STD_LOGIC;
            constant rezultat_ovf  : in STD_LOGIC
        ) is

            variable terminat : BOOLEAN := FALSE;

        begin

            report "START TEST: " & nume severity note;

            --pregatesc operanzii si pornesc impartirea
            wait until falling_edge(clk);

            a <= operand_a;
            b <= operand_b;
            start <= '1';

            --modulul accepta cererea pe frontul crescator
            wait until rising_edge(clk);
            wait for 1 ns;

            start <= '0';

            --astept terminarea operatiei
            --verific si cazul impartirii la zero
            terminat := (done = '1');

            for i in 0 to 55 loop

                exit when terminat;

                wait until rising_edge(clk);
                wait for 1 ns;

                if done = '1' then
                    terminat := TRUE;
                end if;

            end loop;

            --verific daca operatia s-a terminat
            assert terminat
                report "FAIL: timeout la testul " & nume
                severity failure;

            --verific rezultatul impartirii
            assert q = rezultat_q
                report "FAIL: cat incorect la testul " & nume
                severity failure;

            --verific restul semnat
            --restul este calculat pe operanzii interni scalati
            assert signed(r) = to_signed(rezultat_r, 33)
                report "FAIL: rest incorect la testul " & nume
                severity failure;

            --verific impartirea la zero
            assert div_zero = rezultat_zero
                report "FAIL: div_zero incorect la testul " & nume
                severity failure;

            --verific depasirea domeniului
            assert overflow = rezultat_ovf
                report "FAIL: overflow incorect la testul " & nume
                severity failure;

            --afisez rezultatul testului
            report "PASS: " & nume severity note;

            --verific dezactivarea semnalului done
            wait until done = '0' for 20 ns;

            assert done = '0'
                report "FAIL: done nu s-a dezactivat dupa " & nume
                severity failure;

            wait until falling_edge(clk);

        end procedure;

    begin

        --resetez modulul la inceput
        rst <= '1';
        wait for 20 ns;

        wait until falling_edge(clk);
        rst <= '0';

        --teste simple de impartire

        --TEST 1: 6.0 / 2.0 = 3.0
        test_impartire(
            "6 / 2",
            x"00060000", x"00020000",
            x"00030000",
            0, '0', '0'
        );

        --TEST 2: 0.0 / 3.0 = 0.0
        test_impartire(
            "0 / 3",
            x"00000000", x"00030000",
            x"00000000",
            0, '0', '0'
        );

        --TEST 3: 1.0 / 1.0 = 1.0
        test_impartire(
            "1 / 1",
            x"00010000", x"00010000",
            x"00010000",
            0, '0', '0'
        );

        --teste pentru rest si semne

        --TEST 4: 2.0 / 3.0
        --verific catul trunchiat si restul intern
        test_impartire(
            "2 / 3",
            x"00020000", x"00030000",
            x"0000AAAA",
            131072, '0', '0'
        );

        --TEST 5: -2.0 / 3.0
        test_impartire(
            "-2 / 3",
            x"FFFE0000", x"00030000",
            x"FFFF5556",
            -131072, '0', '0'
        );

        --TEST 6: 2.0 / -3.0
        test_impartire(
            "2 / -3",
            x"00020000", x"FFFD0000",
            x"FFFF5556",
            131072, '0', '0'
        );

        --TEST 7: -2.0 / -3.0
        test_impartire(
            "-2 / -3",
            x"FFFE0000", x"FFFD0000",
            x"0000AAAA",
            -131072, '0', '0'
        );

        --teste cu valori fractionare

        --TEST 8: 0.5 / 0.5 = 1.0
        test_impartire(
            "0.5 / 0.5",
            x"00008000", x"00008000",
            x"00010000",
            0, '0', '0'
        );

        --TEST 9: 1.0 / 3.0
        --rezultatul este trunchiat
        test_impartire(
            "1 / 3",
            x"00010000", x"00030000",
            x"00005555",
            65536, '0', '0'
        );

        --TEST 10: -1.0 / 3.0
        test_impartire(
            "-1 / 3",
            x"FFFF0000", x"00030000",
            x"FFFFAAAB",
            -65536, '0', '0'
        );

        --TEST 11: 0.5 / 2.0 = 0.25
        test_impartire(
            "0.5 / 2",
            x"00008000", x"00020000",
            x"00004000",
            0, '0', '0'
        );

        --TEST 12: 3.0 / 0.5 = 6.0
        test_impartire(
            "3 / 0.5",
            x"00030000", x"00008000",
            x"00060000",
            0, '0', '0'
        );

        --TEST 13: -0.5 / 0.5 = -1.0
        test_impartire(
            "-0.5 / 0.5",
            x"FFFF8000", x"00008000",
            x"FFFF0000",
            0, '0', '0'
        );

        --teste pentru limitele formatului Q15.16

        --TEST 14: valoarea maxima pozitiva / 1.0
        test_impartire(
            "MAX / 1",
            x"7FFFFFFF", x"00010000",
            x"7FFFFFFF",
            0, '0', '0'
        );

        --TEST 15: valoarea minima negativa / 1.0
        test_impartire(
            "MIN / 1",
            x"80000000", x"00010000",
            x"80000000",
            0, '0', '0'
        );

        --TEST 16: MIN / -1 depaseste domeniul pozitiv
        test_impartire(
            "MIN / -1",
            x"80000000", x"FFFF0000",
            x"7FFFFFFF",
            0, '0', '1'
        );

        --TEST 17: 1.0 / cel mai mic numar pozitiv
        --rezultatul depaseste domeniul Q15.16
        test_impartire(
            "1 / LSB",
            x"00010000", x"00000001",
            x"7FFFFFFF",
            0, '0', '1'
        );

        --TEST 18: -1.0 / cel mai mic numar pozitiv
        test_impartire(
            "-1 / LSB",
            x"FFFF0000", x"00000001",
            x"80000000",
            0, '0', '1'
        );

        --TEST 19: MIN / MIN = 1.0
        test_impartire(
            "MIN / MIN",
            x"80000000", x"80000000",
            x"00010000",
            0, '0', '0'
        );

        --TEST 20: MAX / MAX = 1.0
        test_impartire(
            "MAX / MAX",
            x"7FFFFFFF", x"7FFFFFFF",
            x"00010000",
            0, '0', '0'
        );

        --TEST 21: cel mai mic numar pozitiv / 1.0
        test_impartire(
            "LSB / 1",
            x"00000001", x"00010000",
            x"00000001",
            0, '0', '0'
        );

        --TEST 22: cel mai mic numar pozitiv / acelasi numar
        test_impartire(
            "LSB / LSB",
            x"00000001", x"00000001",
            x"00010000",
            0, '0', '0'
        );

        --TEST 23: valoarea imediat peste limita negativa / 1.0
        test_impartire(
            "MIN_PLUS_LSB / 1",
            x"80000001", x"00010000",
            x"80000001",
            0, '0', '0'
        );

        --test pentru impartirea la zero

        --TEST 24: 6.0 / 0.0
        test_impartire(
            "6 / 0",
            x"00060000", x"00000000",
            x"00000000",
            0, '1', '0'
        );

        --TEST 25: verific functionarea dupa impartirea la zero
        test_impartire(
            "6 / 2 dupa impartire la zero",
            x"00060000", x"00020000",
            x"00030000",
            0, '0', '0'
        );

        --afisez rezultatul final
        report "TOATE CELE 25 TESTE AU TRECUT."
            severity note;

        wait;

    end process;

end Behavioral;
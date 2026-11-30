library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity variance_engine_radix4_tb is
end variance_engine_radix4_tb;

architecture Simulation of variance_engine_radix4_tb is
    constant CLK_PERIOD : time := 10 ns;
    signal clk : std_logic := '0';
    signal rst : std_logic := '1';
    signal start : std_logic := '0';
    signal m2_in : std_logic_vector(63 downto 0) := (others => '0');
    signal count_in : std_logic_vector(31 downto 0) := (others => '0');
    signal variance_out : std_logic_vector(31 downto 0);
    signal busy : std_logic;
    signal done : std_logic;
    signal sim_done : std_logic := '0';

    function q31_32_integer(v : natural) return std_logic_vector is
        variable wide_v : unsigned(63 downto 0);
    begin
        wide_v := shift_left(to_unsigned(v, 64), 32);
        return std_logic_vector(wide_v);
    end function;

begin
    clocking : process
    begin
        while sim_done = '0' loop
            clk <= '0'; wait for CLK_PERIOD / 2;
            clk <= '1'; wait for CLK_PERIOD / 2;
        end loop;
        wait;
    end process;

    dut : entity work.variance_engine_radix4
        port map (
            clk => clk,
            rst => rst,
            start => start,
            m2_in => m2_in,
            count_in => count_in,
            variance_out => variance_out,
            busy => busy,
            done => done
        );

    stimulus : process
        variable cycles : natural;

        procedure run_case(
            constant label_text : in string;
            constant m2_value : in std_logic_vector(63 downto 0);
            constant count_value : in natural;
            constant expected : in std_logic_vector(31 downto 0);
            constant expect_long_division : in boolean := true
        ) is
            variable measured_cycles : natural := 0;
        begin
            wait until falling_edge(clk);
            m2_in <= m2_value;
            count_in <= std_logic_vector(to_unsigned(count_value, 32));
            start <= '1';
            wait until rising_edge(clk);
            wait until falling_edge(clk);
            start <= '0';

            --pentru count = 0, done poate fi deja activat.
            --verific semnalul inainte sa intru in bucla de asteptare.
            if done = '0' then
                loop
                    wait until rising_edge(clk);
                    measured_cycles := measured_cycles + 1;

                    wait until falling_edge(clk);
                    exit when done = '1';
                end loop;
            end if;

            assert variance_out = expected
                report label_text &
                       ": expected decimal " &
                       integer'image(to_integer(unsigned(expected))) &
                       ", got decimal " &
                       integer'image(to_integer(unsigned(variance_out)))
                severity failure;

            if expect_long_division then
                assert measured_cycles = 32
                    report label_text & ": expected 32 radix-4 iterations, got " &
                           integer'image(measured_cycles)
                    severity failure;
            end if;

            report label_text & ": PASS; cycles=" & integer'image(measured_cycles)
                severity note;
        end procedure;
    begin
        wait for 4 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';

        --TEST 1: M2 si count sunt zero
        run_case("TEST 1 - zero M2, zero count", (others => '0'), 0, x"00000000", false);

        --TEST 2: M2 zero si count diferit de zero
        run_case("TEST 2 - zero M2, nonzero count", (others => '0'), 5, x"00000000");

        --TEST 3: M2=50 si count=2, varianta este 25
        run_case("TEST 3 - M2=50, count=2 gives variance=25",
                 q31_32_integer(50), 2, x"00190000");

        --TEST 4: M2=200 si count=3, verific trunchierea Q15.16
        run_case("TEST 4 - M2=200, count=3 truncates Q15.16",
                 q31_32_integer(200), 3, x"0042AAAA");

        --TEST 5: M2=2 si count=4, varianta este 0.5
        run_case("TEST 5 - M2=2, count=4 gives variance=0.5",
                 q31_32_integer(2), 4, x"00008000");

        --TEST 6: M2=50 si count=1, varianta este 50
        run_case("TEST 6 - M2=50, count=1 gives variance=50",
                 q31_32_integer(50), 1, x"00320000");

        --TEST 7: verific saturarea la overflow pozitiv
        run_case("TEST 7 - positive overflow saturates",
                 q31_32_integer(40000), 1, x"7FFFFFFF");

        report "ALL VARIANCE RADIX-4 TESTS PASSED" severity note;
        sim_done <= '1';
        wait;
    end process;
end Simulation;
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity sliding_zscore_axi_wrapper_parallel_radix4_tb is
end sliding_zscore_axi_wrapper_parallel_radix4_tb;

architecture Simulation of sliding_zscore_axi_wrapper_parallel_radix4_tb is
    constant CLK_PERIOD : time := 10 ns;

    signal clk            : std_logic := '0';
    signal aresetn        : std_logic := '0';
    signal s_tdata        : std_logic_vector(31 downto 0) := (others => '0');
    signal s_tvalid       : std_logic := '0';
    signal s_tready       : std_logic;
    signal window_size    : std_logic_vector(15 downto 0) := (others => '0');
    signal threshold      : std_logic_vector(31 downto 0) := (others => '0');
    signal m_tdata        : std_logic_vector(71 downto 0);
    signal m_tvalid       : std_logic;
    signal m_tready       : std_logic := '0';
    signal sim_done       : std_logic := '0';

    function q15_16(v : integer) return std_logic_vector is
    begin
        return std_logic_vector(to_signed(v * 65536, 32));
    end function;

begin
    clocking : process
    begin
        while sim_done = '0' loop
            clk <= '0';
            wait for CLK_PERIOD / 2;
            clk <= '1';
            wait for CLK_PERIOD / 2;
        end loop;
        wait;
    end process;

    dut : entity work.sliding_zscore_axi_wrapper_parallel_radix4
        generic map (MAX_WINDOW => 4)
        port map (
            clk             => clk,
            aresetn         => aresetn,
            s_axis_tdata    => s_tdata,
            s_axis_tvalid   => s_tvalid,
            s_axis_tready   => s_tready,
            window_size_in  => window_size,
            threshold_in    => threshold,
            m_axis_tdata    => m_tdata,
            m_axis_tvalid   => m_tvalid,
            m_axis_tready   => m_tready
        );

    stimulus : process
        procedure transact(
            constant input_sample      : in std_logic_vector(31 downto 0);
            constant n_value           : in natural;
            constant threshold_value   : in integer;
            constant expected_valid    : in std_logic;
            constant expected_anomaly  : in std_logic;
            constant expected_stdzero  : in std_logic;
            constant expected_cfg_err  : in std_logic;
            constant expected_warmup   : in std_logic;
            constant check_exact_z     : in boolean;
            constant expected_z        : in std_logic_vector(31 downto 0);
            constant hold_backpressure : in boolean;
            constant label_text        : in string
        ) is
            variable packet_before : std_logic_vector(71 downto 0);
            variable status_bits   : std_logic_vector(7 downto 0);
        begin
            wait until falling_edge(clk);
            s_tdata <= input_sample;
            window_size <= std_logic_vector(to_unsigned(n_value, 16));
            threshold <= q15_16(threshold_value);
            s_tvalid <= '1';
            m_tready <= '0';

            --mentin valid pana cand datele sunt acceptate.
            loop
                wait until rising_edge(clk);
                exit when s_tready = '1';
            end loop;

            wait until falling_edge(clk);
            s_tvalid <= '0';

            --astept rezultatul cu TREADY pe 0.
            loop
                wait until rising_edge(clk);
                wait for 1 ns;
                exit when m_tvalid = '1';
            end loop;

            packet_before := m_tdata;
            status_bits := packet_before(7 downto 0);

            assert packet_before(71 downto 40) = input_sample
                report "Original sample mismatch: " & label_text severity failure;
            assert status_bits(1) = expected_valid
                report "z_score_valid mismatch: " & label_text severity failure;
            assert status_bits(0) = expected_anomaly
                report "anomaly flag mismatch: " & label_text severity failure;
            assert status_bits(2) = expected_stdzero
                report "stddev_zero mismatch: " & label_text severity failure;
            assert status_bits(4) = expected_cfg_err
                report "config_error mismatch: " & label_text severity failure;
            assert status_bits(5) = expected_warmup
                report "warmup flag mismatch: " & label_text severity failure;

            if check_exact_z then
                assert packet_before(39 downto 8) = expected_z
                    report "Z-Score mismatch: " & label_text severity failure;
            end if;

            if hold_backpressure then
                for i in 1 to 3 loop
                    wait until rising_edge(clk);
                    wait for 1 ns;
                    assert m_tvalid = '1'
                        report "TVALID dropped under backpressure: " & label_text severity failure;
                    assert m_tdata = packet_before
                        report "TDATA changed under backpressure: " & label_text severity failure;
                end loop;
            end if;

            wait until falling_edge(clk);
            m_tready <= '1';
            wait until rising_edge(clk);
            wait for 1 ns;
            report label_text & ": PASS" severity note;
        end procedure;

    begin
        wait for 4 * CLK_PERIOD;
        wait until falling_edge(clk);
        aresetn <= '1';

        --primele N esantioane formeaza fereastra initiala.
        transact(q15_16(10), 3, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 1 - first sample is warm-up");
        transact(q15_16(20), 3, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 2 - second sample is warm-up");
        transact(q15_16(30), 3, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 3 - Nth sample completes baseline");

        --valoarea 100 este anomalie si nu trebuie adaugata in fereastra [10,20,30].
        transact(q15_16(100), 3, 3, '1', '1', '0', '0', '0', false, q15_16(0), true,
                 "TEST 4 - anomaly is reported and excluded, with AXI backpressure");

        --daca 100 a fost exclus, media ramane 20 si scorul pentru 20 este zero.
        --esantionul 20 este normal si este adaugat in fereastra.
        transact(q15_16(20), 3, 3, '1', '0', '0', '0', '0', true, q15_16(0), false,
                 "TEST 5 - next score proves anomalous sample was excluded");

        --schimbarea lui N la 2 porneste o fereastra noua.
        transact(q15_16(70), 2, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 6 - N change restarts warm-up");
        transact(q15_16(72), 2, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 7 - second sample completes N=2 baseline");

        --pentru [70,72], media este 71 si deviatia standard este 1.
        --comparatia este stricta, deci Z egal cu pragul nu este anomalie.
        transact(q15_16(74), 2, 3, '1', '0', '0', '0', '0', true, q15_16(3), false,
                 "TEST 8 - Z-Score exactly equals threshold");

        --dupa acceptarea lui 74, fereastra devine [72,74].
        --pentru 80, scorul Z este 7 si esantionul este anomalie.
        transact(q15_16(80), 2, 3, '1', '1', '0', '0', '0', false, q15_16(0), false,
                 "TEST 9 - anomaly in the refreshed window");

        --schimb N la 3 si folosesc valori egale pentru a testa varianta zero.
        transact(q15_16(10), 3, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 10 - reconfiguration warm-up starts again");
        transact(q15_16(10), 3, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 11 - second equal sample is warm-up");
        transact(q15_16(10), 3, 3, '0', '0', '0', '0', '1', false, q15_16(0), false,
                 "TEST 12 - equal values complete zero-variance baseline");
        transact(q15_16(10), 3, 3, '0', '0', '1', '0', '0', true, q15_16(0), false,
                 "TEST 13 - sigma zero and x equals mean");
        transact(q15_16(20), 3, 3, '0', '1', '1', '0', '0', false, q15_16(0), false,
                 "TEST 14 - sigma zero and x differs from mean is excluded");

        --configuratiile invalide trebuie respinse fara actualizarea statisticilor.
        transact(q15_16(123), 1, 3, '0', '0', '0', '1', '0', false, q15_16(0), false,
                 "TEST 15 - N=1 rejected");
        transact(q15_16(123), 3, -1, '0', '0', '0', '1', '0', false, q15_16(0), false,
                 "TEST 16 - negative threshold rejected");

        report "ALL PARALLEL WRAPPER FUNCTIONAL TESTS PASSED" severity note;
        sim_done <= '1';
        wait;
    end process;
end Simulation;
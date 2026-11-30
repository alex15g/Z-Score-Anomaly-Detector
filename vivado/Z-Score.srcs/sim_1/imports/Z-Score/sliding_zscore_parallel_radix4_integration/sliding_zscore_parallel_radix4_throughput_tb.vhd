library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--masor performanta wrapperului AXI
--verific intervalul dintre esantioane si latenta

entity sliding_zscore_parallel_radix4_throughput_tb is
end sliding_zscore_parallel_radix4_throughput_tb;

architecture Simulation of sliding_zscore_parallel_radix4_throughput_tb is
    constant CLK_PERIOD     : time := 10 ns;
    constant TARGET_SAMPLES : natural := 20;
    constant WINDOW_N       : natural := 4;

    signal clk          : std_logic := '0';
    signal sim_done     : std_logic := '0';
    signal aresetn      : std_logic := '0';

    signal s_tdata      : std_logic_vector(31 downto 0) := (others => '0');
    signal s_tvalid     : std_logic := '0';
    signal s_tready     : std_logic;
    signal window_size  : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(WINDOW_N, 16));
    signal threshold    : std_logic_vector(31 downto 0) := std_logic_vector(to_signed(3 * 65536, 32));

    signal m_tdata      : std_logic_vector(71 downto 0);
    signal m_tvalid     : std_logic;
    signal m_tready     : std_logic := '1';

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
        generic map (MAX_WINDOW => WINDOW_N)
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

    stimulus_and_measurement : process
        variable cycle_count        : natural := 0;
        variable accepted_count     : natural := 0;
        variable output_count       : natural := 0;
        variable input_stall_cycles : natural := 0;

        variable last_accept_cycle  : natural := 0;
        variable gap                : natural := 0;
        variable min_gap            : natural := 0;
        variable max_gap            : natural := 0;
        variable sum_gap            : natural := 0;

        variable pending             : boolean := false;
        variable pending_cycle       : natural := 0;
        variable latency             : natural := 0;
        variable min_latency         : natural := 0;
        variable max_latency         : natural := 0;
        variable sum_latency         : natural := 0;

        variable accepted_this_cycle : boolean := false;
        variable elapsed             : natural := 0;
    begin
        --tin resetul activ, apoi pornesc transmiterea continua.
        wait for 4 * CLK_PERIOD;
        wait until falling_edge(clk);
        aresetn <= '1';
        s_tvalid <= '1';
        s_tdata <= q15_16(10);
        m_tready <= '1';

        --mentin valid activ si schimb data doar dupa acceptarea esantionului.
        while output_count < TARGET_SAMPLES and cycle_count < 200000 loop
            wait until rising_edge(clk);
            cycle_count := cycle_count + 1;
            accepted_this_cycle := false;

            if s_tvalid = '1' and s_tready = '1' then
                accepted_this_cycle := true;

                if accepted_count > 0 then
                    gap := cycle_count - last_accept_cycle;
                    sum_gap := sum_gap + gap;
                    if accepted_count = 1 then
                        min_gap := gap;
                        max_gap := gap;
                    else
                        if gap < min_gap then min_gap := gap; end if;
                        if gap > max_gap then max_gap := gap; end if;
                    end if;
                end if;

                accepted_count := accepted_count + 1;
                last_accept_cycle := cycle_count;
                pending := true;
                pending_cycle := cycle_count;
            elsif s_tvalid = '1' and s_tready = '0' then
                input_stall_cycles := input_stall_cycles + 1;
            end if;

            if m_tvalid = '1' and m_tready = '1' then
                --verific ordinea si valoarea esantioanelor primite.
                assert output_count < TARGET_SAMPLES
                    report "Received more output packets than requested" severity failure;
                assert m_tdata(71 downto 40) = q15_16(10 + integer(output_count))
                    report "Output sample/order mismatch in throughput benchmark" severity failure;

                if pending then
                    latency := cycle_count - pending_cycle;
                    sum_latency := sum_latency + latency;
                    if output_count = 0 then
                        min_latency := latency;
                        max_latency := latency;
                    else
                        if latency < min_latency then min_latency := latency; end if;
                        if latency > max_latency then max_latency := latency; end if;
                    end if;
                    pending := false;
                else
                    assert false
                        report "Output packet observed without a pending accepted input" severity failure;
                end if;

                output_count := output_count + 1;
            end if;

            wait until falling_edge(clk);
            if accepted_this_cycle then
                if accepted_count < TARGET_SAMPLES then
                    --trimit valori crescatoare pentru a mentine testul stabil.
                    s_tdata <= q15_16(10 + integer(accepted_count));
                else
                    s_tvalid <= '0';
                end if;
            end if;
        end loop;

        assert accepted_count = TARGET_SAMPLES
            report "Timeout: not all target input samples were accepted" severity failure;
        assert output_count = TARGET_SAMPLES
            report "Timeout: not all target output packets were received" severity failure;

        report "========== PARALLEL THROUGHPUT BENCHMARK ==========" severity note;
        report "Input samples accepted: " & integer'image(accepted_count) severity note;
        report "Output packets received: " & integer'image(output_count) severity note;
        report "Total measured cycles: " & integer'image(cycle_count) severity note;
        report "Input stall cycles (TVALID=1, TREADY=0): " & integer'image(input_stall_cycles) severity note;
        report "Minimum interval between accepted inputs (cycles): " & integer'image(min_gap) severity note;
        report "Average interval between accepted inputs (cycles): " &
               real'image(real(sum_gap) / real(TARGET_SAMPLES - 1)) severity note;
        report "Maximum interval between accepted inputs (cycles): " & integer'image(max_gap) severity note;
        report "Minimum latency, input handshake to output handshake (cycles): " & integer'image(min_latency) severity note;
        report "Average latency, input handshake to output handshake (cycles): " &
               real'image(real(sum_latency) / real(TARGET_SAMPLES)) severity note;
        report "Maximum latency, input handshake to output handshake (cycles): " & integer'image(max_latency) severity note;
        report "Target II=1 is achieved for this test only if every accepted-input interval is exactly 1 cycle." severity note;
        report "========== PARALLEL BENCHMARK COMPLETE ==========" severity note;

        sim_done <= '1';
        wait;
    end process;
end Simulation;
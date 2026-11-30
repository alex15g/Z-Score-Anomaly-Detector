library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--coordonez calculul statisticilor si detectia anomaliilor
--actualizez statisticile doar daca esantionul nu este anomalie

entity sliding_zscore_axi_wrapper_parallel_radix4 is
  generic (
    MAX_WINDOW: positive := 64
  );
  port (
    clk: in std_logic;
    aresetn: in std_logic; --reset sincron, activ pe 0
    s_axis_tdata: in std_logic_vector(31 downto 0);
    s_axis_tvalid: in std_logic;
    s_axis_tready: out std_logic;
    window_size_in: in std_logic_vector(15 downto 0);
    threshold_in: in std_logic_vector(31 downto 0);
    m_axis_tdata: out std_logic_vector(71 downto 0);
    m_axis_tvalid: out std_logic;
    m_axis_tready: in std_logic
  );
end sliding_zscore_axi_wrapper_parallel_radix4;

architecture RTL of sliding_zscore_axi_wrapper_parallel_radix4 is
  type state_t is (
    IDLE,
    WAIT_WARMUP_CANDIDATE,
    WAIT_WARMUP_DONE,
    WAIT_VARIANCE,
    WAIT_ZSCORE,
    WAIT_CANDIDATE_AFTER_SCORE,
    WAIT_STATS_DONE,
    OUTPUT_RESULT
  );

  signal state: state_t := IDLE;

  signal rst_int: std_logic;
  signal s_ready_int: std_logic;

  --semnale pentru motorul Welford
  signal stats_start: std_logic := '0';
  signal stats_commit: std_logic := '0';
  signal stats_abort: std_logic := '0';
  signal stats_mean: std_logic_vector(31 downto 0);
  signal stats_m2: std_logic_vector(63 downto 0);
  signal stats_count: std_logic_vector(31 downto 0);
  signal stats_busy: std_logic;
  signal stats_candidate: std_logic;
  signal stats_done: std_logic;
  signal stats_config_err: std_logic;

  --semnale pentru calculul variantei
  signal variance_start: std_logic := '0';
  signal variance_out: std_logic_vector(31 downto 0);
  signal variance_busy: std_logic;
  signal variance_done: std_logic;

  --semnale pentru calculul scorului Z
  signal zscore_start: std_logic := '0';
  signal zscore_out: std_logic_vector(31 downto 0);
  signal zscore_anomaly: std_logic;
  signal zscore_valid: std_logic;
  signal zscore_stdzero: std_logic;
  signal zscore_overflow: std_logic;
  signal zscore_busy: std_logic;
  signal zscore_done: std_logic;

  signal sample_reg: std_logic_vector(31 downto 0) := (others => '0');
  signal window_size_reg: std_logic_vector(15 downto 0) := (others => '0');
  signal threshold_reg: std_logic_vector(31 downto 0) := (others => '0');
  signal mean_snapshot: std_logic_vector(31 downto 0) := (others => '0');
  signal m2_snapshot: std_logic_vector(63 downto 0) := (others => '0');
  signal count_snapshot: std_logic_vector(31 downto 0) := (others => '0');
  signal active_window_reg: natural range 0 to MAX_WINDOW := 0;

  signal result_zscore_reg: std_logic_vector(31 downto 0) := (others => '0');
  signal result_anomaly_reg: std_logic := '0';
  signal result_valid_reg: std_logic := '0';
  signal result_stdzero_reg: std_logic := '0';
  signal result_overflow_reg: std_logic := '0';
  signal warmup_reg: std_logic := '0';
  signal output_data_reg: std_logic_vector(71 downto 0) := (others => '0');
  signal output_valid_reg: std_logic := '0';

begin
  rst_int <= not aresetn;
  s_ready_int <= '1' when (state = IDLE and aresetn = '1') else '0';
  s_axis_tready <= s_ready_int;
  m_axis_tdata <= output_data_reg;
  m_axis_tvalid <= output_valid_reg;

  --instantez motorul Welford
  stats_i: entity work.sliding_welford_engine_txn
    generic map (
      MAX_WINDOW => MAX_WINDOW
    )
    port map (
      clk => clk,
      rst => rst_int,
      start => stats_start,
      commit => stats_commit,
      abort_update => stats_abort,
      x_in => sample_reg,
      window_size_in => window_size_reg,
      mean_out => stats_mean,
      m2_out => stats_m2,
      count_out => stats_count,
      busy => stats_busy,
      candidate_ready => stats_candidate,
      done => stats_done,
      config_error => stats_config_err
    );

  --instantez motorul pentru calculul variantei
  variance_i: entity work.variance_engine_radix4
    port map (
      clk => clk,
      rst => rst_int,
      start => variance_start,
      m2_in => m2_snapshot,
      count_in => count_snapshot,
      variance_out => variance_out,
      busy => variance_busy,
      done => variance_done
    );

  --instantez motorul pentru calculul scorului Z
  zscore_i: entity work.z_score_engine
    port map (
      clk => clk,
      rst => rst_int,
      start => zscore_start,
      x_in => sample_reg,
      mean_in => mean_snapshot,
      variance_in => variance_out,
      threshold_in => threshold_reg,
      z_score_out => zscore_out,
      is_anomaly => zscore_anomaly,
      z_score_valid => zscore_valid,
      stddev_zero => zscore_stdzero,
      overflow => zscore_overflow,
      busy => zscore_busy,
      done => zscore_done
    );

  process(clk)
    variable requested_size: integer range 0 to 65535;
    variable status_v: std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then

      --resetez impulsurile de control
      stats_start <= '0';
      stats_commit <= '0';
      stats_abort <= '0';
      variance_start <= '0';
      zscore_start <= '0';

      if aresetn = '0' then
        state <= IDLE;
        sample_reg <= (others => '0');
        window_size_reg <= (others => '0');
        threshold_reg <= (others => '0');
        mean_snapshot <= (others => '0');
        m2_snapshot <= (others => '0');
        count_snapshot <= (others => '0');
        active_window_reg <= 0;
        result_zscore_reg <= (others => '0');
        result_anomaly_reg <= '0';
        result_valid_reg <= '0';
        result_stdzero_reg <= '0';
        result_overflow_reg <= '0';
        warmup_reg <= '0';
        output_data_reg <= (others => '0');
        output_valid_reg <= '0';

      else
        case state is

          when IDLE =>
            if s_axis_tvalid = '1' and s_ready_int = '1' then
              requested_size := to_integer(unsigned(window_size_in));

              sample_reg <= s_axis_tdata;
              window_size_reg <= window_size_in;
              threshold_reg <= threshold_in;
              mean_snapshot <= stats_mean;
              m2_snapshot <= stats_m2;
              count_snapshot <= stats_count;

              result_zscore_reg <= (others => '0');
              result_anomaly_reg <= '0';
              result_valid_reg <= '0';
              result_stdzero_reg <= '0';
              result_overflow_reg <= '0';
              warmup_reg <= '0';

              if requested_size < 2 or requested_size > MAX_WINDOW or threshold_in(31) = '1' then
                --resping configuratia invalida
                status_v := (others => '0');
                status_v(4) := '1';
                output_data_reg <= s_axis_tdata & x"00000000" & status_v;
                output_valid_reg <= '1';
                state <= OUTPUT_RESULT;

              elsif requested_size /= active_window_reg or
                    unsigned(stats_count) < to_unsigned(requested_size, stats_count'length) then
                --salvez esantioanele din perioada de initializare
                warmup_reg <= '1';
                stats_start <= '1';
                state <= WAIT_WARMUP_CANDIDATE;

              else
                --pornesc calculul statisticilor si al variantei simultan
                stats_start <= '1';
                variance_start <= '1';
                state <= WAIT_VARIANCE;
              end if;
            end if;

          when WAIT_WARMUP_CANDIDATE =>
            if stats_candidate = '1' then
              stats_commit <= '1';
              state <= WAIT_WARMUP_DONE;
            end if;

          when WAIT_WARMUP_DONE =>
            if stats_done = '1' then
              status_v := (others => '0');
              status_v(4) := stats_config_err;
              status_v(5) := '1';
              output_data_reg <= sample_reg & x"00000000" & status_v;
              output_valid_reg <= '1';
              active_window_reg <= to_integer(unsigned(window_size_reg));
              state <= OUTPUT_RESULT;
            end if;

          when WAIT_VARIANCE =>
            if variance_done = '1' then
              zscore_start <= '1';
              state <= WAIT_ZSCORE;
            end if;

          when WAIT_ZSCORE =>
            if zscore_done = '1' then
              result_zscore_reg <= zscore_out;
              result_anomaly_reg <= zscore_anomaly;
              result_valid_reg <= zscore_valid;
              result_stdzero_reg <= zscore_stdzero;
              result_overflow_reg <= zscore_overflow;
              warmup_reg <= '0';

              if stats_candidate = '1' then
                --confirm sau anulez actualizarea statisticilor
                if zscore_anomaly = '1' then
                  stats_abort <= '1';
                else
                  stats_commit <= '1';
                end if;
                state <= WAIT_STATS_DONE;
              else
                --astept terminarea candidatului Welford
                state <= WAIT_CANDIDATE_AFTER_SCORE;
              end if;
            end if;

          when WAIT_CANDIDATE_AFTER_SCORE =>
            if stats_candidate = '1' then
              if result_anomaly_reg = '1' then
                stats_abort <= '1';
              else
                stats_commit <= '1';
              end if;
              state <= WAIT_STATS_DONE;
            end if;

          when WAIT_STATS_DONE =>
            if stats_done = '1' then
              status_v := (others => '0');
              status_v(0) := result_anomaly_reg;
              status_v(1) := result_valid_reg;
              status_v(2) := result_stdzero_reg;
              status_v(3) := result_overflow_reg;
              status_v(4) := stats_config_err;
              status_v(5) := '0';
              output_data_reg <= sample_reg & result_zscore_reg & status_v;
              output_valid_reg <= '1';
              state <= OUTPUT_RESULT;
            end if;

          when OUTPUT_RESULT =>
            if output_valid_reg = '1' and m_axis_tready = '1' then
              output_valid_reg <= '0';
              state <= IDLE;
            end if;

          when others =>
            state <= IDLE;

        end case;
      end if;
    end if;
  end process;
end RTL;
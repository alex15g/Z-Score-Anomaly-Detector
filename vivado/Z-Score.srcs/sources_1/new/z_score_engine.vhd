library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--calculez scorul Z si verific daca esantionul este anomalie

entity z_score_engine is
  Port (
    clk: in STD_LOGIC;
    rst: in STD_LOGIC; --reset asincron, activ pe 1
    start: in STD_LOGIC;

    x_in: in STD_LOGIC_VECTOR(31 downto 0);
    mean_in: in STD_LOGIC_VECTOR(31 downto 0);
    variance_in: in STD_LOGIC_VECTOR(31 downto 0);
    threshold_in: in STD_LOGIC_VECTOR(31 downto 0);

    z_score_out: out STD_LOGIC_VECTOR(31 downto 0);
    is_anomaly: out STD_LOGIC;
    z_score_valid: out STD_LOGIC;
    stddev_zero: out STD_LOGIC;
    overflow: out STD_LOGIC;

    busy: out STD_LOGIC;
    done: out STD_LOGIC
  );
end z_score_engine;

architecture Behavioral of z_score_engine is

  component stddev_engine is
    Port (
      clk: in STD_LOGIC;
      rst: in STD_LOGIC;
      start: in STD_LOGIC;
      variance_in: in STD_LOGIC_VECTOR(31 downto 0);
      stddev_out: out STD_LOGIC_VECTOR(31 downto 0);
      busy: out STD_LOGIC;
      done: out STD_LOGIC
    );
  end component;

  component restoring_division_32bit is
    Port (
      clk: in STD_LOGIC;
      rst: in STD_LOGIC;
      start: in STD_LOGIC;
      a: in STD_LOGIC_VECTOR(31 downto 0);
      b: in STD_LOGIC_VECTOR(31 downto 0);
      q: out STD_LOGIC_VECTOR(31 downto 0);
      r: out STD_LOGIC_VECTOR(32 downto 0);
      done: out STD_LOGIC;
      div_zero: out STD_LOGIC;
      overflow: out STD_LOGIC
    );
  end component;

  type state_type is (
    IDLE,
    CALC_DELTA,
    WAIT_STDDEV,
    WAIT_DIV,
    DECIDE,
    FINISH
  );

  signal state: state_type := IDLE;

  signal x_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal mean_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal variance_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal threshold_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal delta_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  --semnale pentru motorul de abatere standard
  signal std_start: STD_LOGIC := '0';
  signal std_done: STD_LOGIC;
  signal std_busy: STD_LOGIC;
  signal std_result: STD_LOGIC_VECTOR(31 downto 0);

  --semnale pentru divizor
  signal div_start: STD_LOGIC := '0';
  signal div_done: STD_LOGIC;
  signal div_zero: STD_LOGIC;
  signal div_overflow: STD_LOGIC;

  signal div_a: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal div_b: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal div_q: STD_LOGIC_VECTOR(31 downto 0);
  signal div_r: STD_LOGIC_VECTOR(32 downto 0);

  signal z_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal anomaly_reg: STD_LOGIC := '0';
  signal valid_reg: STD_LOGIC := '0';
  signal zero_reg: STD_LOGIC := '0';
  signal overflow_reg: STD_LOGIC := '0';
  signal done_reg: STD_LOGIC := '0';

begin

  --instantez motorul pentru abaterea standard
  U_STDDEV: stddev_engine
    port map (
      clk => clk,
      rst => rst,
      start => std_start,
      variance_in => variance_reg,
      stddev_out => std_result,
      busy => std_busy,
      done => std_done
    );

  --instantez divizorul pentru calculul scorului Z
  U_DIVIDER: restoring_division_32bit
    port map (
      clk => clk,
      rst => rst,
      start => div_start,
      a => div_a,
      b => div_b,
      q => div_q,
      r => div_r,
      done => div_done,
      div_zero => div_zero,
      overflow => div_overflow
    );

  process(clk, rst)

    variable delta_ext: SIGNED(32 downto 0);
    variable abs_score: UNSIGNED(31 downto 0);

  begin
    if rst = '1' then
      state <= IDLE;

      x_reg <= (others => '0');
      mean_reg <= (others => '0');
      variance_reg <= (others => '0');
      threshold_reg <= (others => '0');

      delta_reg <= (others => '0');

      std_start <= '0';
      div_start <= '0';

      div_a <= (others => '0');
      div_b <= (others => '0');

      z_reg <= (others => '0');

      anomaly_reg <= '0';
      valid_reg <= '0';
      zero_reg <= '0';
      overflow_reg <= '0';
      done_reg <= '0';

    elsif rising_edge(clk) then

      --resetez impulsurile de control
      std_start <= '0';
      div_start <= '0';
      done_reg <= '0';

      case state is

        when IDLE =>
          if start = '1' then
            x_reg <= x_in;
            mean_reg <= mean_in;
            variance_reg <= variance_in;
            threshold_reg <= threshold_in;

            z_reg <= (others => '0');

            anomaly_reg <= '0';
            valid_reg <= '0';
            zero_reg <= '0';
            overflow_reg <= '0';

            state <= CALC_DELTA;
          end if;

        when CALC_DELTA =>

          --calculez diferenta dintre esantion si medie
          delta_ext :=
            resize(SIGNED(x_reg), 33)
            - resize(SIGNED(mean_reg), 33);

          if delta_ext(32) /= delta_ext(31) then

            --semnalez daca diferenta nu incape in Q15.16
            overflow_reg <= '1';
            valid_reg <= '0';
            anomaly_reg <= '1';
            z_reg <= (others => '0');

            state <= FINISH;

          else

            delta_reg <=
              STD_LOGIC_VECTOR(delta_ext(31 downto 0));

            --pornesc calculul abaterii standard
            std_start <= '1';

            state <= WAIT_STDDEV;

          end if;

        when WAIT_STDDEV =>

          if std_done = '1' then

            if UNSIGNED(std_result) = 0 then

              --tratez cazul in care abaterea standard este zero
              zero_reg <= '1';
              valid_reg <= '0';
              z_reg <= (others => '0');

              if SIGNED(x_reg) = SIGNED(mean_reg) then
                anomaly_reg <= '0';
              else
                anomaly_reg <= '1';
              end if;

              state <= FINISH;

            else

              --pregatesc impartirea pentru calculul scorului Z
              div_a <= delta_reg;
              div_b <= std_result;

              div_start <= '1';

              state <= WAIT_DIV;

            end if;

          end if;

        when WAIT_DIV =>

          if div_done = '1' then

            if div_zero = '1' then

              --tratez impartirea la zero
              zero_reg <= '1';
              valid_reg <= '0';
              z_reg <= (others => '0');

              if SIGNED(x_reg) = SIGNED(mean_reg) then
                anomaly_reg <= '0';
              else
                anomaly_reg <= '1';
              end if;

              state <= FINISH;

            elsif div_overflow = '1' then

              --semnalez depasirea domeniului rezultatului
              overflow_reg <= '1';
              valid_reg <= '0';
              anomaly_reg <= '1';

              z_reg <= div_q;

              state <= FINISH;

            else

              --salvez scorul Z calculat
              z_reg <= div_q;
              valid_reg <= '1';

              state <= DECIDE;

            end if;

          end if;

        when DECIDE =>

          if threshold_reg(31) = '1' then

            --verific daca pragul este nenegativ
            overflow_reg <= '1';
            valid_reg <= '0';
            anomaly_reg <= '1';

            state <= FINISH;

          else

            --calculez valoarea absoluta a scorului Z
            if SIGNED(z_reg) < 0 then
              abs_score :=
                UNSIGNED(NOT z_reg)
                + to_unsigned(1, 32);
            else
              abs_score := UNSIGNED(z_reg);
            end if;

            --compar scorul Z cu pragul configurat
            if abs_score > UNSIGNED(threshold_reg) then
              anomaly_reg <= '1';
            else
              anomaly_reg <= '0';
            end if;

            state <= FINISH;

          end if;

        when FINISH =>
          done_reg <= '1';
          state <= IDLE;

        when others =>
          state <= IDLE;

      end case;

    end if;
  end process;

  z_score_out <= z_reg;
  is_anomaly <= anomaly_reg;
  z_score_valid <= valid_reg;
  stddev_zero <= zero_reg;
  overflow <= overflow_reg;

  busy <= '0' when state = IDLE else '1';
  done <= done_reg;

end Behavioral;
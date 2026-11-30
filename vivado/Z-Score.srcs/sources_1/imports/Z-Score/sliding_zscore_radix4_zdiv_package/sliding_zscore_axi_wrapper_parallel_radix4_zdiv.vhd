library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--calculez statisticile pentru o fereastra glisanta folosind Welford
--pregatesc un candidat si astept confirmarea prin commit sau abort
--folosesc Q15.16 pentru esantioane si medie si Q31.32 pentru M2

entity sliding_welford_engine_txn is
  generic (
    MAX_WINDOW: positive := 64
  );
  port (
    clk: in std_logic;
    rst: in std_logic; --reset sincron, activ pe 1
    start: in std_logic;
    commit: in std_logic; --confirm actualizarea candidatului
    abort_update: in std_logic; --anulez actualizarea candidatului
    x_in: in std_logic_vector(31 downto 0);
    window_size_in: in std_logic_vector(15 downto 0);

    mean_out: out std_logic_vector(31 downto 0);
    m2_out: out std_logic_vector(63 downto 0);
    count_out: out std_logic_vector(31 downto 0);

    busy: out std_logic;
    candidate_ready: out std_logic; --semnalez ca astept commit sau abort
    done: out std_logic;
    config_error: out std_logic
  );
end sliding_welford_engine_txn;

architecture RTL of sliding_welford_engine_txn is

  type sample_array_t is array (0 to MAX_WINDOW - 1) of signed(31 downto 0);
  signal sample_buffer: sample_array_t;

  type state_t is (
    IDLE,
    DIV_SETUP,
    DIV_ITERATE,
    APPLY_DIVISION,
    REMOVE_DELTA2,
    REMOVE_MULTIPLY,
    REMOVE_ACCUMULATE,
    ADD_DELTA2,
    ADD_MULTIPLY,
    ADD_ACCUMULATE,
    WAIT_DECISION
  );
  signal state: state_t := IDLE;

  type division_mode_t is (ADD_PARTIAL, REMOVE_OLDEST, ADD_AFTER_REMOVE);
  signal division_mode: division_mode_t := ADD_PARTIAL;

  signal x_reg: signed(31 downto 0) := (others => '0');
  signal old_sample_reg: signed(31 downto 0) := (others => '0');
  signal mean_reg: signed(31 downto 0) := (others => '0');
  signal mean_work_reg: signed(31 downto 0) := (others => '0');
  signal mean_removed_reg: signed(31 downto 0) := (others => '0');
  signal delta_reg: signed(32 downto 0) := (others => '0');

  --separ calculele in mai multe etape
  signal delta2_reg: signed(32 downto 0) := (others => '0');
  signal product_reg: signed(65 downto 0) := (others => '0');

  signal m2_reg: signed(63 downto 0) := (others => '0');
  signal m2_removed_reg: signed(63 downto 0) := (others => '0');
  signal m2_work_reg: signed(63 downto 0) := (others => '0');

  signal count_reg: unsigned(31 downto 0) := (others => '0');
  signal active_window_reg: natural range 0 to MAX_WINDOW := 0;
  signal pending_window_reg: natural range 0 to MAX_WINDOW := 0;
  signal reset_window_pending_reg: std_logic := '0';
  signal replace_single_window_reg: std_logic := '0';
  signal write_ptr_reg: natural range 0 to MAX_WINDOW - 1 := 0;

  --calculez impartirea delta / numarul de esantioane
  signal div_numerator_reg: unsigned(32 downto 0) := (others => '0');
  signal div_quotient_reg: unsigned(32 downto 0) := (others => '0');
  signal div_remainder_reg: unsigned(32 downto 0) := (others => '0');
  signal div_divisor_reg: unsigned(31 downto 0) := (others => '0');
  signal div_negative_reg: std_logic := '0';
  signal div_iter_reg: integer range 0 to 32 := 0;
  signal div_result_reg: signed(32 downto 0) := (others => '0');

  signal done_reg: std_logic := '0';
  signal config_error_reg: std_logic := '0';

  function saturate_mean(v: signed(33 downto 0)) return signed is
    variable r: signed(31 downto 0);
  begin
    if v(33 downto 31) = "000" or v(33 downto 31) = "111" then
      r := v(31 downto 0);
    elsif v(33) = '0' then
      r := signed'(x"7FFFFFFF");
    else
      r := signed'(x"80000000");
    end if;
    return r;
  end function;

  --M2 nu ar trebui sa fie negativ, asa ca limitez valorile rezultate
  function saturate_m2(v: signed(65 downto 0)) return signed is
    variable r: signed(63 downto 0);
  begin
    if v(65) = '1' then
      r := (others => '0');
    elsif v(65 downto 63) = "000" then
      r := v(63 downto 0);
    else
      r := signed'(x"7FFFFFFFFFFFFFFF");
    end if;
    return r;
  end function;

begin

  assert MAX_WINDOW <= 65535
    report "MAX_WINDOW nu poate depasi 65535 deoarece window_size_in are 16 biti"
    severity failure;

  process(clk)
    variable requested_size: natural range 0 to 65535;
    variable old_value: signed(31 downto 0);
    variable delta_value: signed(32 downto 0);
    variable mean_candidate: signed(33 downto 0);
    variable m2_candidate: signed(65 downto 0);
    variable dividend_ext: signed(33 downto 0);
    variable magnitude_ext: unsigned(33 downto 0);
    variable rem_trial: unsigned(33 downto 0);
    variable divisor_ext: unsigned(33 downto 0);
    variable quotient_next: unsigned(32 downto 0);
    variable result_ext: signed(33 downto 0);
    variable base_m2: signed(63 downto 0);

  begin
    if rising_edge(clk) then
      done_reg <= '0';
      config_error_reg <= '0';

      if rst = '1' then
        state <= IDLE;
        x_reg <= (others => '0');
        old_sample_reg <= (others => '0');
        mean_reg <= (others => '0');
        mean_work_reg <= (others => '0');
        mean_removed_reg <= (others => '0');
        delta_reg <= (others => '0');
        delta2_reg <= (others => '0');
        product_reg <= (others => '0');
        m2_reg <= (others => '0');
        m2_removed_reg <= (others => '0');
        m2_work_reg <= (others => '0');
        count_reg <= (others => '0');
        active_window_reg <= 0;
        pending_window_reg <= 0;
        reset_window_pending_reg <= '0';
        replace_single_window_reg <= '0';
        write_ptr_reg <= 0;
        div_numerator_reg <= (others => '0');
        div_quotient_reg <= (others => '0');
        div_remainder_reg <= (others => '0');
        div_divisor_reg <= (others => '0');
        div_negative_reg <= '0';
        div_iter_reg <= 0;
        div_result_reg <= (others => '0');
        division_mode <= ADD_PARTIAL;

      else
        case state is

          when IDLE =>
            if start = '1' then
              requested_size := to_integer(unsigned(window_size_in));

              if requested_size = 0 or requested_size > MAX_WINDOW then
                --resping configuratia invalida
                config_error_reg <= '1';
                done_reg <= '1';

              elsif active_window_reg /= requested_size then
                --pregatesc o fereastra noua
                x_reg <= signed(x_in);
                pending_window_reg <= requested_size;
                reset_window_pending_reg <= '1';
                replace_single_window_reg <= '0';
                mean_work_reg <= signed(x_in);
                m2_work_reg <= (others => '0');
                state <= WAIT_DECISION;

              else
                x_reg <= signed(x_in);
                reset_window_pending_reg <= '0';
                replace_single_window_reg <= '0';

                if count_reg < to_unsigned(requested_size, count_reg'length) then
                  --actualizez statisticile cat timp fereastra se umple
                  delta_value := resize(signed(x_in), 33) - resize(mean_reg, 33);
                  delta_reg <= delta_value;
                  div_divisor_reg <= count_reg + 1;
                  division_mode <= ADD_PARTIAL;
                  state <= DIV_SETUP;

                elsif requested_size = 1 then
                  --pentru o fereastra de un element, M2 este 0
                  mean_work_reg <= signed(x_in);
                  m2_work_reg <= (others => '0');
                  replace_single_window_reg <= '1';
                  state <= WAIT_DECISION;

                else
                  --pregatesc eliminarea celui mai vechi esantion
                  old_value := sample_buffer(write_ptr_reg);
                  old_sample_reg <= old_value;
                  delta_value := resize(old_value, 33) - resize(mean_reg, 33);
                  delta_reg <= delta_value;
                  div_divisor_reg <= count_reg - 1;
                  division_mode <= REMOVE_OLDEST;
                  state <= DIV_SETUP;
                end if;
              end if;
            end if;

          when DIV_SETUP =>
            dividend_ext := resize(delta_reg, 34);
            if dividend_ext(33) = '1' then
              magnitude_ext := unsigned(-dividend_ext);
              div_negative_reg <= '1';
            else
              magnitude_ext := unsigned(dividend_ext);
              div_negative_reg <= '0';
            end if;
            div_numerator_reg <= magnitude_ext(32 downto 0);
            div_quotient_reg <= (others => '0');
            div_remainder_reg <= (others => '0');
            div_iter_reg <= 32;
            state <= DIV_ITERATE;

          when DIV_ITERATE =>
            rem_trial := shift_left(resize(div_remainder_reg, 34), 1);
            rem_trial(0) := div_numerator_reg(div_iter_reg);
            divisor_ext := resize(div_divisor_reg, 34);
            quotient_next := div_quotient_reg;

            if rem_trial >= divisor_ext then
              rem_trial := rem_trial - divisor_ext;
              quotient_next(div_iter_reg) := '1';
            end if;

            div_remainder_reg <= rem_trial(32 downto 0);

            if div_iter_reg = 0 then
              result_ext := signed('0' & std_logic_vector(quotient_next));
              if div_negative_reg = '1' then
                result_ext := -result_ext;
              end if;
              div_result_reg <= resize(result_ext, 33);
              state <= APPLY_DIVISION;
            else
              div_quotient_reg <= quotient_next;
              div_iter_reg <= div_iter_reg - 1;
            end if;

          when APPLY_DIVISION =>
            case division_mode is
              when ADD_PARTIAL =>
                mean_candidate := resize(mean_reg, 34) + resize(div_result_reg, 34);
                mean_work_reg <= saturate_mean(mean_candidate);
                state <= ADD_DELTA2;

              when REMOVE_OLDEST =>
                mean_candidate := resize(mean_reg, 34) - resize(div_result_reg, 34);
                mean_removed_reg <= saturate_mean(mean_candidate);
                state <= REMOVE_DELTA2;

              when ADD_AFTER_REMOVE =>
                mean_candidate := resize(mean_removed_reg, 34) + resize(div_result_reg, 34);
                mean_work_reg <= saturate_mean(mean_candidate);
                state <= ADD_DELTA2;
            end case;

          when REMOVE_DELTA2 =>
            delta2_reg <= resize(old_sample_reg, 33) - resize(mean_removed_reg, 33);
            state <= REMOVE_MULTIPLY;

          when REMOVE_MULTIPLY =>
            product_reg <= delta_reg * delta2_reg;
            state <= REMOVE_ACCUMULATE;

          when REMOVE_ACCUMULATE =>
            m2_candidate := resize(m2_reg, 66) - product_reg;
            m2_removed_reg <= saturate_m2(m2_candidate);

            --adaug noul esantion peste cele ramase
            delta_value := resize(x_reg, 33) - resize(mean_removed_reg, 33);
            delta_reg <= delta_value;
            div_divisor_reg <= count_reg;
            division_mode <= ADD_AFTER_REMOVE;
            state <= DIV_SETUP;

          when ADD_DELTA2 =>
            delta2_reg <= resize(x_reg, 33) - resize(mean_work_reg, 33);
            state <= ADD_MULTIPLY;

          when ADD_MULTIPLY =>
            product_reg <= delta_reg * delta2_reg;
            state <= ADD_ACCUMULATE;

          when ADD_ACCUMULATE =>
            if division_mode = ADD_AFTER_REMOVE then
              base_m2 := m2_removed_reg;
            else
              base_m2 := m2_reg;
            end if;

            m2_candidate := resize(base_m2, 66) + product_reg;
            m2_work_reg <= saturate_m2(m2_candidate);
            state <= WAIT_DECISION;

          when WAIT_DECISION =>
            --pastrez candidatul separat pana primesc commit sau abort
            if commit = '1' then
              if reset_window_pending_reg = '1' then
                active_window_reg <= pending_window_reg;
                mean_reg <= x_reg;
                m2_reg <= (others => '0');
                count_reg <= to_unsigned(1, count_reg'length);
                sample_buffer(0) <= x_reg;
                if pending_window_reg = 1 then
                  write_ptr_reg <= 0;
                else
                  write_ptr_reg <= 1;
                end if;

              elsif replace_single_window_reg = '1' then
                mean_reg <= x_reg;
                m2_reg <= (others => '0');
                count_reg <= to_unsigned(1, count_reg'length);
                sample_buffer(0) <= x_reg;
                write_ptr_reg <= 0;

              else
                mean_reg <= mean_work_reg;
                m2_reg <= m2_work_reg;
                sample_buffer(write_ptr_reg) <= x_reg;

                if count_reg < to_unsigned(active_window_reg, count_reg'length) then
                  count_reg <= count_reg + 1;
                end if;

                if write_ptr_reg = active_window_reg - 1 then
                  write_ptr_reg <= 0;
                else
                  write_ptr_reg <= write_ptr_reg + 1;
                end if;
              end if;

              reset_window_pending_reg <= '0';
              replace_single_window_reg <= '0';
              done_reg <= '1';
              state <= IDLE;

            elsif abort_update = '1' then
              --anulez candidatul fara sa modific statisticile salvate
              reset_window_pending_reg <= '0';
              replace_single_window_reg <= '0';
              done_reg <= '1';
              state <= IDLE;
            end if;

          when others =>
            state <= IDLE;

        end case;
      end if;
    end if;
  end process;

  mean_out <= std_logic_vector(mean_reg);
  m2_out <= std_logic_vector(m2_reg);
  count_out <= std_logic_vector(count_reg);
  busy <= '0' when state = IDLE else '1';
  candidate_ready <= '1' when state = WAIT_DECISION else '0';
  done <= done_reg;
  config_error <= config_error_reg;

end RTL;
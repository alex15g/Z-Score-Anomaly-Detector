library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--calculez abaterea standard folosind radacina patrata a variantei

entity stddev_engine is
  Port (
    clk: in STD_LOGIC;
    rst: in STD_LOGIC;--reset asincron, activ pe 1
    start: in STD_LOGIC;
    variance_in: in STD_LOGIC_VECTOR(31 downto 0);
    stddev_out: out STD_LOGIC_VECTOR(31 downto 0);
    busy: out STD_LOGIC;
    done: out STD_LOGIC
  );
end stddev_engine;

architecture Behavioral of stddev_engine is

  type state_type is (
    IDLE,
    CALCULATE,
    FINISH
  );

  signal state: state_type := IDLE;

  --pregatesc valoarea pentru calculul radacinii patrate
  signal radicand_reg: UNSIGNED(47 downto 0)
    := (others => '0');

  signal root_reg: UNSIGNED(23 downto 0)
    := (others => '0');

  signal remainder_reg: UNSIGNED(25 downto 0)
    := (others => '0');

  signal iter: INTEGER range 0 to 23 := 0;

  signal stddev_reg: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal done_reg: STD_LOGIC := '0';

begin

  process(clk, rst)

    variable rem_trial: UNSIGNED(25 downto 0);
    variable trial: UNSIGNED(25 downto 0);
    variable root_next: UNSIGNED(23 downto 0);

  begin
    if rst = '1' then
      state <= IDLE;
      radicand_reg <= (others => '0');
      root_reg <= (others => '0');
      remainder_reg <= (others => '0');
      iter <= 0;
      stddev_reg <= (others => '0');
      done_reg <= '0';

    elsif rising_edge(clk) then
      done_reg <= '0';

      case state is

        when IDLE =>
          if start = '1' then
            --convertesc varianta din Q15.16 pentru calcul
            radicand_reg <=
              shift_left(
                resize(unsigned(variance_in), 48),
                16
              );

            root_reg <= (others => '0');
            remainder_reg <= (others => '0');

            iter <= 0;
            state <= CALCULATE;
          end if;

        when CALCULATE =>
          --preiau urmatoarea pereche de biti
          rem_trial := shift_left(remainder_reg, 2);
          rem_trial(1 downto 0) :=
            radicand_reg(47 downto 46);

          --calculez valoarea cu care compar restul
          trial :=
            shift_left(resize(root_reg, 26), 2)
            + to_unsigned(1, 26);

          root_next := shift_left(root_reg, 1);

          if rem_trial >= trial then
            rem_trial := rem_trial - trial;
            root_next(0) := '1';
          end if;

          --actualizez valorile pentru iteratia urmatoare
          remainder_reg <= rem_trial;
          root_reg <= root_next;

          radicand_reg <=
            radicand_reg(45 downto 0) & "00";

          if iter = 23 then
            --salvez rezultatul in format Q15.16
            stddev_reg <=
              STD_LOGIC_VECTOR(
                resize(root_next, 32)
              );

            state <= FINISH;
          else
            iter <= iter + 1;
          end if;

        when FINISH =>
          done_reg <= '1';
          state <= IDLE;

        when others =>
          state <= IDLE;

      end case;
    end if;
  end process;

  stddev_out <= stddev_reg;

  busy <= '0' when state = IDLE else '1';

  done <= done_reg;

end Behavioral;
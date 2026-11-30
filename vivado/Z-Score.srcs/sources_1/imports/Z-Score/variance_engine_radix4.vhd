library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--calculez varianta prin impartirea M2 la numarul de esantioane
--folosesc radix-4 pentru a procesa cate doi biti pe ciclu

entity variance_engine_radix4 is
  port (
    clk: in std_logic;
    rst: in std_logic;--reset sincron, activ pe 1
    start: in std_logic;
    m2_in: in std_logic_vector(63 downto 0);
    count_in: in std_logic_vector(31 downto 0);
    variance_out: out std_logic_vector(31 downto 0);
    busy: out std_logic;
    done: out std_logic
  );
end variance_engine_radix4;

architecture RTL of variance_engine_radix4 is
  type state_t is (IDLE, DIVIDE_RADIX4, FINISH);
  signal state: state_t := IDLE;

  signal dividend_shift_reg: unsigned(63 downto 0) := (others => '0');
  signal quotient_reg: unsigned(63 downto 0) := (others => '0');
  signal remainder_reg: unsigned(33 downto 0) := (others => '0');
  signal divisor_reg: unsigned(31 downto 0) := (others => '0');
  signal iteration_reg: integer range 0 to 31 := 31;
  signal variance_reg: std_logic_vector(31 downto 0) := (others => '0');

begin
  variance_out <= variance_reg;
  busy <= '0' when state = IDLE else '1';
  done <= '1' when state = FINISH else '0';

  process(clk)
    variable trial: unsigned(33 downto 0);
    variable divisor_ext: unsigned(33 downto 0);
    variable divisor_twice: unsigned(33 downto 0);
    variable divisor_thrice: unsigned(33 downto 0);
    variable remainder_next: unsigned(33 downto 0);
    variable quotient_next: unsigned(63 downto 0);
    variable digit: unsigned(1 downto 0);

  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= IDLE;
        dividend_shift_reg <= (others => '0');
        quotient_reg <= (others => '0');
        remainder_reg <= (others => '0');
        divisor_reg <= (others => '0');
        iteration_reg <= 31;
        variance_reg <= (others => '0');

      else
        case state is
          when IDLE =>
            if start = '1' then
              if unsigned(count_in) = 0 then
                --tratez cazul fara esantioane
                variance_reg <= (others => '0');
                state <= FINISH;
              else
                dividend_shift_reg <= unsigned(m2_in);
                quotient_reg <= (others => '0');
                remainder_reg <= (others => '0');
                divisor_reg <= unsigned(count_in);
                iteration_reg <= 31;
                state <= DIVIDE_RADIX4;
              end if;
            end if;

          when DIVIDE_RADIX4 =>
            --aduc urmatorii doi biti in restul impartirii
            trial := shift_left(remainder_reg, 2);
            trial(1 downto 0) := dividend_shift_reg(63 downto 62);

            divisor_ext := resize(divisor_reg, divisor_ext'length);
            divisor_twice := shift_left(divisor_ext, 1);
            divisor_thrice := divisor_twice + divisor_ext;

            if trial >= divisor_thrice then
              digit := "11";
              remainder_next := trial - divisor_thrice;
            elsif trial >= divisor_twice then
              digit := "10";
              remainder_next := trial - divisor_twice;
            elsif trial >= divisor_ext then
              digit := "01";
              remainder_next := trial - divisor_ext;
            else
              digit := "00";
              remainder_next := trial;
            end if;

            quotient_next := shift_left(quotient_reg, 2);
            quotient_next(1 downto 0) := digit;

            if iteration_reg = 0 then
              --convertesc rezultatul din Q31.32 in Q15.16
              --limitez valoarea daca nu incape pe 32 de biti
              if quotient_next(63 downto 47) /= to_unsigned(0, 17) then
                variance_reg <= x"7FFFFFFF";
              else
                variance_reg <= std_logic_vector(quotient_next(47 downto 16));
              end if;
              state <= FINISH;

            else
              quotient_reg <= quotient_next;
              remainder_reg <= remainder_next;
              dividend_shift_reg <= shift_left(dividend_shift_reg, 2);
              iteration_reg <= iteration_reg - 1;
            end if;

          when FINISH =>
            state <= IDLE;

          when others =>
            state <= IDLE;
        end case;
      end if;
    end if;
  end process;
end RTL;
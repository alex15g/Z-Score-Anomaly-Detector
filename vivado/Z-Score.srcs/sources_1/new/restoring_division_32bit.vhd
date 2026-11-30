library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--realizez impartirea binara cu restabilire pentru operanzi Q15.16

entity restoring_division_32bit is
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
end restoring_division_32bit;


architecture Behavioral of restoring_division_32bit is

  --limitele rezultatului in format Q15.16
  constant MAX_POS_QUOTIENT: UNSIGNED(47 downto 0)
    := x"00007FFFFFFF";

  constant MAX_NEG_MAGNITUDE: UNSIGNED(47 downto 0)
    := x"000080000000";

  type stare_t is (IDLE, ITERATE, FINISH);

  signal stare_curenta: stare_t := IDLE;

  --registrele folosite la impartire
  signal divisor_reg: UNSIGNED(31 downto 0)
    := (others => '0');

  signal quotient_reg: UNSIGNED(47 downto 0)
    := (others => '0');

  signal remainder_reg: UNSIGNED(32 downto 0)
    := (others => '0');

  signal count: INTEGER range 0 to 48 := 0;

  signal sign_quotient: STD_LOGIC := '0';
  signal sign_remainder: STD_LOGIC := '0';

  signal q_result: STD_LOGIC_VECTOR(31 downto 0)
    := (others => '0');

  signal r_result: STD_LOGIC_VECTOR(32 downto 0)
    := (others => '0');

  signal div_zero_reg: STD_LOGIC := '0';
  signal overflow_reg: STD_LOGIC := '0';

begin

  q <= q_result;
  r <= r_result;
  div_zero <= div_zero_reg;
  overflow <= overflow_reg;

  --semnalez terminarea operatiei
  done <= '1' when stare_curenta = FINISH else '0';

  process(clk, rst)

    variable a_magnitude: UNSIGNED(31 downto 0);
    variable b_magnitude: UNSIGNED(31 downto 0);

    variable rem_next: UNSIGNED(32 downto 0);
    variable quot_next: UNSIGNED(47 downto 0);
    variable divisor_ext: UNSIGNED(32 downto 0);

  begin
    if rst = '1' then
      stare_curenta <= IDLE;

      divisor_reg <= (others => '0');
      quotient_reg <= (others => '0');
      remainder_reg <= (others => '0');

      count <= 0;

      sign_quotient <= '0';
      sign_remainder <= '0';

      q_result <= (others => '0');
      r_result <= (others => '0');

      div_zero_reg <= '0';
      overflow_reg <= '0';

    elsif rising_edge(clk) then

      case stare_curenta is

        when IDLE =>
          if start = '1' then

            --calculez magnitudinea dividendului
            if a(31) = '1' then
              a_magnitude :=
                unsigned(not a) + to_unsigned(1, 32);
            else
              a_magnitude := unsigned(a);
            end if;

            --calculez magnitudinea impartitorului
            if b(31) = '1' then
              b_magnitude :=
                unsigned(not b) + to_unsigned(1, 32);
            else
              b_magnitude := unsigned(b);
            end if;

            --salvez semnele pentru rezultatul final
            sign_quotient <= a(31) xor b(31);
            sign_remainder <= a(31);

            div_zero_reg <= '0';
            overflow_reg <= '0';

            q_result <= (others => '0');
            r_result <= (others => '0');

            if b_magnitude = to_unsigned(0, 32) then

              --tratez impartirea la zero
              div_zero_reg <= '1';

              divisor_reg <= (others => '0');
              quotient_reg <= (others => '0');
              remainder_reg <= (others => '0');

              count <= 0;

              stare_curenta <= FINISH;

            else

              divisor_reg <= b_magnitude;

              --scalez dividendul pentru formatul Q15.16
              quotient_reg <=
                shift_left(resize(a_magnitude, 48), 16);

              remainder_reg <= (others => '0');

              count <= 48;

              stare_curenta <= ITERATE;

            end if;

          end if;


        when ITERATE =>

          --aduc urmatorul bit in registrul restului
          rem_next :=
            remainder_reg(31 downto 0) & quotient_reg(47);

          divisor_ext := resize(divisor_reg, 33);

          --verific daca pot scadea divizorul din rest
          if rem_next >= divisor_ext then

            rem_next := rem_next - divisor_ext;

            --adaug 1 la cat
            quot_next :=
              quotient_reg(46 downto 0) & '1';

          else

            --pastrez restul si adaug 0 la cat
            quot_next :=
              quotient_reg(46 downto 0) & '0';

          end if;

          --actualizez registrele impartirii
          quotient_reg <= quot_next;
          remainder_reg <= rem_next;

          if count = 1 then

            count <= 0;

            --verific daca rezultatul pozitiv incape in Q15.16
            if sign_quotient = '0' then

              if quot_next > MAX_POS_QUOTIENT then
                q_result <= x"7FFFFFFF";
                overflow_reg <= '1';

              else
                q_result <=
                  std_logic_vector(quot_next(31 downto 0));

                overflow_reg <= '0';

              end if;

            else

              --verific limita pentru rezultatul negativ
              if quot_next > MAX_NEG_MAGNITUDE then
                q_result <= x"80000000";
                overflow_reg <= '1';

              else
                q_result <=
                  std_logic_vector(
                    -signed(
                      std_logic_vector(
                        quot_next(31 downto 0)
                      )
                    )
                  );

                overflow_reg <= '0';

              end if;

            end if;

            --refac semnul restului dupa semnul dividendului
            if sign_remainder = '1' then

              r_result <=
                std_logic_vector(
                  -signed(
                    '0' &
                    std_logic_vector(rem_next(31 downto 0))
                  )
                );

            else

              r_result <=
                '0' & std_logic_vector(rem_next(31 downto 0));

            end if;

            stare_curenta <= FINISH;

          else

            count <= count - 1;

          end if;


        when FINISH =>

          --revin in starea de asteptare
          stare_curenta <= IDLE;


      end case;

    end if;

  end process;

end Behavioral;
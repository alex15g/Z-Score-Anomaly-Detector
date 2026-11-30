library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--testbench pentru modulul z_score_engine
--verific calculul scorului z si detectarea anomaliilor
--testez valori pozitive, negative, fractionare si cazuri limita
--format numeric Q15.16

entity z_score_engine_tb is
end z_score_engine_tb;

architecture Behavioral of z_score_engine_tb is

    --declar componenta testata
    component z_score_engine is
        Port (
            clk            : in  STD_LOGIC;
            rst            : in  STD_LOGIC;
            start          : in  STD_LOGIC;

            x_in           : in  STD_LOGIC_VECTOR(31 downto 0);
            mean_in        : in  STD_LOGIC_VECTOR(31 downto 0);
            variance_in    : in  STD_LOGIC_VECTOR(31 downto 0);
            threshold_in   : in  STD_LOGIC_VECTOR(31 downto 0);

            z_score_out    : out STD_LOGIC_VECTOR(31 downto 0);
            is_anomaly     : out STD_LOGIC;
            z_score_valid  : out STD_LOGIC;
            stddev_zero    : out STD_LOGIC;
            overflow       : out STD_LOGIC;

            busy           : out STD_LOGIC;
            done           : out STD_LOGIC
        );
    end component;

    --semnale pentru test
    signal clk          : STD_LOGIC := '0';
    signal rst          : STD_LOGIC := '0';
    signal start        : STD_LOGIC := '0';

    signal x_in         : STD_LOGIC_VECTOR(31 downto 0)
                       := (others => '0');

    signal mean_in      : STD_LOGIC_VECTOR(31 downto 0)
                       := (others => '0');

    signal variance_in  : STD_LOGIC_VECTOR(31 downto 0)
                       := (others => '0');

    signal threshold_in : STD_LOGIC_VECTOR(31 downto 0)
                       := (others => '0');

    signal z_score_out  : STD_LOGIC_VECTOR(31 downto 0);

    signal is_anomaly    : STD_LOGIC;
    signal z_score_valid : STD_LOGIC;
    signal stddev_zero   : STD_LOGIC;
    signal overflow      : STD_LOGIC;

    signal busy          : STD_LOGIC;
    signal done          : STD_LOGIC;

    constant CLK_PERIOD : time := 10 ns;

begin

    --conectez modulul testat
    UUT : z_score_engine
        port map (
            clk            => clk,
            rst            => rst,
            start          => start,

            x_in           => x_in,
            mean_in        => mean_in,
            variance_in    => variance_in,
            threshold_in   => threshold_in,

            z_score_out    => z_score_out,
            is_anomaly     => is_anomaly,
            z_score_valid  => z_score_valid,
            stddev_zero    => stddev_zero,
            overflow       => overflow,

            busy           => busy,
            done           => done
        );

    --generez ceasul de 100 MHz
    clk_process : process
    begin
        clk <= '0';
        wait for CLK_PERIOD / 2;

        clk <= '1';
        wait for CLK_PERIOD / 2;
    end process;

    --rulez testele functionale
    stim_proc : process

        procedure run_test(
            constant test_name       : in STRING;

            constant x_value         : in STD_LOGIC_VECTOR(31 downto 0);
            constant mean_value      : in STD_LOGIC_VECTOR(31 downto 0);
            constant variance_value  : in STD_LOGIC_VECTOR(31 downto 0);
            constant threshold_value : in STD_LOGIC_VECTOR(31 downto 0);

            constant expected_z      : in STD_LOGIC_VECTOR(31 downto 0);
            constant expected_anomaly : in STD_LOGIC;
            constant expected_valid  : in STD_LOGIC;
            constant expected_zero   : in STD_LOGIC;
            constant expected_overflow : in STD_LOGIC
        ) is
        begin

            --pregatesc intrarile inainte de frontul activ
            wait until falling_edge(clk);

            x_in         <= x_value;
            mean_in      <= mean_value;
            variance_in  <= variance_value;
            threshold_in <= threshold_value;

            start <= '1';

            --modulul preia cererea pe frontul crescator
            wait until rising_edge(clk);

            --dezactivez start dupa acceptarea cererii
            wait until falling_edge(clk);

            start <= '0';

            --astept terminarea calculului maximum 20 us
            wait until done = '1' for 20 us;

            assert done = '1'
                report test_name & ": TIMEOUT"
                severity failure;

            --astept stabilizarea iesirilor
            wait for 1 ns;

            --verific rezultatul Z
            assert z_score_out = expected_z
                report test_name & ": Z_SCORE INCORRECT"
                severity failure;

            --verific detectarea anomaliei
            assert is_anomaly = expected_anomaly
                report test_name & ": IS_ANOMALY INCORRECT"
                severity failure;

            --verific validitatea scorului
            assert z_score_valid = expected_valid
                report test_name & ": Z_SCORE_VALID INCORRECT"
                severity failure;

            --verific cazul cu deviatie standard zero
            assert stddev_zero = expected_zero
                report test_name & ": STDDEV_ZERO INCORRECT"
                severity failure;

            --verific depasirea domeniului
            assert overflow = expected_overflow
                report test_name & ": OVERFLOW INCORRECT"
                severity failure;

            report test_name & ": PASS"
                severity note;

        end procedure;

    begin

        --resetez modulul
        rst <= '1';
        start <= '0';

        wait for 30 ns;

        rst <= '0';

        wait until rising_edge(clk);
        wait for 1 ns;

        report "RESET: PASS"
            severity note;

        --TEST 1: scor z pozitiv, fara anomalie
        --x=12, media=10, varianta=1
        --deviatia standard este 1, iar scorul z este 2
        --pragul este 3
        run_test(
            "TEST 1 - Scor Z pozitiv, normal",
            X"000C0000",
            X"000A0000",
            X"00010000",
            X"00030000",

            X"00020000",
            '0', '1', '0', '0'
        );

        --TEST 2: anomalie pozitiva
        --x=14, media=10, varianta=1
        --scorul z este 4, peste pragul 3
        run_test(
            "TEST 2 - Anomalie pozitiva",
            X"000E0000",
            X"000A0000",
            X"00010000",
            X"00030000",

            X"00040000",
            '1', '1', '0', '0'
        );

        --TEST 3: anomalie negativa
        --x=6, media=10, varianta=1
        --scorul z este -4, iar valoarea absoluta depaseste pragul
        run_test(
            "TEST 3 - Anomalie negativa",
            X"00060000",
            X"000A0000",
            X"00010000",
            X"00030000",

            X"FFFC0000",
            '1', '1', '0', '0'
        );

        --TEST 4: scorul z este egal cu pragul
        --comparatorul foloseste abs(z) > prag
        --egalitatea nu este considerata anomalie
        run_test(
            "TEST 4 - Scor Z egal cu pragul",
            X"000D0000",
            X"000A0000",
            X"00010000",
            X"00030000",

            X"00030000",
            '0', '1', '0', '0'
        );

        --TEST 5: valori fractionare
        --x=2.5, media=2, varianta=0.25
        --deviatia standard este 0.5, iar scorul z este 1
        --pragul este 0.75, deci apare o anomalie
        run_test(
            "TEST 5 - Valori fractionare",
            X"00028000",
            X"00020000",
            X"00004000",
            X"0000C000",

            X"00010000",
            '1', '1', '0', '0'
        );

        --TEST 6: deviatie standard zero si x egal cu media
        --scorul z nu poate fi calculat
        --modulul nu raporteaza anomalie daca x este egal cu media
        run_test(
            "TEST 6 - Sigma zero, x egal cu media",
            X"000A0000",
            X"000A0000",
            X"00000000",
            X"00030000",

            X"00000000",
            '0', '0', '1', '0'
        );

        --TEST 7: deviatie standard zero si x diferit de medie
        --scorul z nu poate fi calculat
        --modulul raporteaza anomalie daca x difera de medie
        run_test(
            "TEST 7 - Sigma zero, x diferit de media",
            X"000B0000",
            X"000A0000",
            X"00000000",
            X"00030000",

            X"00000000",
            '1', '0', '1', '0'
        );

        --TEST 8: overflow la calculul diferentei
        --valorile extreme nu permit reprezentarea diferentei pe 32 de biti
        --modulul trebuie sa semnaleze overflow si scor invalid
        run_test(
            "TEST 8 - Overflow la diferenta",
            X"7FFFFFFF",
            X"80000000",
            X"00010000",
            X"00030000",

            X"00000000",
            '1', '0', '0', '1'
        );

        --afisez rezultatul final
        report "========================================"
            severity note;

        report "TOATE TESTELE Z_SCORE_ENGINE AU TRECUT!"
            severity note;

        report "========================================"
            severity note;

        std.env.stop;

        wait;

    end process;

end Behavioral;
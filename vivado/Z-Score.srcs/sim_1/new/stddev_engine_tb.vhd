library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

--testez modulul care calculeaza abaterea standard
--intrarea si iesirea sunt in format Q15.16
--verific mai multe valori si precizia rezultatului

entity stddev_engine_tb is
end stddev_engine_tb;

architecture Behavioral of stddev_engine_tb is

    --declar componenta testata
    component stddev_engine is
        Port (
            clk         : in  STD_LOGIC;
            rst         : in  STD_LOGIC;
            start       : in  STD_LOGIC;

            variance_in : in  STD_LOGIC_VECTOR(31 downto 0);

            stddev_out  : out STD_LOGIC_VECTOR(31 downto 0);
            busy        : out STD_LOGIC;
            done        : out STD_LOGIC
        );
    end component;

    --semnale pentru test
    signal clk         : STD_LOGIC := '0';
    signal rst         : STD_LOGIC := '0';
    signal start       : STD_LOGIC := '0';

    signal variance_in : STD_LOGIC_VECTOR(31 downto 0)
                       := (others => '0');

    signal stddev_out  : STD_LOGIC_VECTOR(31 downto 0);
    signal busy        : STD_LOGIC;
    signal done        : STD_LOGIC;

    constant CLK_PERIOD : time := 10 ns;

begin

    --conectez modulul testat
    UUT : stddev_engine
        port map (
            clk         => clk,
            rst         => rst,
            start       => start,

            variance_in => variance_in,

            stddev_out  => stddev_out,
            busy        => busy,
            done        => done
        );

    --generez ceasul de 100 MHz
    clk_process : process
    begin
        clk <= '0';
        wait for CLK_PERIOD / 2;

        clk <= '1';
        wait for CLK_PERIOD / 2;
    end process;

    --procedura pentru fiecare test
    stim_proc : process

        procedure test_stddev(
            constant test_name       : in STRING;
            constant variance_value  : in STD_LOGIC_VECTOR(31 downto 0);
            constant expected_result : in STD_LOGIC_VECTOR(31 downto 0)
        ) is
        begin

            --pregatesc datele pe frontul descrescator
            wait until falling_edge(clk);

            variance_in <= variance_value;
            start <= '1';

            --modulul preia cererea pe frontul crescator
            wait until rising_edge(clk);

            start <= '0';

            --astept finalizarea calculului maximum 2 us
            wait until done = '1' for 2 us;

            assert done = '1'
                report test_name & ": TIMEOUT"
                severity failure;

            --verific rezultatul obtinut
            assert stddev_out = expected_result
                report test_name & ": REZULTAT INCORRECT"
                severity failure;

            report test_name & ": PASS"
                severity note;

        end procedure;

    begin

        --resetez modulul
        rst <= '1';
        start <= '0';

        wait for 20 ns;

        rst <= '0';

        wait until rising_edge(clk);

        report "RESET: PASS"
            severity note;

        --TEST 1: varianta 0
        --radacina patrata este 0
        test_stddev(
            "TEST 1 - Varianta 0",
            X"00000000",
            X"00000000"
        );

        --TEST 2: varianta 0.25
        --radacina patrata este 0.5
        --0.25 = 0x00004000
        --0.5 = 0x00008000
        test_stddev(
            "TEST 2 - Varianta 0.25",
            X"00004000",
            X"00008000"
        );

        --TEST 3: varianta 2.25
        --radacina patrata este 1.5
        test_stddev(
            "TEST 3 - Varianta 2.25",
            X"00024000",
            X"00018000"
        );

        --TEST 4: varianta 4
        --radacina patrata este 2
        test_stddev(
            "TEST 4 - Varianta 4",
            X"00040000",
            X"00020000"
        );

        --TEST 5: varianta 25
        --radacina patrata este 5
        test_stddev(
            "TEST 5 - Varianta 25",
            X"00190000",
            X"00050000"
        );

        --TEST 6: varianta 2
        --verific precizia rezultatului in Q15.16
        --sqrt(2) este aproximativ 1.41421356
        --rezultatul trunchiat este 92681 = 0x00016A09
        test_stddev(
            "TEST 6 - Varianta 2",
            X"00020000",
            X"00016A09"
        );

        --afisez rezultatul final
        report "========================================"
            severity note;

        report "TOATE TESTELE STDDEV ENGINE AU TRECUT!"
            severity note;

        report "========================================"
            severity note;

        std.env.stop;

        wait;

    end process;

end Behavioral;
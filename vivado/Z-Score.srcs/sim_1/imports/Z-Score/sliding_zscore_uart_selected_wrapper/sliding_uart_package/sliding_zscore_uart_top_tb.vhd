library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity sliding_zscore_uart_top_tb is
end entity;

architecture simulation of sliding_zscore_uart_top_tb is

    constant C_CLK_FREQ_HZ : positive := 1_000_000;
    constant C_BAUD_RATE   : positive := 10_000;
    constant C_CLK_PERIOD  : time := 1 us;
    constant C_BIT_PERIOD  : time := C_CLK_PERIOD * (C_CLK_FREQ_HZ / C_BAUD_RATE);

    type byte_array_t is array (0 to 8) of std_logic_vector(7 downto 0);

    type captured_bytes_t is array (0 to 127) of std_logic_vector(7 downto 0);

    signal clk         : std_logic := '0';
    signal reset_btn   : std_logic := '1';
    signal uart_rx_pin : std_logic := '1';
    signal uart_tx_pin : std_logic;

    signal captured_bytes : captured_bytes_t :=
        (others => (others => '0'));

    signal captured_count : natural range 0 to 128 := 0;

begin

    clk <= not clk after C_CLK_PERIOD / 2;

    --monitorizez octetii transmisi de FPGA
    uart_tx_monitor : process
        variable b : std_logic_vector(7 downto 0);
    begin
        loop
            wait until falling_edge(uart_tx_pin);

            --astept mijlocul primului bit de date
            wait for C_BIT_PERIOD + C_BIT_PERIOD / 2;

            --citesc bitii incepand cu LSB
            for i in 0 to 7 loop
                b(i) := uart_tx_pin;

                if i < 7 then
                    wait for C_BIT_PERIOD;
                end if;
            end loop;

            --verific bitul de stop
            wait for C_BIT_PERIOD;

            assert uart_tx_pin = '1'
                report "UART TX: invalid stop bit"
                severity failure;

            if captured_count < captured_bytes'length then
                captured_bytes(captured_count) <= b;
                captured_count <= captured_count + 1;
            else
                assert false
                    report "UART monitor buffer is full"
                    severity failure;
            end if;
        end loop;
    end process;

    --instantez modulul principal
    dut : entity work.sliding_zscore_uart_top
        generic map (
            CLK_FREQ_HZ => C_CLK_FREQ_HZ,
            BAUD_RATE => C_BAUD_RATE,
            MAX_WINDOW => 64,
            RX_FIFO_DEPTH => 64,
            TX_FIFO_DEPTH => 64
        )
        port map (
            CLK100MHZ => clk,
            RESET_BTN => reset_btn,
            UART_RXD_OUT => uart_rx_pin,
            UART_TXD_IN => uart_tx_pin
        );

    stimulus : process

        variable response : byte_array_t;
        variable response_read_index : natural := 0;
        variable z_raw : signed(31 downto 0);

        procedure send_byte(
            signal serial_line : out std_logic;
            constant value : in std_logic_vector(7 downto 0)
        ) is
        begin
            serial_line <= '0';
            wait for C_BIT_PERIOD;

            for i in 0 to 7 loop
                serial_line <= value(i);
                wait for C_BIT_PERIOD;
            end loop;

            serial_line <= '1';
            wait for C_BIT_PERIOD;
        end procedure;

        procedure send_sample(
            constant b0, b1, b2, b3 : in std_logic_vector(7 downto 0)
        ) is
        begin
            send_byte(uart_rx_pin, x"53");
            send_byte(uart_rx_pin, b0);
            send_byte(uart_rx_pin, b1);
            send_byte(uart_rx_pin, b2);
            send_byte(uart_rx_pin, b3);
        end procedure;

        procedure read_byte(
            variable value : out std_logic_vector(7 downto 0)
        ) is
        begin
            --astept pana receptionez urmatorul octet
            while captured_count <= response_read_index loop
                wait for C_CLK_PERIOD;
            end loop;

            value := captured_bytes(response_read_index);
            response_read_index := response_read_index + 1;
        end procedure;

        procedure read_response(
            variable response : out byte_array_t
        ) is
            variable b : std_logic_vector(7 downto 0);
        begin
            for i in 0 to 8 loop
                read_byte(b);
                response(i) := b;
            end loop;
        end procedure;

        procedure check_echo(
            constant response : in byte_array_t;
            constant b0, b1, b2, b3 : in std_logic_vector(7 downto 0);
            constant test_name : in string
        ) is
        begin
            assert response(5) = b0 and response(6) = b1 and
                   response(7) = b2 and response(8) = b3
                report test_name & ": incorrect echoed sample bytes"
                severity failure;
        end procedure;

    begin

        --activez resetul pentru initializare
        reset_btn <= '1';
        uart_rx_pin <= '1';

        wait for 20 * C_CLK_PERIOD;
        wait until rising_edge(clk);

        reset_btn <= '0';

        wait for 20 * C_CLK_PERIOD;

        --configurez N=4 si T=3.0
        send_byte(uart_rx_pin, x"43");
        send_byte(uart_rx_pin, x"04");
        send_byte(uart_rx_pin, x"00");
        send_byte(uart_rx_pin, x"00");
        send_byte(uart_rx_pin, x"00");
        send_byte(uart_rx_pin, x"03");
        send_byte(uart_rx_pin, x"00");

        --primele patru esantioane sunt folosite pentru initializare
        send_sample(x"00", x"00", x"0A", x"00"); --10.0
        read_response(response);

        assert response(0)(5) = '1' and response(0)(1) = '0'
            report "UART TEST 1: first sample must be warm-up/invalid"
            severity failure;

        check_echo(response, x"00", x"00", x"0A", x"00", "UART TEST 1");
        report "UART TEST 1 - first warm-up response: PASS" severity note;

        send_sample(x"00", x"00", x"14", x"00"); --20.0
        read_response(response);

        assert response(0)(5) = '1' and response(0)(1) = '0'
            report "UART TEST 2: second sample must be warm-up/invalid"
            severity failure;

        report "UART TEST 2 - second warm-up response: PASS" severity note;

        send_sample(x"00", x"00", x"1E", x"00"); --30.0
        read_response(response);

        assert response(0)(5) = '1' and response(0)(1) = '0'
            report "UART TEST 3: third sample must be warm-up/invalid"
            severity failure;

        report "UART TEST 3 - third warm-up response: PASS" severity note;

        send_sample(x"00", x"00", x"28", x"00"); --40.0
        read_response(response);

        assert response(0)(5) = '1' and response(0)(1) = '0'
            report "UART TEST 4: Nth sample must complete warm-up"
            severity failure;

        report "UART TEST 4 - Nth sample completes baseline: PASS" severity note;

        --verific un esantion normal
        send_sample(x"00", x"00", x"1E", x"00"); --30.0
        read_response(response);
        --verific scorul Z primit de la FPGA
        --reconstruiesc scorul Z din cei patru octeti
        z_raw(7 downto 0)   := signed(response(1));
        z_raw(15 downto 8)  := signed(response(2));
        z_raw(23 downto 16) := signed(response(3));
        z_raw(31 downto 24) := signed(response(4));
        assert z_raw = to_signed(29308, 32)
            report "UART TEST 5: incorrect Z-score"
            severity failure;

        assert response(0)(1) = '1' and response(0)(0) = '0'
            report "UART TEST 5: x=30 should be valid and normal"
            severity failure;

        check_echo(response, x"00", x"00", x"1E", x"00", "UART TEST 5");
        report "UART TEST 5 - valid normal sample: PASS" severity note;

        --verific detectarea unei anomalii
        send_sample(x"00", x"00", x"64", x"00"); --100.0
        read_response(response);
        --verific scorul Z pentru anomalia pozitiva
        --reconstruiesc scorul Z din cei patru octeti
        z_raw(7 downto 0)   := signed(response(1));
        z_raw(15 downto 8)  := signed(response(2));
        z_raw(23 downto 16) := signed(response(3));
        z_raw(31 downto 24) := signed(response(4));
        assert z_raw = to_signed(648774, 32)
            report "UART TEST 6: incorrect positive anomaly Z-score"
            severity failure;

        assert response(0)(1) = '1' and response(0)(0) = '1'
            report "UART TEST 6: x=100 should be a valid anomaly"
            severity failure;

        check_echo(response, x"00", x"00", x"64", x"00", "UART TEST 6");
        report "UART TEST 6 - anomaly reported over UART: PASS" severity note;


        --verific detectarea unei anomalii negative
    send_sample(x"00", x"00", x"9C", x"FF"); -- -100.0
    read_response(response);

    assert response(0)(1) = '1' and response(0)(0) = '1'
        report "UART TEST 7: negative anomaly was not detected"
        severity failure;

        --reconstruiesc scorul Z din cei patru octeti
        z_raw(7 downto 0)   := signed(response(1));
        z_raw(15 downto 8)  := signed(response(2));
        z_raw(23 downto 16) := signed(response(3));
        z_raw(31 downto 24) := signed(response(4));
        assert z_raw = to_signed(-1204866, 32)
        report "UART TEST 7: incorrect negative anomaly Z-score"
        severity failure;

        check_echo(response, x"00", x"00", x"9C", x"FF", "UART TEST 7");

        report "UART TEST 7 - negative anomaly: PASS" severity note;
        report "ALL SLIDING_ZSCORE_UART_TOP TESTS PASSED" severity note;
        stop;
        wait;
    end process;

    timeout_guard : process
    begin
        wait for 300 ms;

        assert false
            report "UART top testbench timeout: no complete response received"
            severity failure;

        wait;
    end process;

end architecture;
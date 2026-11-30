library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_rx is
  generic (
    CLK_FREQ_HZ: positive := 100_000_000;
    BAUD_RATE: positive := 115_200
  );
  port (
    clk: in std_logic;
    rst: in std_logic; --reset sincron, activ pe 1
    serial_in: in std_logic;
    data_out: out std_logic_vector(7 downto 0);
    data_valid: out std_logic
  );
end entity;

architecture rtl of uart_rx is
  constant BIT_TICKS: positive := CLK_FREQ_HZ / BAUD_RATE;
  constant HALF_BIT_TICKS: positive := BIT_TICKS / 2;

  type state_t is (IDLE, START_BIT, DATA_BITS, STOP_BIT);

  signal state: state_t := IDLE;
  signal rx_meta: std_logic := '1';
  signal rx_sync: std_logic := '1';
  signal tick_count: natural range 0 to BIT_TICKS := 0;
  signal bit_index: natural range 0 to 7 := 0;
  signal shift_reg: std_logic_vector(7 downto 0) := (others => '0');
  signal data_reg: std_logic_vector(7 downto 0) := (others => '0');
  signal valid_reg: std_logic := '0';

begin
  assert CLK_FREQ_HZ >= BAUD_RATE * 8
    report "Frecventa ceasului este prea mica pentru baud rate-ul ales"
    severity failure;

  data_out <= data_reg;
  data_valid <= valid_reg;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        rx_meta <= '1';
        rx_sync <= '1';
        state <= IDLE;
        tick_count <= 0;
        bit_index <= 0;
        shift_reg <= (others => '0');
        data_reg <= (others => '0');
        valid_reg <= '0';

      else
        --sincronizez semnalul receptionat
        rx_meta <= serial_in;
        rx_sync <= rx_meta;
        valid_reg <= '0';

        case state is
          when IDLE =>
            tick_count <= 0;

            if rx_sync = '0' then
              state <= START_BIT;
            end if;

          when START_BIT =>
            --verific bitul de start la jumatatea intervalului
            if tick_count = HALF_BIT_TICKS - 1 then
              tick_count <= 0;

              if rx_sync = '0' then
                bit_index <= 0;
                state <= DATA_BITS;
              else
                state <= IDLE;
              end if;
            else
              tick_count <= tick_count + 1;
            end if;

          when DATA_BITS =>
            if tick_count = BIT_TICKS - 1 then
              tick_count <= 0;

              --citesc bitii incepand cu LSB
              shift_reg(bit_index) <= rx_sync;

              if bit_index = 7 then
                state <= STOP_BIT;
              else
                bit_index <= bit_index + 1;
              end if;
            else
              tick_count <= tick_count + 1;
            end if;

          when STOP_BIT =>
            if tick_count = BIT_TICKS - 1 then
              tick_count <= 0;

              --accept byte-ul doar daca bitul de stop este 1
              if rx_sync = '1' then
                data_reg <= shift_reg;
                valid_reg <= '1';
              end if;

              state <= IDLE;
            else
              tick_count <= tick_count + 1;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture;
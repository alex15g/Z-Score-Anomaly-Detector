library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_tx is
  generic (
    CLK_FREQ_HZ: positive := 100_000_000;
    BAUD_RATE: positive := 115_200
  );
  port (
    clk: in std_logic;
    rst: in std_logic; --reset sincron, activ pe 1
    data_in: in std_logic_vector(7 downto 0);
    data_valid: in std_logic;
    ready: out std_logic;
    serial_out: out std_logic
  );
end entity;

architecture rtl of uart_tx is

  --numarul de ticuri de ceas pentru transmiterea unui bit
  constant BIT_TICKS: positive := CLK_FREQ_HZ / BAUD_RATE;

  --starile transmisiei UART
  type state_t is (IDLE, START_BIT, DATA_BITS, STOP_BIT);

  signal state: state_t := IDLE;
  signal tick_count: natural range 0 to BIT_TICKS - 1 := 0;
  signal bit_index: natural range 0 to 7 := 0;
  signal data_reg: std_logic_vector(7 downto 0) := (others => '0');

begin

  --verificam daca frecventa ceasului este suficienta
  assert CLK_FREQ_HZ >= BAUD_RATE * 8
    report "Frecventa ceasului este prea mica pentru baud rate-ul ales"
    severity failure;

  --modulul poate primi un byte nou doarin IDLE
  ready <= '1' when state = IDLE else '0';

  --linia UART sta pe 1 in repaus, iar bit start este 0
  with state select serial_out <=
    '1' when IDLE,
    '0' when START_BIT,
    data_reg(bit_index) when DATA_BITS,
    '1' when STOP_BIT;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= IDLE;
        tick_count <= 0;
        bit_index <= 0;
        data_reg <= (others => '0');

      else
        case state is

          when IDLE =>
            tick_count <= 0;

            if data_valid = '1' then
              --salvez byte-ul care trebuie trimis
              data_reg <= data_in;
              bit_index <= 0;
              state <= START_BIT;
            end if;

          when START_BIT =>
            --mentin bitul de start pe durata unui bit
            if tick_count = BIT_TICKS - 1 then
              tick_count <= 0;
              state <= DATA_BITS;
            else
              tick_count <= tick_count + 1;
            end if;

          when DATA_BITS =>
            --transmit bitii prin LSB
            if tick_count = BIT_TICKS - 1 then
              tick_count <= 0;

              if bit_index = 7 then
                state <= STOP_BIT;
              else
                bit_index <= bit_index + 1;
              end if;
            else
              tick_count <= tick_count + 1;
            end if;

          when STOP_BIT =>
            --dupa bitul de stop revin in asteptare
            if tick_count = BIT_TICKS - 1 then
              tick_count <= 0;
              state <= IDLE;
            else
              tick_count <= tick_count + 1;
            end if;

        end case;
      end if;
    end if;
  end process;

end architecture;
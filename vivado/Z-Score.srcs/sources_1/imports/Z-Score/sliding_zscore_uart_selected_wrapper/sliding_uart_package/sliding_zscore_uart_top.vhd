library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--integrez UART, FIFO si nucleul de detectie a anomaliilor
--folosesc comenzile C pentru configurare si S pentru trimiterea esantioanelor

entity sliding_zscore_uart_top is
  generic (
    CLK_FREQ_HZ: positive := 100_000_000;
    BAUD_RATE: positive := 115_200;
    MAX_WINDOW: positive := 64;
    RX_FIFO_DEPTH: positive := 64;
    TX_FIFO_DEPTH: positive := 64
  );
  port (
    CLK100MHZ: in std_logic;
    RESET_BTN: in std_logic; --buton de reset, activ pe 1
    UART_RXD_OUT: in std_logic; --date de la PC
    UART_TXD_IN: out std_logic --date catre PC
  );
end entity;

architecture rtl of sliding_zscore_uart_top is

  type parser_state_t is (
    WAIT_COMMAND,
    CFG_N_LO, CFG_N_HI,
    CFG_T0, CFG_T1, CFG_T2, CFG_T3,
    SAMPLE_B0, SAMPLE_B1, SAMPLE_B2, SAMPLE_B3,
    WAIT_SAMPLE_ACCEPT
  );

  type serializer_state_t is (SERIALIZER_IDLE, SERIALIZER_WRITE);

  signal rst: std_logic;
  signal aresetn_int: std_logic;

  signal rx_byte: std_logic_vector(7 downto 0);
  signal rx_byte_valid: std_logic;
  signal rx_fifo_wr: std_logic;
  signal rx_fifo_full: std_logic;
  signal rx_fifo_rd: std_logic;
  signal rx_fifo_dout: std_logic_vector(7 downto 0);
  signal rx_fifo_empty: std_logic;

  signal parser_state: parser_state_t := WAIT_COMMAND;
  signal n_reg: std_logic_vector(15 downto 0) := x"0010";
  signal threshold_reg: std_logic_vector(31 downto 0) := x"00030000";
  signal sample_shift: std_logic_vector(31 downto 0) := (others => '0');
  signal sample_reg: std_logic_vector(31 downto 0) := (others => '0');
  signal sample_valid: std_logic := '0';

  signal axis_in_ready: std_logic;
  signal axis_out_data: std_logic_vector(71 downto 0);
  signal axis_out_valid: std_logic;
  signal axis_out_ready: std_logic;

  signal tx_fifo_wr: std_logic;
  signal tx_fifo_din: std_logic_vector(7 downto 0);
  signal tx_fifo_full: std_logic;
  signal tx_fifo_rd: std_logic;
  signal tx_fifo_dout: std_logic_vector(7 downto 0);
  signal tx_fifo_empty: std_logic;
  signal tx_byte_valid: std_logic;
  signal tx_byte_ready: std_logic;

  signal serializer_state: serializer_state_t := SERIALIZER_IDLE;
  signal packet_reg: std_logic_vector(71 downto 0) := (others => '0');
  signal byte_index: natural range 0 to 8 := 0;

begin

  --adaptez resetul pentru butonul activ pe 1
  rst <= RESET_BTN;
  aresetn_int <= not RESET_BTN;

  --instantez receptorul UART
  uart_rx_i: entity work.uart_rx
    generic map (CLK_FREQ_HZ => CLK_FREQ_HZ, BAUD_RATE => BAUD_RATE)
    port map (
      clk => CLK100MHZ, rst => rst, serial_in => UART_RXD_OUT,
      data_out => rx_byte, data_valid => rx_byte_valid
    );

  rx_fifo_wr <= rx_byte_valid;

  --stochez octetii receptionati
  rx_fifo_i: entity work.sync_fifo
    generic map (DATA_WIDTH => 8, DEPTH => RX_FIFO_DEPTH)
    port map (
      clk => CLK100MHZ, rst => rst,
      wr_en => rx_fifo_wr, din => rx_byte, full => rx_fifo_full,
      rd_en => rx_fifo_rd, dout => rx_fifo_dout, empty => rx_fifo_empty
    );

  rx_fifo_rd <= '1' when (rx_fifo_empty = '0' and parser_state /= WAIT_SAMPLE_ACCEPT) else '0';

  process(CLK100MHZ)
  begin
    if rising_edge(CLK100MHZ) then
      if rst = '1' then
        parser_state <= WAIT_COMMAND;
        n_reg <= x"0010";
        threshold_reg <= x"00030000";
        sample_shift <= (others => '0');
        sample_reg <= (others => '0');
        sample_valid <= '0';
      else
        case parser_state is

          when WAIT_COMMAND =>
            if rx_fifo_rd = '1' then
              if rx_fifo_dout = x"43" then
                parser_state <= CFG_N_LO;
              elsif rx_fifo_dout = x"53" then
                parser_state <= SAMPLE_B0;
              else
                --ignor comenzile necunoscute
                parser_state <= WAIT_COMMAND;
              end if;
            end if;

          when CFG_N_LO =>
            if rx_fifo_rd = '1' then
              n_reg(7 downto 0) <= rx_fifo_dout;
              parser_state <= CFG_N_HI;
            end if;

          when CFG_N_HI =>
            if rx_fifo_rd = '1' then
              n_reg(15 downto 8) <= rx_fifo_dout;
              parser_state <= CFG_T0;
            end if;

          when CFG_T0 =>
            if rx_fifo_rd = '1' then
              threshold_reg(7 downto 0) <= rx_fifo_dout;
              parser_state <= CFG_T1;
            end if;

          when CFG_T1 =>
            if rx_fifo_rd = '1' then
              threshold_reg(15 downto 8) <= rx_fifo_dout;
              parser_state <= CFG_T2;
            end if;

          when CFG_T2 =>
            if rx_fifo_rd = '1' then
              threshold_reg(23 downto 16) <= rx_fifo_dout;
              parser_state <= CFG_T3;
            end if;

          when CFG_T3 =>
            if rx_fifo_rd = '1' then
              threshold_reg(31 downto 24) <= rx_fifo_dout;
              parser_state <= WAIT_COMMAND;
            end if;

          when SAMPLE_B0 =>
            if rx_fifo_rd = '1' then
              sample_shift(7 downto 0) <= rx_fifo_dout;
              parser_state <= SAMPLE_B1;
            end if;

          when SAMPLE_B1 =>
            if rx_fifo_rd = '1' then
              sample_shift(15 downto 8) <= rx_fifo_dout;
              parser_state <= SAMPLE_B2;
            end if;

          when SAMPLE_B2 =>
            if rx_fifo_rd = '1' then
              sample_shift(23 downto 16) <= rx_fifo_dout;
              parser_state <= SAMPLE_B3;
            end if;

          when SAMPLE_B3 =>
            if rx_fifo_rd = '1' then
              sample_reg <= rx_fifo_dout & sample_shift(23 downto 0);
              sample_valid <= '1';
              parser_state <= WAIT_SAMPLE_ACCEPT;
            end if;

          when WAIT_SAMPLE_ACCEPT =>
            if sample_valid = '1' and axis_in_ready = '1' then
              sample_valid <= '0';
              parser_state <= WAIT_COMMAND;
            end if;

        end case;
      end if;
    end if;
  end process;

  --conectez nucleul de detectie
  zscore_i: entity work.sliding_zscore_axi_wrapper_parallel_radix4
    generic map (MAX_WINDOW => MAX_WINDOW)
    port map (
      clk => CLK100MHZ,
      aresetn => aresetn_int,
      s_axis_tdata => sample_reg,
      s_axis_tvalid => sample_valid,
      s_axis_tready => axis_in_ready,
      window_size_in => n_reg,
      threshold_in => threshold_reg,
      m_axis_tdata => axis_out_data,
      m_axis_tvalid => axis_out_valid,
      m_axis_tready => axis_out_ready
    );

  --accept rezultatul si il pregatesc pentru transmitere
  axis_out_ready <= '1' when serializer_state = SERIALIZER_IDLE else '0';

  with byte_index select tx_fifo_din <=
    packet_reg(7 downto 0) when 0,
    packet_reg(15 downto 8) when 1,
    packet_reg(23 downto 16) when 2,
    packet_reg(31 downto 24) when 3,
    packet_reg(39 downto 32) when 4,
    packet_reg(47 downto 40) when 5,
    packet_reg(55 downto 48) when 6,
    packet_reg(63 downto 56) when 7,
    packet_reg(71 downto 64) when others;

  tx_fifo_wr <= '1' when (serializer_state = SERIALIZER_WRITE and tx_fifo_full = '0') else '0';

  process(CLK100MHZ)
  begin
    if rising_edge(CLK100MHZ) then
      if rst = '1' then
        serializer_state <= SERIALIZER_IDLE;
        packet_reg <= (others => '0');
        byte_index <= 0;
      else
        case serializer_state is

          when SERIALIZER_IDLE =>
            if axis_out_valid = '1' and axis_out_ready = '1' then
              packet_reg <= axis_out_data;
              byte_index <= 0;
              serializer_state <= SERIALIZER_WRITE;
            end if;

          when SERIALIZER_WRITE =>
            if tx_fifo_wr = '1' then
              if byte_index = 8 then
                byte_index <= 0;
                serializer_state <= SERIALIZER_IDLE;
              else
                byte_index <= byte_index + 1;
              end if;
            end if;

        end case;
      end if;
    end if;
  end process;

  --stochez octetii care urmeaza sa fie transmisi
  tx_fifo_i: entity work.sync_fifo
    generic map (DATA_WIDTH => 8, DEPTH => TX_FIFO_DEPTH)
    port map (
      clk => CLK100MHZ, rst => rst,
      wr_en => tx_fifo_wr, din => tx_fifo_din, full => tx_fifo_full,
      rd_en => tx_fifo_rd, dout => tx_fifo_dout, empty => tx_fifo_empty
    );

  tx_fifo_rd <= '1' when (tx_fifo_empty = '0' and tx_byte_ready = '1') else '0';
  tx_byte_valid <= tx_fifo_rd;

  --transmit octetii catre PC
  uart_tx_i: entity work.uart_tx
    generic map (CLK_FREQ_HZ => CLK_FREQ_HZ, BAUD_RATE => BAUD_RATE)
    port map (
      clk => CLK100MHZ, rst => rst,
      data_in => tx_fifo_dout, data_valid => tx_byte_valid,
      ready => tx_byte_ready, serial_out => UART_TXD_IN
    );

end architecture;
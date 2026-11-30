library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sync_fifo is
  generic (
    DATA_WIDTH: positive := 8;
    DEPTH: positive := 64
  );
  port (
    clk: in std_logic;
    rst: in std_logic;--reset sincron, activ pe 1
    wr_en: in std_logic;
    din: in std_logic_vector(DATA_WIDTH - 1 downto 0);
    full: out std_logic;
    rd_en: in std_logic;
    dout: out std_logic_vector(DATA_WIDTH - 1 downto 0);
    empty: out std_logic
  );
end entity;

architecture rtl of sync_fifo is
  type memory_t is array (0 to DEPTH - 1) of std_logic_vector(DATA_WIDTH - 1 downto 0);
  signal memory: memory_t := (others => (others => '0'));
  signal wr_ptr: natural range 0 to DEPTH - 1 := 0;
  signal rd_ptr: natural range 0 to DEPTH - 1 := 0;
  signal used: natural range 0 to DEPTH := 0;

begin
  full <= '1' when used = DEPTH else '0';
  empty <= '1' when used = 0 else '0';

  --afisez direct primul element disponibil
  dout <= memory(rd_ptr) when used > 0 else (others => '0');

  process(clk)
    variable do_read: boolean;
    variable do_write: boolean;
  begin
    if rising_edge(clk) then
      if rst = '1' then
        wr_ptr <= 0;
        rd_ptr <= 0;
        used <= 0;

      else
        --verific daca pot citi si scrie
        do_read := (rd_en = '1' and used > 0);
        do_write := (wr_en = '1' and (used < DEPTH or do_read));

        if do_write then
          memory(wr_ptr) <= din;

          if wr_ptr = DEPTH - 1 then
            wr_ptr <= 0;
          else
            wr_ptr <= wr_ptr + 1;
          end if;
        end if;

        if do_read then
          if rd_ptr = DEPTH - 1 then
            rd_ptr <= 0;
          else
            rd_ptr <= rd_ptr + 1;
          end if;
        end if;

        --actualizez numarul de elemente din FIFO
        if do_write and not do_read then
          used <= used + 1;
        elsif do_read and not do_write then
          used <= used - 1;
        end if;
      end if;
    end if;
  end process;
end architecture;
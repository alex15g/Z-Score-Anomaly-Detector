# Testarea hardware a detectorului Z-Score

## Pregatire

1. Programeaza Basys 3 cu bitstream-ul curent `sliding_zscore_uart_top.bit`.
2. Conecteaza placa la portul J4 PROG/UART.
3. Activeaza mediul virtual din folderul proiectului:
   `.\.venv\Scripts\Activate.ps1` (PowerShell; corecteaza numele folderului daca ai un mediu virtual numit altfel).
4. Verifica portul serial cu:
   `python -m serial.tools.list_ports -v`

## Test offline

`python run_hardware_tests.py --dry-run`

Acesta verifica secventa si modelul software. Nu comunica cu FPGA-ul si nu constituie validare hardware.

## Test fizic

Inainte de rulare, apasa si elibereaza BTNC pe Basys 3 pentru a aduce FPGA-ul si modelul Python la o stare initiala cunoscuta. Apoi ruleaza:

`python run_hardware_tests.py --port COM11`

Inlocuieste `COM11` cu portul identificat pe calculator. Baud rate implicit: 115200.

Scriptul ruleaza 45 de scenarii directionate si 100 de probe pseudo-aleatorii cu seed fix. Unele scenarii contin mai multe esantioane; de aceea numarul total de tranzactii UART este mai mare decat 145.

Rezultatele sunt salvate in:
- `results/hardware_test_results.csv`
- `results/hardware_test_summary.txt`

`PASS` pe hardware inseamna egalitate exacta intre status, scorul Z raw Q15.16 si ecoul esantionului. `MODEL_ONLY` apare numai la `--dry-run` si nu inseamna testare FPGA.

Daca testul este intrerupt sau trebuie reluat, reseteaza din nou placa cu BTNC inainte de o noua rulare. Scriptul cere confirmarea resetului implicit; `--skip-reset-prompt` dezactiveaza doar confirmarea, nu executa resetul.

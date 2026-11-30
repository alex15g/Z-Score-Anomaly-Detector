# Python verification for FPGA Z-Score project

Acest proiect contine o referinta software fixed-point, teste offline si functii pentru protocolul UART folosit de top-level-ul VHDL.

## Instalare in Windows

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip
python -m pip install -r requirements.txt
```

## Teste offline

```powershell
python -m unittest -v
```

Testele offline nu necesita placa FPGA conectata.

## Protocol UART

- Configurare: `C` + N pe 2 bytes little-endian + prag signed Q15.16 pe 4 bytes little-endian.
- Esantion: `S` + sample signed Q15.16 pe 4 bytes little-endian.
- Raspuns: 9 bytes: status + Z-Score pe 4 bytes + sample pe 4 bytes.

Comunicarea fizica se testeaza cand placa Basys 3 este disponibila. Portul COM trebuie identificat in Windows Device Manager.

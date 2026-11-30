from serial.tools import list_ports


ports = list(list_ports.comports())

if not ports:
    print("Nu am gasit niciun port serial.")
else:
    print("Porturi seriale disponibile:")
    for port in ports:
        print(f"{port.device}: {port.description}")

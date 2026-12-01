# Update-Everything

PowerShell-Skript, das einen Windows-PC mit einem Befehl komplett aktualisiert: winget, Microsoft Store, Windows Update (inkl. Treiber), Defender, Office, npm, pip, VS-Code-Erweiterungen, .NET-Tools, PowerShell-Module, WSL sowie - falls vorhanden - Chocolatey, Scoop, pipx und rustup. Vorher: Neustart-Check, Speicherplatz, Wiederherstellungspunkt und Internet-Test.

```powershell
update                # alles aktualisieren
update -DryRun        # Testlauf, installiert nichts
update -NoReboot      # nie automatisch neu starten
```
## Lizenz

Copyright (c) 2026 Nico Mazenauer ([niramze](https://github.com/niramze)).

Freigegeben unter der **PolyForm Noncommercial License 1.0.0** ([LICENSE.md](LICENSE.md)):

- Forken und verwenden ist frei erlaubt.
- Namensnennung mit Verweis auf dieses Repository ist Pflicht: https://github.com/niramze/update-everything
- Keine kommerzielle Nutzung.

Die Datei [NOTICE](NOTICE) muss bei jeder Weitergabe mitgegeben werden.
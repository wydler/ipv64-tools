# ipv64-tools

Sammlung von Werkzeugen rund um [IPv64.net](https://ipv64.net), aktuell mit einem PowerShell-Skript zum Exportieren von DNS-Zonen.

## Enthaltene Skripte

| Skript | Beschreibung |
|---|---|
| [Posh-IPv64-DNS-Zone-Export.ps1](Skripte/Posh-IPv64-DNS-Zone-Export.ps1/Posh-IPv64-DNS-Zone-Export.ps1) | Lädt alle DNS-Domains eines IPv64.net-Kontos über die API und exportiert sie als einzelne BIND-Zonendateien. |

Weitere Details sowie alle Parameter und Hinweise zum Skript finden sich in der [Skript-README](Skripte/Posh-IPv64-DNS-Zone-Export.ps1/README.md).

## Automatisierte Prüfung

Die GitHub Actions prüfen PowerShell-Syntax und PSScriptAnalyzer-Regeln für Windows PowerShell 5.1 und PowerShell 7. Vorhandene Pester-Tests werden automatisch ausgeführt.

Die Tests lokal ausführen:

```powershell
Invoke-Pester -Path ".\Skripte"
```

## Repository-Struktur

```text
.
├── .github/
│   └── workflows/       # CI-, YAML-, Renovate- und CodeQL-Prüfungen
├── Skripte/
│   └── Posh-IPv64-DNS-Zone-Export.ps1/
│       ├── Posh-IPv64-DNS-Zone-Export.ps1
│       ├── Posh-IPv64-DNS-Zone-Export.Tests.ps1
│       └── README.md
├── LICENSE
├── renovate.json5
└── README.md
```

## Lizenz

Dieses Projekt steht unter der MIT-Lizenz. Details finden sich in [LICENSE](LICENSE).

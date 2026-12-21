# IPv64.net DNS-Zonenexport

Dieses PowerShell-Skript exportiert alle DNS-Domains eines IPv64.net-Kontos als einzelne BIND-Zonendateien. Die Daten werden ueber die IPv64.net API geladen und mit einem Zeitstempel in einem eigenen Unterverzeichnis gesichert.

## Voraussetzungen

- Windows PowerShell 5.1 oder PowerShell 7
- Netzwerkzugriff auf `https://ipv64.net`
- Ein gueltiger IPv64.net API-Key

## Skript ausfuehren

Von der Skriptkonsole oder PowerShell aus:

```powershell
.\Posh-IPv64-DNS-Zone-Export.ps1 -ApiKey "DEIN-API-KEY"
```

Mit einem eigenen Zielverzeichnis:

```powershell
.\Posh-IPv64-DNS-Zone-Export.ps1 `
  -ApiKey "DEIN-API-KEY" `
  -BackupRoot "C:\DNS-Backup"
```

Mit eigener SOA-Konfiguration:

```powershell
.\Posh-IPv64-DNS-Zone-Export.ps1 `
  -ApiKey "DEIN-API-KEY" `
  -PrimaryNameserver "ns1.example.de" `
  -HostmasterName "hostmaster.example.de"
```

## Parameter

| Parameter | Pflicht | Standardwert | Beschreibung |
|---|---:|---|---|
| `ApiKey` | Ja | - | API-Key fuer die Bearer-Authentifizierung |
| `ApiBase` | Nein | `https://ipv64.net/api/v2` | Basisadresse der IPv64.net API |
| `BackupRoot` | Nein | `.\IPv64-Backup` | Zielverzeichnis fuer alle Exporte |
| `PrimaryNameserver` | Nein | `ns1.ipv64.net` | Primaerer Nameserver im Platzhalter-SOA |
| `HostmasterName` | Nein | `hostmaster` | Hostmaster-Name im Platzhalter-SOA |

Der API-Key wird nicht in einer Umgebungsvariable oder Datei gespeichert und muss bei jedem Aufruf als Parameter uebergeben werden.

## Ausgabe

Ohne `BackupRoot` werden die Dateien standardmaessig unter folgendem Verzeichnis abgelegt:

```text
<Skriptverzeichnis>\IPv64-Backup\<Zeitstempel>\
```

Der Zeitstempel hat das Format `yyyy-MM-dd_HHmmss`. Jede Domain wird als separate Datei gespeichert:

```text
example.de.zone
```

Die erzeugten Dateien enthalten unter anderem:

- einen `ORIGIN`-Eintrag
- einen Standard-`$TTL`
- einen Platzhalter-`SOA`-Record
- die exportierten DNS-Records

## Unterstuetzte Record-Typen

- `A`
- `AAAA`
- `CNAME`
- `MX`
- `TXT`
- `NS`
- `SRV`
- `TLSA`
- `CAA`

Nicht unterstuetzte Record-Typen werden uebersprungen und mit einer Warnung ausgegeben.

Inaktive Records bleiben in der Zonendatei sichtbar und erhalten bei Bedarf Kommentare wie `; STATE=...` oder `; PENDING_DNS`.

## SOA-Hinweis

Das Skript erzeugt absichtlich einen Platzhalter-SOA:

- Primaerer Nameserver: `ns1.ipv64.net` als Standard
- Hostmaster: `hostmaster` als Standard
- Serial: aktuelles Datum mit dem Taeglichen Suffix `01`
- Refresh: `3600`
- Retry: `900`
- Expire: `1209600`
- Negative Cache TTL: `3600`

Vor einer produktiven Verwendung sollten `PrimaryNameserver` und `HostmasterName` auf die eigenen DNS-Einstellungen angepasst werden.

## Fehlerbehandlung

Der Export wird bei folgenden Situationen abgebrochen:

- fehlender oder leerer API-Key
- ungueltige API-Basisadresse oder Schema
- API-Antwort mit keinem gueltigen Datenobjekt
- keine gefundenen Domains
- ungueltiger Domainname
- ungueltiger TTL
- leerer Record-Inhalt
- ungueltige A-, AAAA-, MX-, SRV- oder CAA-Daten

Bereits erzeugte Dateien werden nicht automatisch geloescht. Jeder erfolgreiche Lauf erstellt ein neues timestampbezogenes Verzeichnis.

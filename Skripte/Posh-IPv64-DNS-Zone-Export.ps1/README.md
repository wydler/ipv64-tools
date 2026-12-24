# IPv64.net DNS-Zonenexport

Dieses PowerShell-Skript exportiert alle DNS-Domains eines IPv64.net-Kontos als einzelne BIND-Zonendateien. Die Daten werden ueber die IPv64.net API geladen und mit einem Zeitstempel in einem eigenen Unterverzeichnis gesichert.

## Voraussetzungen

- Windows PowerShell 5.1 oder PowerShell 7
- Netzwerkzugriff auf `https://ipv64.net`
- Ein gueltiger IPv64.net API-Key

## Skript ausfuehren

Lege den API-Key einmalig als Text in `ipv64-api-key.txt` im selben Verzeichnis wie das Skript. Diese Datei wird nicht ins Repository aufgenommen. Anschliessend kannst du das Skript ohne Key-Parameter starten:

```powershell
.\Posh-IPv64-DNS-Zone-Export.ps1
```

Alternativ kannst du weiterhin den Parameter `-ApiKey` verwenden oder mit `-ApiKeyFile` einen anderen Dateipfad angeben.

Mit einem eigenen Zielverzeichnis:

```powershell
.\Posh-IPv64-DNS-Zone-Export.ps1 `
  -BackupRoot "C:\DNS-Backup"
```

Mit eigener SOA-Konfiguration:

```powershell
.\Posh-IPv64-DNS-Zone-Export.ps1 `
  -PrimaryNameserver "ns1.example.de" `
  -HostmasterName "hostmaster.example.de"
```

## Parameter

| Parameter | Pflicht | Standardwert | Beschreibung |
|---|---:|---|---|
| `ApiKey` | Nein | Wert aus `ApiKeyFile` | API-Key fuer die Bearer-Authentifizierung; ueberschreibt die Datei |
| `ApiKeyFile` | Nein | `ipv64-api-key.txt` neben dem Skript | Datei mit dem API-Key |
| `ApiBase` | Nein | `https://ipv64.net/api/v2` | Basisadresse der IPv64.net API |
| `BackupRoot` | Nein | `.\IPv64-Backup` | Zielverzeichnis fuer alle Exporte |
| `PrimaryNameserver` | Nein | `ns1.ipv64.net` | Primaerer Nameserver im Platzhalter-SOA |
| `HostmasterName` | Nein | `hostmaster` | Hostmaster-Name im Platzhalter-SOA |

Die lokale Key-Datei ist in `.gitignore` eingetragen. Achte darauf, sie nicht manuell zu committen oder weiterzugeben.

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

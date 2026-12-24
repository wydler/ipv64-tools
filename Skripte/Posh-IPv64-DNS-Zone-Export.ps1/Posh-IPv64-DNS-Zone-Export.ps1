<#
.SYNOPSIS
    Exportiert die IPv64.net-DNS-Domainrecords als einzelne BIND-Zonendateien.

.DESCRIPTION
    Ruft alle DNS-Domains inklusive ihrer Records ueber die IPv64.net API ab.
    Jeder Export wird in einem eigenen timestampbezogenen Unterverzeichnis gespeichert.
    Nicht unterstuetzte Record-Typen werden mit einem Hinweis uebergangen.

    Der API-Key wird standardmaessig aus ipv64-api-key.txt neben dem Skript gelesen.
    Alternativ kann er ueber den Parameter ApiKey uebergeben werden.

.PARAMETER ApiKey
    API-Key fuer die Bearer-Authentifizierung bei IPv64.net.
    Optional; ueberschreibt den Wert aus ApiKeyFile.

.PARAMETER ApiKeyFile
    Datei mit dem API-Key. Standardwert: ipv64-api-key.txt neben dem Skript.

.PARAMETER ApiBase
    Basisadresse der IPv64.net API.
    Standardwert: https://ipv64.net/api/v2

.PARAMETER BackupRoot
    Zielverzeichnis fuer alle Exporte.
    Standardwert: Unterverzeichnis IPv64-Backup des Skriptverzeichnisses.

.PARAMETER PrimaryNameserver
    Primaerer Nameserver fuer den Platzhalter-SOA-Record.
    Standardwert: ns1.ipv64.net

.PARAMETER HostmasterName
    Hostmaster-Name fuer den Platzhalter-SOA-Record.
    Standardwert: hostmaster

.EXAMPLE
    .\Posh-IPv64-DNS-Zone-Export.ps1

    Liest den API-Key aus ipv64-api-key.txt neben dem Skript.

.EXAMPLE
    .\Posh-IPv64-DNS-Zone-Export.ps1 -ApiKey "API-KEY" -BackupRoot "C:\DNS-Backup"

    Verwendet den angegebenen API-Key und das angegebene Zielverzeichnis.

.NOTES
    Die erzeugten SOA-Records enthalten Platzhalterwerte. Vor einer produktiven
    Verwendung muessen PrimaryNameserver und HostmasterName angepasst werden.
#>

[CmdletBinding()]
[System.Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Das Skript zeigt den Exportfortschritt interaktiv an.')]
param(
    # Optionaler API-Key; wenn nicht angegeben, wird ApiKeyFile verwendet.
    [string]$ApiKey,

    # Lokale Datei mit dem API-Key. Standardmaessig liegt sie neben dem Skript.
    [string]$ApiKeyFile = (Join-Path $PSScriptRoot "ipv64-api-key.txt"),

    # Basisadresse der IPv64.net API ohne Domain- oder Record-Endpunkt.
    [string]$ApiBase = "https://ipv64.net/api/v2",

    # Zielverzeichnis fuer alle timestampbezogenen Exporte.
    [string]$BackupRoot,

    # Primaerer Nameserver fuer den Platzhalter-SOA-Record.
    [string]$PrimaryNameserver = "ns1.ipv64.net",

    # Hostmaster-Name fuer den Platzhalter-SOA-Record.
    [string]$HostmasterName = "hostmaster"
)

# Das Skript stoppt bei unerwarteten Fehlern, damit kein unvollstaendiger Export entsteht.
$ErrorActionPreference = "Stop"

# Prueft einen vollstaendigen DNS-Namen.
# Erlaubt ASCII-Buchstaben, Zahlen und Bindestriche innerhalb von maximal 63 Zeichen langen Labels.
# Die Gesamtlaenge darf maximal 253 Zeichen betragen; Rueckgabewert ist $true oder $false.
function Test-ValidDnsName {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Name
    )

    # Diese Verzweigung prueft die Gesamtlaenge des Namens.
    # Wenn der Name leer ist oder die 253-Zeichen-Grenze ueberschreitet,
    # wird er als ungueltig abgewiesen. Nur fuer diesen Fehlerfall liefert
    # die Funktion false. Bei einer gueltigen Gesamtlaenge geht die Pruefung
    # weiter zu den einzelnen DNS-Labels.
    if ($Name.Length -lt 1 -or $Name.Length -gt 253) {
        return $false
    }

    $Labels = $Name.TrimEnd(".").Split(".")
    foreach ($Label in $Labels) {
        # Jedes einzelne DNS-Label muss zwischen 1 und 63 Zeichen lang sein
        # und darf nur mit einem Buchstaben oder einer Zahl beginnen und enden.
        # Wenn eines dieser Kriterien nicht erfuellt ist, wird der gesamte
        # Name abgelehnt. Innerhalb des Labels sind Buchstaben, Zahlen und
        # Bindestriche erlaubt. Wenn alle Labels die Regeln erfuellen, endet
        # die Schleife und die Funktion gibt true zurueck.
        if (
            $Label.Length -lt 1 -or
            $Label.Length -gt 63 -or
            $Label -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?$'
        ) {
            return $false
        }
    }

    return $true
}

# Ermittelt, ob ein API-Wert semantisch einen eingeschalteten oder aktiven Zustand darstellt.
# Unterstuetzt booleans sowie die Textwerte 1, true, yes und on; andere Werte gelten als false.
function Test-TruthyValue {
    param(
        [object]$Value
    )

    # Wenn kein Wert vorhanden ist, gibt es keinen aktiven Zustand.
    # Der Rueckgabewert false verhindert dadurch, dass ein fehlendes Feld
    # spaeter versehentlich als eingeschaltet oder bestaetigt interpretiert wird.
    if ($null -eq $Value) {
        return $false
    }

    # Reine Boolean-Werte koennen direkt uebernommen werden.
    # Bei false bleibt das Ergebnis false, bei true bleibt es true.
    # Diese Zweigloesung muss keine Textkonvertierung und Normalisierung vornehmen.
    if ($Value -is [bool]) {
        return $Value
    }

    $Text = ([string]$Value).Trim().ToLowerInvariant()
    return $Text -in @("1", "true", "yes", "on")
}

# Wandelt einen relativen, absoluten oder leeren DNS-Owner in einen absoluten BIND-Namen um.
# Leere Werte und @ verweisen auf die Zonenwurzel; bestehende Endpunkte werden nicht dupliziert.
function ConvertTo-AbsoluteDnsName {
    param(
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$ZoneName
    )

    # Wenn Name leer ist oder genau @ lautet, beschreibt er die Zonenwurzel.
    # In diesem Fall wird der vollstaendige Zonenname mit abschliessendem Punkt
    # zurueckgegeben. Ohne diese Sonderbehandlung koennte ein leerer oder
    # symbolischer Owner in einer ungueltigen BIND-Zeile landen.
    $Text = $Name.Trim()
    if (-not $Text -or $Text -eq "@") {
        return "$ZoneName."
    }

    # Wenn der Name bereits mit einem Punkt endet, ist er bereits absolut.
    # Dann wird er unveraendert zurueckgegeben. Wenn kein Punkt vorhanden ist,
    # erhaelt der Name am Ende einen Punkt, damit BIND ihn nicht relativ zur
    # gerade verarbeiteten Zone interpretiert.
    if ($Text.EndsWith(".")) {
        return $Text
    }

    return "$Text."
}

# Formatiert einen TXT-Inhalt als gueltigen BIND-String.
# Vorhandene aeussere Anfuehrungszeichen werden entfernt, Rueckschraege und innere Anfuehrungszeichen escaped.
function ConvertTo-BindTxtContent {
    param(
        [AllowNull()]
        [object]$Value
    )

    # Wenn der Textwert bereits von aeusseren Anfuehrungszeichen eingeschlossen ist,
    # werden genau diese zwei Begrenzungszeichen einmalig entfernt.
    # Das verhindert eine doppelte Einrahmung. Wenn keine gueltige
    # aeussere Einfassung vorhanden ist, bleibt der Text unveraendert.
    $Text = [string]$Value
    if ($Text.StartsWith('"') -and $Text.EndsWith('"') -and $Text.Length -ge 2) {
        $Text = $Text.Substring(1, $Text.Length - 2)
    }

    $Text = $Text.Replace('\', '\\').Replace('"', '\"')
    return '"' + $Text + '"'
}

# Wenn kein Parameterwert angegeben wurde, wird der API-Key aus der lokalen Datei gelesen.
if (-not $PSBoundParameters.ContainsKey("ApiKey")) {
    if (-not (Test-Path -LiteralPath $ApiKeyFile -PathType Leaf)) {
        throw "API-Key fehlt. Gib -ApiKey an oder lege den Key in '$ApiKeyFile' ab."
    }

    $ApiKey = Get-Content -LiteralPath $ApiKeyFile -Raw
}

# Leere Dateien und Werte, die nur aus Leerzeichen bestehen, werden abgewiesen.
if ([string]::IsNullOrWhiteSpace($ApiKey)) {
    if ($PSBoundParameters.ContainsKey("ApiKey")) {
        throw "Der Parameter ApiKey darf nicht leer oder nur aus Leerzeichen bestehen."
    }

    throw "Der API-Key in '$ApiKeyFile' ist leer."
}

$ApiKey = $ApiKey.Trim()

# Die Basisadresse wird vor dem Aufbau der REST-URI auf ein gueltiges HTTP-Schema geprueft.
try {
    $ApiUri = [System.Uri]$ApiBase
}
catch {
    throw "Der Wert fuer ApiBase ist keine gueltige URI: $ApiBase"
}

# Eine syntaktisch gueltige URI darf fuer diesen Abruf nicht mit einem
# Dateischema oder einem anderen unsicheren/ungeeigneten Schema verwendet werden.
# Nur HTTP und HTTPS werden zugelassen. Bei einer anderen Angabe wird der
# Skriptlauf vor dem ersten Netzwerkzugriff beendet.
if ($ApiUri.Scheme -notin @("http", "https")) {
    throw "ApiBase muss eine HTTP- oder HTTPS-Adresse sein."
}

# Bei direkter Skriptausfuehrung dient PSScriptRoot als stabiler relativer Bezugspunkt.
# Wenn PSScriptRoot verfuegbar ist, wird er als Skriptwurzel verwendet.
# Ist PSScriptRoot leer, beispielsweise bei einer eingebetteten Ausfuehrung,
# wird das aktuelle Arbeitsverzeichnis als stabiler Bezugspunkt verwendet.
if ([string]::IsNullOrWhiteSpace($PSScriptRoot)) {
    $ScriptRoot = (Get-Location).ProviderPath
}
else {
    # PSScriptRoot ist in einer normalen Skriptausfuehrung gefuellt.
    # Dieser Zweig verhindert, dass das Arbeitsverzeichnis statt des
    # eigentlichen Skriptorts fuer relative Standardpfade verwendet wird.
    $ScriptRoot = $PSScriptRoot
}

# Ist kein BackupRoot angegeben, wird automatisch ein Unterverzeichnis
# IPv64-Backup unter dem Skript- oder Arbeitsverzeichnis angelegt.
if ([string]::IsNullOrWhiteSpace($BackupRoot)) {
    $BackupRoot = Join-Path $ScriptRoot "IPv64-Backup"
}
elseif (-not [System.IO.Path]::IsPathRooted($BackupRoot)) {
    # Ein relativer Benutzerpfad wird auf die Skriptwurzel bezogen.
    # Dadurch entstehen keine ueberraschenden Pfade relativ zu einem
    # zufaelligen Startverzeichnis. Absolute Pfade werden in diesem
    # elseif-Zweig bewusst nicht veraendert.
    $BackupRoot = Join-Path $ScriptRoot $BackupRoot
}

# Der absolute Pfad verhindert Mehrdeutigkeiten bei relativen Arbeitsverzeichnissen.
$BackupRoot = [System.IO.Path]::GetFullPath($BackupRoot)

# Nameserver und Hostmaster muessen gueltige DNS-Bestandteile fuer den SOA-Record liefern.
# Wenn der Primaere Nameserver die DNS-Namensregel verletzt, koennte die
# erzeugte SOA-Zeile von BIND abgelehnt werden. Deshalb wird hier vor
# jeder Dateioperation abgebrochen.
if (-not (Test-ValidDnsName $PrimaryNameserver)) {
    throw "PrimaryNameserver ist kein gueltiger DNS-Name: $PrimaryNameserver"
}

# Der Hostmaster wird ohne Zonenendung separat validiert. Erlaubt sind
# Buchstaben, Zahlen, Punkte und Bindestriche. Bei Leerzeichen, Sonderzeichen
# oder ungueltiger Position werden keine Dateien erzeugt.
if ($HostmasterName -notmatch '^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$') {
    throw "HostmasterName ist ungueltig: $HostmasterName"
}

$Headers = @{
    # Bearer-Token wird fuer jede IPv64.net API-Anfrage verwendet.
    Authorization = "Bearer $ApiKey"
    # Nur JSON-Antworten werden von Invoke-RestMethod verarbeitet.
    Accept        = "application/json"
}

# Jeder Lauf bekommt ein eigenes Verzeichnis, damit bereits erzeugte Exporte erhalten bleiben.
$Timestamp = Get-Date -Format "yyyy-MM-dd_HHmmss"
$BackupPath = Join-Path $BackupRoot $Timestamp

# -Force verhindert einen Abbruch, wenn das Zielverzeichnis bereits vorhanden ist.
New-Item -ItemType Directory -Path $BackupPath -Force | Out-Null

Write-Host "IPv64.net DNS Backup" -ForegroundColor Cyan
Write-Host "Backup-Verzeichnis: $BackupPath"

try {
    # Include=records verlangt in einem Durchlauf sowohl Zoneninformationen als auch ihre Records.
    $Response = Invoke-RestMethod `
        -Uri ($ApiBase.TrimEnd("/") + "/domains?include=records") `
        -Headers $Headers `
        -Method Get `
        -TimeoutSec 60
}
catch {
    throw "Abruf der Domains fehlgeschlagen: $($_.Exception.Message)"
}

# Keine Datenanzeige darf als erfolgreicher Export gewertet werden.
# Wenn Invoke-RestMethod null zurueckliefert, war die Antwort nicht brauchbar.
# Ein Export ohne Daten wird deshalb nicht mit einer Erfolgsmeldung beendet.
if ($null -eq $Response) {
    throw "Die API hat keine Antwort geliefert."
}

# Die normale IPv64.net-Antwort erwartet ein Objekt mit einer data-Eigenschaft.
# Nur wenn diese Eigenschaft vorhanden ist, wird sie als Domainliste verwendet.
if ($Response.PSObject.Properties.Name -contains "data") {
    # Die Standardantwort der API kapselt die Domainliste unter data.
    $Domains = @($Response.data)
}
else {
    # Rueckwaertskompatibilitaet fuer Proxies oder lokale Tests, die eine direkte JSON-Liste liefern.
    # Dieser Zweig wird nur ausgewaehlt, wenn keine data-Eigenschaft vorhanden ist.
    # Die komplette Antwort wird dann als Liste von Domainobjekten behandelt.
    $Domains = @($Response)
}

# Eine leere Domainliste ist kein erfolgreicher Sicherungsvorgang.
# Daher wird vor dem Anlegen einzelner Zonen eine klare Ausnahme geworfen.
if ($Domains.Count -eq 0) {
    throw "Keine Domains von der API erhalten."
}

Write-Host "Gefundene Domains: $($Domains.Count)"

$SupportedTypes = @("A", "AAAA", "CNAME", "MX", "TXT", "NS", "SRV", "TLSA", "CAA")
$ExportedDomainCount = 0

foreach ($Domain in $Domains) {
    # Domainnamen werden normalisiert, da API-Werte teilweise mit oder ohne abschliessenden Punkt eintreffen.
    $ZoneName = [string]$Domain.name
    $ZoneName = $ZoneName.Trim().TrimEnd(".")

    # Der normalisierte Name wird vor der Dateierzeugung validiert.
    # Falls er leer, zu lang, durch Sonderzeichen verfaelscht oder
    # ungueltig strukturiert ist, wird der gesamte Lauf abgebrochen,
    # damit keine teilweise fehlerhafte Sicherung ausgegeben wird.
    if (-not (Test-ValidDnsName $ZoneName)) {
        throw "Der API-Domainname ist ungueltig: '$ZoneName'"
    }

    # Der Dateiname wird aus dem Zonenname abgeleitet und gegen Pfadsonderzeichen abgesichert.
    $FileName = "$($ZoneName -replace '[^a-zA-Z0-9._-]', '_').zone"
    $FilePath = Join-Path $BackupPath $FileName

    Write-Host "Exportiere: $ZoneName" -ForegroundColor Yellow

    $Lines = [System.Collections.Generic.List[string]]::new()

    # Die Serial wird aus Datum plus laufender Taeglicher Nummer gebildet.
    $Serial = Get-Date -Format "yyyyMMdd01"

    # BIND-Zonenkopf.
    $Lines.Add("; IPv64.net DNS Backup")
    $Lines.Add("; Domain: $ZoneName")
    $Lines.Add("; Export: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $Lines.Add(";")
    $Lines.Add('$ORIGIN ' + "$ZoneName.")
    $Lines.Add('$TTL 3600')
    $Lines.Add("")

    # Platzhalter-SOA: vor produktiver Nutzung mit echten NS- und Hostmaster-Daten pruefen.
    $Hostmaster = "$HostmasterName.$ZoneName"
    $Lines.Add("@ IN SOA $($PrimaryNameserver.TrimEnd('.')). $($Hostmaster.TrimEnd('.')). (")
    $Lines.Add("    $Serial ; Serial")
    $Lines.Add("    3600     ; Refresh")
    $Lines.Add("    900      ; Retry")
    $Lines.Add("    1209600  ; Expire")
    $Lines.Add("    3600     ; Negative Cache TTL")
    $Lines.Add(")")
    $Lines.Add("")

    $Records = @($Domain.records)

    foreach ($Record in $Records) {
        $Type = ([string]$Record.type).Trim().ToUpperInvariant()

        # Nicht unterstuetzte Typen werden bewusst uebergangen, statt eine eventuell unlesbare Zone zu erzeugen.
        # Falls der Typ in der Liste SupportedTypes fehlt, kann das Skript keine
        # sichere BIND-Darstellung dafuer erzeugen. Dieser Record wird deshalb
        # uebersprungen und der naechste Record verarbeitet.
        if ($Type -notin $SupportedTypes) {
            Write-Host "  Ueberspringe nicht unterstuetzten Record-Typ '$Type' fuer $ZoneName." -ForegroundColor DarkYellow
            continue
        }

        $Content = [string]$Record.content
        $TTL = $null

        # Ein fehlender TTL bekommt einen sicheren Standardwert; ungueltige Werte werden nicht still korrigiert.
        # Dieser erste if-Zweig prueft, ob ein TTL-Feld vorhanden und nicht leer ist.
        # Ist das Feld vorhanden, muss TryParse eine Ganzzahl liefern und der Wert
        # muss mindestens 0 und maximal 2147483647 betragen.
        if ($null -ne $Record.ttl -and -not [string]::IsNullOrWhiteSpace([string]$Record.ttl)) {
            # Bei negativen Werten, Text, Zahlenbruch oder zu grossen Zahlen wird
            # kein stiller Ersatzwert verwendet. Der Export wird beendet, weil ein
            # ungueltiger TTL die semantische Bedeutung des gesamten Records veraendern kann.
            if (-not [int]::TryParse([string]$Record.ttl, [ref]$TTL) -or $TTL -lt 0 -or $TTL -gt 2147483647) {
                throw "Ungueltiger TTL-Wert '$($Record.ttl)' fuer $Type-Record in $ZoneName."
            }
        }
        else {
            # Dieser else-Zweig deckt null-Werte und leere Strings ab.
            # Dafuer wird der feste sichere Standardwert 3600 Sekunden verwendet.
            $TTL = 3600
        }

        # fqdn hat Vorrang; prefix wird fuer Antworten verwendet, die keinen vollstaendigen Owner liefern.
        # Ist fqdn gefuellt, wird dieser vollstaendige Owner verwendet.
        # Fehlt fqdn, wird prefix als kuerzere Beschreibung versucht.
        $Owner = [string]$Record.fqdn
        if ([string]::IsNullOrWhiteSpace($Owner)) {
            $Owner = [string]$Record.prefix
        }

        # Ein DNS-Record ohne Nutzinhalt waere in einer Zonendatei nicht eindeutig belastbar.
        # Leere Record-Inhalte werden deshalb nicht als leere rechte Seite ausgegeben.
        # Der Export stoppt, damit unvollstaendige API-Daten nicht versteckt werden.
        if ([string]::IsNullOrWhiteSpace($Content)) {
            throw "Leerer Inhalt fuer $Type-Record in $ZoneName."
        }

        $Owner = ConvertTo-AbsoluteDnsName -Name $Owner -ZoneName $ZoneName

        # Typbezogene Formate werden vor der Ausgabe in eine gueltige BIND-Darstellung ueberfuehrt.
        switch ($Type) {
            "A" {
                    # TryParse stellt sicher, dass kein Wert als IPv4 ausgegeben wird, der kein gueltiges IPv4-Format hat.
                    # Der zweite Teil AddressFamily verhindert IPv6-Werte in A-Records.
                    # Wenn einer der beiden Teile fehlschlaegt, wird der Record nicht
                    # ausgegeben und der gesamte Export endet mit einer konkreten Meldung.
                $IpAddress = $null
                if (-not [System.Net.IPAddress]::TryParse($Content, [ref]$IpAddress) -or $IpAddress.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) {
                    throw "A-Record in $ZoneName hat keine gueltige IPv4-Adresse: '$Content'"
                }
            }
            "AAAA" {
                    # IPv6-Adressen werden getrennt geprueft, damit sie nicht versehentlich als IPv4-Werte akzeptiert werden.
                    # Wenn TryParse fehlschlaegt oder die erkannte Adresse nicht zur
                    # IPv6-Familie gehoert, wird der Record abgelehnt.
                $IpAddress = $null
                if (-not [System.Net.IPAddress]::TryParse($Content, [ref]$IpAddress) -or $IpAddress.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetworkV6) {
                    throw "AAAA-Record in $ZoneName hat keine gueltige IPv6-Adresse: '$Content'"
                }
            }
            "TXT" {
                    # TXT-Werte werden in BIND-Anfuehrungszeichen gesetzt und dabei intern escaped.
                $Content = ConvertTo-BindTxtContent $Content
            }
            "CNAME" {
                    # CNAME-Ziele werden als vollstaendige DNS-Namen ausgegeben.
                $Content = ConvertTo-AbsoluteDnsName -Name $Content -ZoneName $ZoneName
            }
            "NS" {
                    # Auch NS-Ziele werden fuer BIND vollstaendig qualifiziert.
                $Content = ConvertTo-AbsoluteDnsName -Name $Content -ZoneName $ZoneName
            }
            "MX" {
                # MX erwartet Prioritaet und Zielhost; Prioritaet wird aus record.priority ergaenzt.
                $Content = $Content.Trim()
                # Ist der Inhalt nicht bereits im Format "Zahl Zielhost", muss
                # das Skript aus record.priority eine separate Prioritaet holen.
                if ($Content -notmatch '^\d+\s+\S+\s*$') {
                    $Priority = $null
                    # Dieser verschachtelte if-Zweig ist nur erfolgreich, wenn
                    # priority vorhanden ist und als Ganzzahl interpretiert werden kann.
                    if ($null -ne $Record.priority -and [int]::TryParse([string]$Record.priority, [ref]$Priority)) {
                        $Content = "$Priority $Content"
                    }
                    else {
                        # Ohne gueltigen Inhalt und ohne gueltige Prioritaet kann
                        # der MX-Record nicht eindeutig erzeugt werden.
                        throw "MX-Record in $ZoneName hat weder eine gueltige Prioritaet noch 'Priority Host' als Inhalt."
                    }
                }
                $Parts = $Content -split '\s+', 2
                $Content = "$($Parts[0]) $(ConvertTo-AbsoluteDnsName -Name $Parts[1] -ZoneName $ZoneName)"
            }
            "SRV" {
                # Unterstuetzt sowohl vollstaendige SRV-Inhalte als auch getrennte Priority-, Weight- und Port-Felder.
                $Content = $Content.Trim()
                $Parts = $Content -split '\s+'
                $Priority = $null
                $Weight = $null
                $Port = $null

                # Der erste Zweig gilt fuer einen bereits vollstaendig strukturierten
                # SRV-Inhalt mit vier Teilen. Alle numerischen Teile werden einzeln
                # geprueft; nur bei Erfolg wird der vierte Teil als Target verwendet.
                if ($Parts.Count -eq 4 -and
                    [int]::TryParse($Parts[0], [ref]$Priority) -and
                    [int]::TryParse($Parts[1], [ref]$Weight) -and
                    [int]::TryParse($Parts[2], [ref]$Port)) {
                    $Target = $Parts[3]
                }
                elseif ($Parts.Count -eq 1) {
                    # Dieser Zweig behandelt eine API-Antwort, bei der nur das Target
                    # im content-Feld steht und die numerischen Werte getrennte Felder sind.
                    $Target = $Parts[0]
                    $Priority = $null
                    $Weight = $null
                    $Port = $null
                    # Alle drei numerischen Felder muessen vorhanden und als Ganzzahl
                    # interpretierbar sein. Jeder Fehler fuehrt zum else-Zweig.
                    if (
                        $null -ne $Record.priority -and [int]::TryParse([string]$Record.priority, [ref]$Priority) -and
                        $null -ne $Record.weight -and [int]::TryParse([string]$Record.weight, [ref]$Weight) -and
                        $null -ne $Record.port -and [int]::TryParse([string]$Record.port, [ref]$Port)
                    ) {
                        # Die Einzelwerte werden weiter unten zusammengesetzt.
                    }
                    else {
                        throw "SRV-Record in $ZoneName hat unvollstaendige Prioritaets-, Gewichtungs- oder Portdaten."
                    }
                }
                else {
                    # Dieser sonstige Zweig deckt alle anderen Teilzahlen ab.
                    # Ohne genau vier zusammengehoerige Werte oder ein Target mit
                    # getrennten numerischen Feldern ist kein eindeutiges SRV-Format moeglich.
                    throw "SRV-Record in $ZoneName hat ein ungueltiges Format: '$Content'"
                }

                $Content = "$Priority $Weight $Port $(ConvertTo-AbsoluteDnsName -Name $Target -ZoneName $ZoneName)"
            }
            "CAA" {
                # CAA besteht aus Flag, Tag und einem Wert; der Wert wird fuer BIND in Anfuehrungszeichen gesetzt.
                $CaaParts = $Content.Trim() -split '\s+', 3
                # Der erste Teil muss eine Zahl sein und insgesamt muessen Flag,
                # Tag und Wert vorhanden sein. Nur dann wird das CAA-Format weiter verarbeitet.
                if ($CaaParts.Count -eq 3 -and $CaaParts[0] -match '^\d+$') {
                    $CaaValue = $CaaParts[2].Trim()
                    # Bereits eingefasste Werte werden nicht erneut eingefasst.
                    # Fehlen aeussere Anfuehrungszeichen, werden sie hinzugefuegt
                    # und enthaltene Anfuehrungszeichen sowie Rueckschraege escaped.
                    if (-not ($CaaValue.StartsWith('"') -and $CaaValue.EndsWith('"'))) {
                        $CaaValue = '"' + $CaaValue.Replace('\', '\\').Replace('"', '\"') + '"'
                    }
                    $Content = "$($CaaParts[0]) $($CaaParts[1]) $CaaValue"
                }
                else {
                    # Ohne gueltiges CAA-Format darf der Record nicht erzeugt werden,
                    # weil die Reihenfolge der drei Bestandteile fuer BIND verbindlich ist.
                    throw "CAA-Record in $ZoneName hat ein ungueltiges Format: '$Content'"
                }
            }
        }

        # Inaktive oder noch nicht aktivierte Records bleiben sichtbar, werden aber nicht als aktive Zone beschrieben.
        $State = [string]$Record.state
        $Comment = ""

        # Ein leerer oder aktiver Zustand erhaelt keinen zusaetzlichen Kommentar.
        # Jeder andere Zustand wird vor der eigentlichen Zeile protokolliert,
        # damit beim spaeteren Pruefen sichtbar bleibt, dass der Record nicht aktiv ist.
        if (-not [string]::IsNullOrWhiteSpace($State) -and $State.Trim().ToLowerInvariant() -ne "active") {
            $Comment = "; STATE=$State "
        }

        # Wenn pending_dns wahr ist, wird dies in einem eigenen Kommentar vermerkt.
        # Bei false oder einem fehlenden Wert bleibt der Kommentar unveraendert.
        # Damit wird der DNS-Status auch fuer Records sichtbar, die zwar keinen
        # inaktiven State besitzen, aber noch eine ausstehende DNS-Aenderung haben.
        if (Test-TruthyValue $Record.pending_dns) {
            $Comment += "; PENDING_DNS "
        }

        $Line = "$Owner $TTL IN $Type $Content"
        $Lines.Add($Comment + $Line)
    }

    # UTF-8 ohne BOM ist fuer BIND und typische Texteditoren ohne Zusatzverarbeitung geeignet.
    [System.IO.File]::WriteAllLines(
        $FilePath,
        $Lines,
        [System.Text.UTF8Encoding]::new($false)
    )

    $ExportedDomainCount++
    Write-Host "  Erstellt: $FileName" -ForegroundColor Green
}

Write-Host ""
Write-Host "Backup abgeschlossen!" -ForegroundColor Green
Write-Host "Gesicherte Domains: $ExportedDomainCount"
Write-Host "Speicherort: $BackupPath"

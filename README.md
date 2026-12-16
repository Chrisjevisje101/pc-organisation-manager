# PC Organisation Manager

Windows-app voor bestandsbeheer, duplicaatcontrole, back-ups en onderhoud. Deze repository bevat de broncode, testcode en interfaceontwerpen.

## Het ontwerp bekijken

Download en pak de repository uit. Open [de interactieve preview](Stap-8A/Preview/index.html) in een browser. Deze versie gebruikt voorbeeldgegevens. De twee ontwerpvarianten staan in [Folio](Design-V2/A-Folio/index.html) en [Peil](Design-V2/B-Peil/index.html).

## De interface aanpassen

De WebView2-app combineert [index.html](Manager/WebView2/index.html) en [live.js](Manager/WebView2/live.js) met [style.css](Stap-8A/Preview/style.css) en [icons.js](Stap-8A/Preview/icons.js). Behoud de mapstructuur. Bouw de app opnieuw om wijzigingen in de Windows-versie te zien.

## Bouwen op Windows x64

Gebruik Windows PowerShell 5.1, .NET Framework 4.8.1 en de WebView2 Evergreen Runtime. Plaats de volgende originele NuGet-archieven in `Manager/WebView2/pakketten`. Het [bouwscript](Manager/WebView2/Build.ps1) controleert de SHA-256-hashes.

- `microsoft.netframework.referenceassemblies.net481.1.0.3.nupkg`
- `microsoft.web.webview2.1.0.3537.50.nupkg`
- `newtonsoft.json.13.0.4.nupkg`

Voer vanuit de hoofdmap van een nieuwe werkkopie in Windows PowerShell `& .\Manager\WebView2\Build.ps1` uit. De uitvoer staat in `Manager/WebView2/app`. De backend en de WinForms-interface staan in `Manager` en `Manager/Modules`. Tests staan in `Manager/Tests` en `Manager/WebView2`.

## Gebruik op een andere pc

De operationele scripts bevatten vaste Windows-paden en verwachten lokale instellingen, uitsluitingslijsten en privacycontroles van de oorspronkelijke installatie. Persoonlijke gegevens en lokale goedkeuringen zijn weggelaten. Daardoor kunnen onder meer scans blokkeren. Controleer de inrichting op de doelcomputer voordat je bestandsacties, onderhoudstaken of praktijktests uitvoert. Gebruik de preview om alleen de interface te verkennen.
